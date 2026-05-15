//
//  AppState.swift
//  DeskPet
//

import Combine
import Foundation

struct VoiceOption: Equatable {
    let id: String
    let displayName: String
    let storedPath: String
}

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var configuration: PetConfiguration

    let floatingPetViewModel: FloatingPetViewModel
    private let configStore = JSONConfigStore()

    init() {
        var initialConfiguration = configStore.load()
        if initialConfiguration.idleMessages.isEmpty {
            initialConfiguration.idleMessages = PetConfiguration.default.idleMessages
            try? configStore.save(initialConfiguration)
        }
        self.configuration = initialConfiguration
        self.floatingPetViewModel = FloatingPetViewModel(configuration: initialConfiguration)
    }

    func updateConfiguration(_ transform: (inout PetConfiguration) -> Void) {
        var nextConfiguration = configuration
        transform(&nextConfiguration)
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func selectAsset(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedAssetID = id

        if let asset = nextConfiguration.assets.first(where: { $0.id == id }) {
            floatingPetViewModel.selectAsset(asset, configuration: nextConfiguration)
        } else {
            floatingPetViewModel.apply(configuration: nextConfiguration)
        }
        configuration = nextConfiguration

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func selectPet(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedPetID = id
        if let firstAsset = nextConfiguration.assets.first(where: { $0.petID == id }) {
            nextConfiguration.selectedAssetID = firstAsset.id
        }
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)
        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func addPet(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateConfiguration { config in
            let pet = PetProfile(id: UUID().uuidString, name: trimmed)
            config.pets.append(pet)
            config.selectedPetID = pet.id
        }
    }

    func presentControlPanel() {
        ControlPanelWindowController.shared.show(appState: self)
    }

    func importAssets(from urls: [URL], petID: String? = nil) {
        let allowedExtensions = Set(["webp", "mp4"])
        let targetPetID = petID ?? configuration.selectedPetID

        updateConfiguration { config in
            for sourceURL in urls {
                let fileExtension = sourceURL.pathExtension.lowercased()
                guard allowedExtensions.contains(fileExtension) else {
                    continue
                }

                let id = UUID().uuidString
                let sourceFileName = "\(id).\(fileExtension)"
                let sourceURLInLibrary = DeskPetDirectories.localPetAssets.appendingPathComponent(sourceFileName)

                do {
                    try DeskPetDirectories.ensureCreated()
                    if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                        try FileManager.default.removeItem(at: sourceURLInLibrary)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
                } catch {
                    continue
                }

                let playable = makePlayableAsset(
                    id: id,
                    sourceFileName: sourceFileName,
                    sourceExtension: fileExtension
                )

                config.assets.append(
                    PetAsset(
                        id: id,
                        petID: targetPetID,
                        name: sourceURL.deletingPathExtension().lastPathComponent,
                        fileName: playable.fileName,
                        relativePath: "Pets/Local/\(playable.fileName)",
                        kind: playable.kind,
                        isBundled: false,
                        sourceFileName: playable.sourceFileName,
                        sourceRelativePath: playable.sourceRelativePath
                    )
                )

                if config.selectedPetID == targetPetID {
                    config.selectedAssetID = id
                }
            }
        }
    }

    func deleteAsset(id: String) {
        updateConfiguration { config in
            guard let asset = config.assets.first(where: { $0.id == id }), !asset.isBundled else {
                return
            }

            if let url = PetAssetResolver().url(for: asset) {
                try? FileManager.default.removeItem(at: url)
            }
            if let sourceRelativePath = asset.sourceRelativePath {
                let sourceURL = DeskPetDirectories.applicationSupport.appendingPathComponent(sourceRelativePath)
                try? FileManager.default.removeItem(at: sourceURL)
            }

            config.assets.removeAll { $0.id == id }
            config.interactionButtons = config.interactionButtons.map { button in
                var nextButton = button
                if nextButton.actionAssetID == id {
                    nextButton.actionAssetID = nil
                    nextButton.mode = .textOnly
                }
                return nextButton
            }

            if config.selectedAssetID == id {
                config.selectedAssetID = config.assets.first?.id ?? PetConfiguration.default.selectedAssetID
            }
        }
    }

    func importInteractionVoice(interactionID: String, from sourceURL: URL) {
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "mp3" || ext == "wav" else {
            return
        }

        let filename = preferredVoiceFilename(from: sourceURL)
        let destinationURL = uniqueURL(in: DeskPetDirectories.sounds, preferredFilename: filename)

        do {
            try DeskPetDirectories.ensureCreated()
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            floatingPetViewModel.showBubble("语音上传失败")
            return
        }

        updateConfiguration { config in
            guard let index = config.interactionButtons.firstIndex(where: { $0.id == interactionID }) else {
                return
            }
            config.interactionButtons[index].voiceAfter = "Sounds/\(destinationURL.lastPathComponent)"
            config.interactionButtons[index].voiceAfterDisplayName = sourceURL.lastPathComponent
        }
    }

    func availableVoices() -> [VoiceOption] {
        // 1) 强优先：开发期项目目录（用户手动放入的本地文件）
        let workspaceVoices = loadVoices(
            from: [(workspaceSoundsURL(), "Resources/Sounds")]
        )
        if !workspaceVoices.isEmpty {
            return workspaceVoices
        }

        // 2) App Bundle 内置资源
        let bundled = loadVoices(
            from: [
                (Bundle.main.resourceURL?.appendingPathComponent("Resources/Sounds"), "Resources/Sounds"),
                (Bundle.main.resourceURL?.appendingPathComponent("Sounds"), "Sounds")
            ]
        )

        if !bundled.isEmpty {
            return bundled
        }

        return loadVoices(from: [(DeskPetDirectories.sounds, "Sounds")])
    }

    private func workspaceSoundsURL() -> URL? {
        // Debug/本地开发固定路径：/Users/apple/Desktop/deskpet/deskpet/Resources/Sounds
        // 若不存在则返回 nil，不影响正式包运行。
        let path = "/Users/apple/Desktop/deskpet/deskpet/Resources/Sounds"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func loadVoices(from candidates: [(URL?, String)]) -> [VoiceOption] {
        var options: [VoiceOption] = []
        var seen = Set<String>()

        for (directory, prefix) in candidates {
            guard let directory else { continue }
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for file in files {
                let ext = file.pathExtension.lowercased()
                guard ext == "mp3" || ext == "wav" else { continue }
                let name = file.lastPathComponent
                let storedPath = "\(prefix)/\(name)"
                if seen.insert(storedPath).inserted {
                    options.append(VoiceOption(id: storedPath, displayName: name, storedPath: storedPath))
                }
            }
        }

        return options.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    func importActionAssetForInteraction(interactionID: String, from sourceURL: URL) {
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "webp" || ext == "mp4" else {
            return
        }

        let id = UUID().uuidString
        let sourceFileName = "\(id).\(ext)"
        let sourceURLInLibrary = DeskPetDirectories.localPetAssets.appendingPathComponent(sourceFileName)

        do {
            try DeskPetDirectories.ensureCreated()
            if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                try FileManager.default.removeItem(at: sourceURLInLibrary)
            }
            try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
        } catch {
            floatingPetViewModel.showBubble("素材上传失败")
            return
        }

        let playable = makePlayableAsset(
            id: id,
            sourceFileName: sourceFileName,
            sourceExtension: ext
        )

        updateConfiguration { config in
            let petID = config.selectedPetID
            config.assets.append(
                PetAsset(
                    id: id,
                    petID: petID,
                    name: sourceURL.deletingPathExtension().lastPathComponent,
                    fileName: playable.fileName,
                    relativePath: "Pets/Local/\(playable.fileName)",
                    kind: playable.kind,
                    isBundled: false,
                    sourceFileName: playable.sourceFileName,
                    sourceRelativePath: playable.sourceRelativePath
                )
            )

            guard let index = config.interactionButtons.firstIndex(where: { $0.id == interactionID }) else {
                return
            }
            config.interactionButtons[index].actionAssetID = id
            config.interactionButtons[index].mode = .actionAsset
        }
    }

    private static func randomShortID(count: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<count).compactMap { _ in chars.randomElement() })
    }

    private func preferredVoiceFilename(from sourceURL: URL) -> String {
        let base = sourceURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = sourceURL.pathExtension.lowercased()
        let safeBase = base.isEmpty ? "voice" : base
        return "\(safeBase).\(ext)"
    }

    private func uniqueURL(in directory: URL, preferredFilename: String) -> URL {
        let target = directory.appendingPathComponent(preferredFilename)
        guard FileManager.default.fileExists(atPath: target.path) else {
            return target
        }

        let ext = target.pathExtension
        let base = target.deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let candidate = directory.appendingPathComponent("\(base)-\(counter).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    private func makePlayableAsset(
        id: String,
        sourceFileName: String,
        sourceExtension: String
    ) -> (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?) {
        let kind: PetAssetKind = sourceExtension == "webp" ? .image : .video
        return (
            fileName: sourceFileName,
            kind: kind,
            sourceFileName: nil,
            sourceRelativePath: nil
        )
    }
}
