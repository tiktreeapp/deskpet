//
//  FloatingPetViewModel.swift
//  DeskPet
//

import Combine
import AVFoundation
import Foundation
import ImageIO
#if APP_STORE
import StoreKit
#endif

enum PetState: String, Codable {
    case idle
    case hover
    case talking
    case playing
    case sleeping
    case dragging
    case interacting
}

@MainActor
final class FloatingPetViewModel: ObservableObject {
    #if APP_STORE
    private static let reviewPromptInteractionCountKey = "reviewPromptInteractionCount"
    private static let reviewPromptMilestones: Set<Int> = [5, 10]
    #endif

    @Published private(set) var state: PetState = .idle
    @Published private(set) var configuration: PetConfiguration
    @Published private(set) var activeAsset: PetAsset?
    @Published private(set) var activeAssetPlaybackID = UUID()
    @Published private(set) var isPetVisible = true
    @Published private(set) var isBlockingInteraction = false
    @Published var bubbleText: String?
    @Published var guardianReminderText: String?
    @Published var guardianCountdownText: String?
    @Published var isShowingInteractionButtons = false
    @Published var bounceTrigger = false
    @Published private(set) var visibleInteractionButtons: [InteractionButtonConfig] = []
    var healthGuardianDidComplete: (() -> Void)?

    var petSize: CGFloat {
        if guardianReminderText != nil || guardianCountdownText != nil {
            return CGFloat(configuration.appearance.healthGuardian.petSize)
        }
        return CGFloat(configuration.appearance.petSize)
    }

    private var idleTask: Task<Void, Never>?
    private var bubbleTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var autoInteractionTask: Task<Void, Never>?
    private var guardianWaitTask: Task<Void, Never>?
    private var guardianRestTask: Task<Void, Never>?
    private var voicePlayer: AVAudioPlayer?
    private var autoInteractionCursorByPetID: [String: Int] = [:]
    private let assetResolver = PetAssetResolver()

    init(configuration: PetConfiguration) {
        self.configuration = configuration
        self.activeAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
        self.visibleInteractionButtons = Self.interactionButtons(in: configuration)
        startIdleMessages()
        startAutoInteractionLoop()
        startHealthGuardianIfNeeded()
    }

    deinit {
        idleTask?.cancel()
        bubbleTask?.cancel()
        actionTask?.cancel()
        autoInteractionTask?.cancel()
        guardianWaitTask?.cancel()
        guardianRestTask?.cancel()
    }

    func apply(configuration: PetConfiguration) {
        let previousConfiguration = self.configuration
        self.configuration = configuration
        visibleInteractionButtons = Self.interactionButtons(in: configuration)
        syncActiveAsset(with: configuration)

        if previousConfiguration.selectedPetID != configuration.selectedPetID ||
            previousConfiguration.interactionButtons != configuration.interactionButtons ||
            previousConfiguration.interactionCycleSettings != configuration.interactionCycleSettings {
            startAutoInteractionLoop()
        }

        let previousGuardian = previousConfiguration.appearance.healthGuardian
        let currentGuardian = configuration.appearance.healthGuardian
        if previousGuardian.isEnabled != currentGuardian.isEnabled ||
            previousGuardian.appearanceDelay != currentGuardian.appearanceDelay ||
            previousGuardian.forcedRestDuration != currentGuardian.forcedRestDuration {
            startHealthGuardianIfNeeded()
        }
    }

    func selectAsset(_ asset: PetAsset, configuration: PetConfiguration) {
        self.configuration = configuration
        visibleInteractionButtons = Self.interactionButtons(in: configuration)
        updateActiveAsset(asset, restartPlayback: true)
    }

    func setHovering(_ isHovering: Bool) {
        isShowingInteractionButtons = isHovering
        if state != .dragging {
            state = isHovering ? .hover : .idle
        }
    }

    func setDragging(_ isDragging: Bool) {
        state = isDragging ? .dragging : .idle
    }

    func triggerPrimaryTap() {
        let interactions = currentInteractionButtons()
        let actionInteractions = interactions.filter { resolveActionAsset(for: $0) != nil }

        if let interaction = (actionInteractions.isEmpty ? interactions : actionInteractions).randomElement() {
            performInteraction(interaction)
            return
        }

        bounce()
        showBubble(randomText(from: L10n.defaultTapMessages))
    }

    func performInteraction(_ interaction: InteractionButtonConfig) {
        let response = randomText(from: interaction.responses)
        let text = response.isEmpty ? interaction.promptAfter : response
        showBubble(text)
        bounce()
        if !configuration.appearance.healthGuardian.isEnabled {
            playVoiceIfNeeded(interaction.voiceAfter)
        }
        state = .interacting

        guard let actionAsset = resolveActionAsset(for: interaction) else {
            state = isShowingInteractionButtons ? .hover : .idle
            return
        }

        actionTask?.cancel()
        updateActiveAsset(actionAsset, restartPlayback: true)
        let playbackDuration = interactionPlaybackDuration(for: actionAsset, fallback: interaction.actionDuration)
        actionTask = Task { [weak self] in
            do {
                let nanoseconds = UInt64(playbackDuration * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanoseconds)
                try Task.checkCancellation()
            } catch {
                return
            }
            await MainActor.run {
                guard let self else { return }
                self.updateActiveAsset(
                    self.configuration.assets.first { $0.id == self.configuration.selectedAssetID },
                    restartPlayback: true
                )
                self.actionTask = nil
                self.state = self.isShowingInteractionButtons ? .hover : .idle
            }
        }
    }

