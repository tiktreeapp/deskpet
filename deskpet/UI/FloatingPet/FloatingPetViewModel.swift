//
//  FloatingPetViewModel.swift
//  DeskPet
//

import Combine
import AVFoundation
import Foundation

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

    var petSize: CGFloat {
        CGFloat(configuration.appearance.petSize)
    }

    private var idleTask: Task<Void, Never>?
    private var bubbleTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var autoInteractionTask: Task<Void, Never>?
    private var guardianWaitTask: Task<Void, Never>?
    private var guardianRestTask: Task<Void, Never>?
    private var voicePlayer: AVAudioPlayer?
    private var autoInteractionCursorByPetID: [String: Int] = [:]

    init(configuration: PetConfiguration) {
        self.configuration = configuration
        self.activeAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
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
        showBubble(randomText(from: ["喵？", "你点到猫猫啦", "今天也辛苦啦"]))
    }

    func performInteraction(_ interaction: InteractionButtonConfig) {
        let response = randomText(from: interaction.responses)
        let text = response.isEmpty ? interaction.promptAfter : response
        showBubble(text)
        bounce()
        playVoiceIfNeeded(interaction.voiceAfter)
        state = .interacting

        guard let actionAsset = resolveActionAsset(for: interaction) else {
            state = isShowingInteractionButtons ? .hover : .idle
            return
        }

        actionTask?.cancel()
        updateActiveAsset(actionAsset, restartPlayback: true)
        actionTask = Task { [weak self] in
            do {
                let nanoseconds = UInt64(max(0.2, interaction.actionDuration) * 1_000_000_000)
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
        guard let latest = configuration.interactionButtons.first(where: { $0.id == id }) else {
            return
        }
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

    private func currentInteractionButtons() -> [InteractionButtonConfig] {
        let selectedPetID = configuration.selectedPetID
        let petSpecificButtons = configuration.interactionButtons(for: selectedPetID)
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
        guardianReminderText = reminders.randomElement() ?? AppearanceSettings.HealthGuardianSettings.defaultRestReminders.randomElement() ?? "起身伸个懒腰"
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
                if self.isBlockingInteraction {
                    self.isBlockingInteraction = false
                }
                self.guardianReminderText = nil
                self.guardianCountdownText = nil
                self.startHealthGuardianIfNeeded()
            }
        }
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

    private func syncActiveAsset(with configuration: PetConfiguration) {
        if let currentAssetID = activeAsset?.id,
           let matchingCurrentAsset = configuration.assets.first(where: { $0.id == currentAssetID }) {
            updateActiveAsset(matchingCurrentAsset, restartPlayback: false)
            return
        }

        let selectedAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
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
