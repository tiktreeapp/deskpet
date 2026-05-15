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
    @Published var bubbleText: String?
    @Published var isShowingInteractionButtons = false
    @Published var bounceTrigger = false

    var petSize: CGFloat {
        CGFloat(configuration.appearance.petSize)
    }

    private var idleTask: Task<Void, Never>?
    private var bubbleTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var voicePlayer: AVAudioPlayer?

    init(configuration: PetConfiguration) {
        self.configuration = configuration
        self.activeAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
        startIdleMessages()
    }

    deinit {
        idleTask?.cancel()
        bubbleTask?.cancel()
        actionTask?.cancel()
    }

    func apply(configuration: PetConfiguration) {
        self.configuration = configuration
        activeAsset = configuration.assets.first { $0.id == configuration.selectedAssetID }
    }

    func selectAsset(_ asset: PetAsset, configuration: PetConfiguration) {
        self.configuration = configuration
        activeAsset = asset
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
        bounce()
        showBubble(randomText(from: ["喵？", "你点到猫猫啦", "今天也辛苦啦"]))
    }

    func performInteraction(_ interaction: InteractionButtonConfig) {
        let response = randomText(from: interaction.responses)
        let text = response.isEmpty ? interaction.promptAfter : response
        showBubble(text)
        bounce()
        playVoiceIfNeeded(interaction.voiceAfter)

        guard let assetID = interaction.actionAssetID,
              let actionAsset = configuration.assets.first(where: { $0.id == assetID }) else {
            return
        }

        actionTask?.cancel()
        activeAsset = actionAsset
        actionTask = Task { [weak self] in
            let nanoseconds = UInt64(max(0.2, interaction.actionDuration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            await MainActor.run {
                guard let self else { return }
                self.activeAsset = self.configuration.assets.first { $0.id == self.configuration.selectedAssetID }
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
                    let messages = self.configuration.idleMessages.filter(\.enabled)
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

    private func randomText(from values: [String]) -> String {
        values.filter { !$0.isEmpty }.randomElement() ?? ""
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

        // 1) 开发期项目目录（保证与声音下拉来源一致）
        let workspaceURL = URL(fileURLWithPath: "/Users/apple/Desktop/deskpet/deskpet/Resources/Sounds", isDirectory: true)
            .appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: workspaceURL.path) {
            return workspaceURL
        }

        // 2) App Bundle 内资源
        let bundleCandidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("Resources/Sounds").appendingPathComponent(fileName),
            Bundle.main.resourceURL?.appendingPathComponent("Sounds").appendingPathComponent(fileName)
        ]
        for candidate in bundleCandidates {
            if let candidate, FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        // 3) App Support 上传目录
        let appSupportURL = DeskPetDirectories.sounds.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: appSupportURL.path) {
            return appSupportURL
        }

        // 4) 兼容旧路径
        let legacy = DeskPetDirectories.applicationSupport.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }

        return nil
    }
}