    func performInteraction(id: String) {
        guard let latest = visibleInteractionButtons.first(where: { $0.id == id }) else {
            return
        }
        requestReviewIfNeededForInteractionTap()
        performInteraction(latest)
    }

    func showBubble(_ text: String) {
        guard guardianReminderText == nil else { return }
        bubbleText = text
        bubbleTask?.cancel()

        let duration = configuration.appearance.messageDisplayDuration
        bubbleTask = Task { [weak self] in
            let nanoseconds = UInt64(max(1, duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            await MainActor.run {
                self?.bubbleText = nil
            }
        }
    }

    private func startIdleMessages() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = UInt64(Int.random(in: 15...35))
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)

                await MainActor.run {
                    guard let self else { return }
                    let selectedPetID = self.configuration.selectedPetID
                    let messages = self.configuration.idleMessages.filter {
                        $0.enabled && $0.petID == selectedPetID
                    }
                    guard let message = messages.randomElement() else { return }
                    self.bounce()
                    self.showBubble(message.text)
                }
            }
        }
    }

    private func bounce() {
        bounceTrigger.toggle()
    }

    private func requestReviewIfNeededForInteractionTap() {
        #if APP_STORE
        let defaults = UserDefaults.standard
        let nextCount = defaults.integer(forKey: Self.reviewPromptInteractionCountKey) + 1
        defaults.set(nextCount, forKey: Self.reviewPromptInteractionCountKey)

        guard Self.reviewPromptMilestones.contains(nextCount) else {
            return
        }

        SKStoreReviewController.requestReview()
        #endif
    }

    private func currentInteractionButtons() -> [InteractionButtonConfig] {
        visibleInteractionButtons
    }

    private static func interactionButtons(in configuration: PetConfiguration) -> [InteractionButtonConfig] {
        let petSpecificButtons = configuration.interactionButtons(for: configuration.selectedPetID)
        if !petSpecificButtons.isEmpty {
            return petSpecificButtons
        }

        let legacyButtons = configuration.interactionButtons.filter {
            $0.petID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !legacyButtons.isEmpty {
            return legacyButtons
        }

        return configuration.interactionButtons
    }

    private func nextAutoInteraction() -> InteractionButtonConfig? {
        let petID = configuration.selectedPetID
        let buttons = currentInteractionButtons()
        guard !buttons.isEmpty else {
            return nil
        }

        let nextIndex = autoInteractionCursorByPetID[petID] ?? 0
        autoInteractionCursorByPetID[petID] = (nextIndex + 1) % buttons.count
        return buttons[min(nextIndex, buttons.count - 1)]
    }

    private func startAutoInteractionLoop() {
        autoInteractionTask?.cancel()
        let settings = configuration.interactionCycleSettings(for: configuration.selectedPetID)
        let interactionButtons = currentInteractionButtons()
        guard settings.autoCycleEnabled, !interactionButtons.isEmpty else {
            return
        }

        autoInteractionTask = Task { [weak self] in
            while !Task.isCancelled {
                let nanoseconds = UInt64(max(1, settings.autoCycleInterval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                await MainActor.run {
                    guard let self else { return }
                    guard !self.isShowingInteractionButtons,
                          self.state != .dragging,
                          self.actionTask == nil else {
                        return
                    }
                    guard let next = self.nextAutoInteraction() else {
                        return
                    }
                    self.performInteraction(next)
                }
            }
        }
    }

    private func startHealthGuardianIfNeeded() {
        guardianWaitTask?.cancel()
        guardianRestTask?.cancel()
        guardianReminderText = nil
        guardianCountdownText = nil
        if isBlockingInteraction {
            isBlockingInteraction = false
        }

        let settings = configuration.appearance.healthGuardian
        guard settings.isEnabled else {
            if !isPetVisible {
                isPetVisible = true
            }
            return
        }

        if isPetVisible {
            isPetVisible = false
        }
        guardianWaitTask = Task { [weak self] in
            let waitNanoseconds = UInt64(max(1, settings.appearanceDelay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: waitNanoseconds)
            await MainActor.run {
                self?.beginForcedRestSession()
            }
        }
    }

    private func beginForcedRestSession() {
        guardianWaitTask?.cancel()
        if !isPetVisible {
            isPetVisible = true
        }
        if !isBlockingInteraction {
            isBlockingInteraction = true
        }
        let reminders = configuration.appearance.healthGuardian.restReminders.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guardianReminderText = reminders.randomElement()
            ?? AppearanceSettings.HealthGuardianSettings.defaultRestReminders.randomElement()
            ?? L10n.tr("health_guardian.reminder.1")
        startForcedRestCountdown(duration: configuration.appearance.healthGuardian.forcedRestDuration)
    }

    private func startForcedRestCountdown(duration: Double) {
        guardianRestTask?.cancel()
        let totalSeconds = max(1, Int(duration.rounded()))
        guardianCountdownText = Self.formatDuration(totalSeconds)

        guardianRestTask = Task { [weak self] in
            var remainingSeconds = totalSeconds
            while remainingSeconds > 0, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                remainingSeconds -= 1
                await MainActor.run {
                    guard let self else { return }
                    self.guardianCountdownText = Self.formatDuration(remainingSeconds)
                }
            }

            await MainActor.run {
                guard let self else { return }
                self.restoreMainPetAfterHealthGuardian()
                self.healthGuardianDidComplete?()
            }
        }
    }

    private func restoreMainPetAfterHealthGuardian() {
        if isBlockingInteraction {
            isBlockingInteraction = false
        }
        guardianReminderText = nil
        guardianCountdownText = nil
        if !isPetVisible {
            isPetVisible = true
        }
        updateActiveAsset(
            configuration.assets.first { $0.id == configuration.selectedAssetID },
            restartPlayback: true
        )
        state = isShowingInteractionButtons ? .hover : .idle
    }

    private static func formatDuration(_ totalSeconds: Int) -> String {
        let safeSeconds = max(0, totalSeconds)
        let minutes = safeSeconds / 60
        let seconds = safeSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func randomText(from values: [String]) -> String {
        values.filter { !$0.isEmpty }.randomElement() ?? ""
    }

    private func resolveActionAsset(for interaction: InteractionButtonConfig) -> PetAsset? {
        guard let assetID = interaction.actionAssetID else {
            return nil
        }

        let preferredPetIDs = [
            interaction.petID.trimmingCharacters(in: .whitespacesAndNewlines),
            configuration.selectedPetID
        ].filter { !$0.isEmpty }

        for petID in preferredPetIDs {
            if let asset = configuration.assets.first(where: { $0.id == assetID && $0.petID == petID }) {
                return asset
            }
        }

        return configuration.assets.first { $0.id == assetID }
    }

    private func interactionPlaybackDuration(for asset: PetAsset, fallback: Double) -> Double {
        guard let url = assetResolver.url(for: asset) else {
            return max(0.2, fallback)
        }

        let cycleDuration: Double
        switch asset.fileExtension {
        case "webp", "gif":
            cycleDuration = animatedImageDuration(url: url)
        case "webm", "mp4", "mov":
            cycleDuration = videoDuration(url: url)
        default:
            cycleDuration = fallback
        }

        return max(0.2, cycleDuration > 0 ? cycleDuration * 2 : fallback)
    }

    private func animatedImageDuration(url: URL) -> Double {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return 0
        }

        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else {
            return 0
        }

        return (0..<frameCount).reduce(0) { total, index in
            total + Self.animatedFrameDuration(source: source, index: index)
        }
    }

    private static func animatedFrameDuration(source: CGImageSource, index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }

        if let webP = properties[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webP[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }

            if let delay = webP[kCGImagePropertyWebPDelayTime] as? Double, delay > 0 {
                return delay
            }
        }

        if let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }

            if let delay = gif[kCGImagePropertyGIFDelayTime] as? Double, delay > 0 {
                return delay
            }
        }

        return 0.1
    }

    private func videoDuration(url: URL) -> Double {
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    private func syncActiveAsset(with configuration: PetConfiguration) {
        let selectedAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
        if activeAsset?.id == selectedAsset?.id {
            return
        }
        updateActiveAsset(selectedAsset, restartPlayback: false)
    }

    private func updateActiveAsset(_ asset: PetAsset?, restartPlayback: Bool) {
        if activeAsset?.id != asset?.id {
            activeAsset = asset
        }
        if restartPlayback {
            activeAssetPlaybackID = UUID()
        }
    }

    private func playVoiceIfNeeded(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }

        guard let url = resolveVoiceURL(from: trimmed) else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }

        do {
            voicePlayer = try AVAudioPlayer(contentsOf: url)
            voicePlayer?.prepareToPlay()
            voicePlayer?.play()
        } catch {
            // Ignore single-file playback errors to keep interaction flow responsive.
        }
    }

    private func resolveVoiceURL(from path: String) -> URL? {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }

        let fileName = URL(fileURLWithPath: path).lastPathComponent
        if fileName.isEmpty { return nil }

        let bundleCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(fileName),
            Bundle.main.resourceURL?.appendingPathComponent("Resources/Sounds").appendingPathComponent(fileName),
            Bundle.main.resourceURL?.appendingPathComponent("Sounds").appendingPathComponent(fileName)
        ]
        for candidate in bundleCandidates {
            if let candidate, FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let appSupportURL = DeskPetDirectories.sounds.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: appSupportURL.path) {
            return appSupportURL
        }

        let legacy = DeskPetDirectories.applicationSupport.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }

        return nil
    }
}
