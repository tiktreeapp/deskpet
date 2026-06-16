//
//  JSONConfigStore.swift
//  DeskPet
//

import Foundation

struct JSONConfigStore {
    private static let supportedAssetExtensions = Set(["webp", "mov", "gif", "mp4", "webm"])

    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    func load() -> PetConfiguration {
        do {
            try DeskPetDirectories.ensureCreated()
            let url = DeskPetDirectories.userConfig

            guard FileManager.default.fileExists(atPath: url.path) else {
                let config = normalized(syncWithFileSystem(.default))
                try save(config)
                return config
            }

            let data = try Data(contentsOf: url)
            let decodedConfig = try decoder.decode(PetConfiguration.self, from: data)
            let syncedConfig = syncWithFileSystem(decodedConfig)
            let normalizedConfig = normalized(syncedConfig)

            if normalizedConfig != decodedConfig {
                try save(normalizedConfig)
            }

            return normalizedConfig
        } catch {
            return normalized(syncWithFileSystem(.default))
        }
    }

    func save(_ config: PetConfiguration) throws {
        try DeskPetDirectories.ensureCreated()
        let data = try encoder.encode(config)
        try data.write(to: DeskPetDirectories.userConfig, options: [.atomic])
    }

    private func syncWithFileSystem(_ config: PetConfiguration) -> PetConfiguration {
        var syncedConfig = config
        let fm = FileManager.default
        let localDir = DeskPetDirectories.localPetAssets
        let uncategorizedDir = localDir.appendingPathComponent("未分类")
        let defaultDir = localDir.appendingPathComponent("默认")
        let legacyDefaultDir = localDir.appendingPathComponent("default-pet")
        
        do {
            if fm.fileExists(atPath: legacyDefaultDir.path) {
                try? fm.removeItem(at: legacyDefaultDir)
            }

            try installBundledDefaultAssetsIfNeeded(to: defaultDir)

            let items = try fm.contentsOfDirectory(at: localDir, includingPropertiesForKeys: [.isDirectoryKey])
            var looseFiles = [URL]()
            var groupDirs = [URL]()
            
            for item in items {
                guard item.lastPathComponent != ".DS_Store" else { continue }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: item.path, isDirectory: &isDir) {
                    if isDir.boolValue {
                        groupDirs.append(item)
                    } else {
                        looseFiles.append(item)
                    }
                }
            }
            
            if !looseFiles.isEmpty {
                try? fm.createDirectory(at: uncategorizedDir, withIntermediateDirectories: true)
                for file in looseFiles {
                    let dest = uncategorizedDir.appendingPathComponent(file.lastPathComponent)
                    try? fm.moveItem(at: file, to: dest)
                }
                if !groupDirs.contains(uncategorizedDir) {
                    groupDirs.append(uncategorizedDir)
                }
            }
            
            if !fm.fileExists(atPath: defaultDir.path) {
                try? fm.createDirectory(at: defaultDir, withIntermediateDirectories: true)
                groupDirs.append(defaultDir)
            }
            
            var newPets = [PetProfile]()
            var newAssets = [PetAsset]()
            let existingPetNamesByID = Dictionary(uniqueKeysWithValues: syncedConfig.pets.map { ($0.id, $0.name) })
            
            for dir in groupDirs {
                let petName = dir.lastPathComponent
                let petID = petName
                
                let assetURLs = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                let existingDisplayName = existingPetNamesByID[petID].flatMap { name in
                    name.isEmpty || Self.isUUIDLike(name) ? nil : name
                }
                let displayName = existingDisplayName
                    ?? Self.inferredPetName(from: assetURLs)
                    ?? petName
                let profile = PetProfile(id: petID, name: displayName)
                newPets.append(profile)

                for assetURL in assetURLs {
                    let ext = assetURL.pathExtension.lowercased()
                    guard Self.supportedAssetExtensions.contains(ext) else { continue }
                    
                    let fileName = assetURL.lastPathComponent
                    let relativePath = "Pets/Local/\(petName)/\(fileName)"
                    let sourceName = assetURL.deletingPathExtension().lastPathComponent
                    
                    var asset = syncedConfig.assets.first { $0.fileName == fileName && $0.petID == petID }
                    if asset == nil {
                        if let oldAsset = syncedConfig.assets.first(where: { $0.fileName == fileName }) {
                            asset = oldAsset
                            asset!.petID = petID
                            asset!.relativePath = relativePath
                            asset!.kind = Self.assetKind(forExtension: ext)
                            asset!.isBundled = false
                        } else {
                            asset = PetAsset(
                                id: Self.isUUIDLike(sourceName) ? sourceName : UUID().uuidString,
                                petID: petID,
                                name: sourceName,
                                fileName: fileName,
                                relativePath: relativePath,
                                kind: Self.assetKind(forExtension: ext),
                                isBundled: false,
                                sourceFileName: nil,
                                sourceRelativePath: nil
                            )
                        }
                    } else {
                        asset!.relativePath = relativePath
                        asset!.kind = Self.assetKind(forExtension: ext)
                        asset!.isBundled = false
                        if asset!.name.isEmpty { asset!.name = sourceName }
                    }
                    newAssets.append(asset!)
                }
            }
            
            syncedConfig.pets = newPets.sorted(by: { $0.name == "默认" ? true : ($1.name == "默认" ? false : $0.name < $1.name) })
            syncedConfig.assets = newAssets
            
        } catch {
            print("FileSystem sync error: \(error)")
        }
        
        return syncedConfig
    }

    private func installBundledDefaultAssetsIfNeeded(to defaultDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: defaultDir, withIntermediateDirectories: true)

        guard let bundledDir = bundledDefaultAssetsDirectory() else {
            return
        }

        let bundledAssets = (try? fm.contentsOfDirectory(at: bundledDir, includingPropertiesForKeys: nil)) ?? []
        for assetURL in bundledAssets {
            guard Self.supportedAssetExtensions.contains(assetURL.pathExtension.lowercased()) else {
                continue
            }

            let destinationURL = defaultDir.appendingPathComponent(assetURL.lastPathComponent)
            if !fm.fileExists(atPath: destinationURL.path) {
                try? fm.copyItem(at: assetURL, to: destinationURL)
            }
        }
    }

    private func bundledDefaultAssetsDirectory() -> URL? {
        let directCandidates = [
            Bundle.main.resourceURL?
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("DefaultPets", isDirectory: true)
                .appendingPathComponent("默认", isDirectory: true),
            Bundle.main.resourceURL?
                .appendingPathComponent("DefaultPets", isDirectory: true)
                .appendingPathComponent("默认", isDirectory: true)
        ]

        if let directMatch = directCandidates.compactMap({ $0 }).first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) {
            return directMatch
        }

        guard let resourceURL = Bundle.main.resourceURL else {
            return nil
        }

        let fm = FileManager.default
        let enumerator = fm.enumerator(
            at: resourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent == "默认" else { continue }
            let parent = url.deletingLastPathComponent()
            guard parent.lastPathComponent == "DefaultPets",
                  fm.fileExists(atPath: url.path) else {
                continue
            }
            return url
        }

        return nil
    }

    private static func isUUIDLike(_ value: String) -> Bool {
        let pattern = #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func assetKind(forExtension ext: String) -> PetAssetKind {
        switch ext {
        case "webp", "gif":
            .animation
        case "mp4", "mov", "webm":
            .video
        default:
            .image
        }
    }

    private static func inferredPetName(from assetURLs: [URL]) -> String? {
        let stopCharacters = Set("在向吃要洗玩打走跑坐躺睡站跳转摇舔看来去飞钻扑抓滚叫喝")
        let candidates = assetURLs.compactMap { url -> String? in
            let ext = url.pathExtension.lowercased()
            guard Self.supportedAssetExtensions.contains(ext) else { return nil }

            var name = url.deletingPathExtension().lastPathComponent
            if name.hasPrefix("影 ") {
                name.removeFirst(2)
            } else if name.hasPrefix("影") {
                name.removeFirst()
            }
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)

            var result = ""
            for character in name {
                if stopCharacters.contains(character) {
                    break
                }
                if character.isNumber {
                    break
                }
                result.append(character)
            }
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        return Dictionary(grouping: candidates, by: { $0 })
            .max { lhs, rhs in lhs.value.count < rhs.value.count }?
            .key
    }

    private func normalized(_ config: PetConfiguration) -> PetConfiguration {
        var normalizedConfig = config
        normalizedConfig.normalizeIdleMessages()
        normalizedConfig.pets.removeAll { $0.id == "default-pet" || $0.name == "default-pet" }
        normalizedConfig.assets.removeAll { $0.petID == "default-pet" }
        normalizedConfig.idleMessages.removeAll { $0.petID == "default-pet" }

        // 兜底：如果宠物列表为空，使用"默认"分组
        if normalizedConfig.pets.isEmpty {
            normalizedConfig.pets = [PetProfile(id: "默认", name: "默认")]
        }
        if !normalizedConfig.pets.contains(where: { $0.id == normalizedConfig.selectedPetID }) {
            normalizedConfig.selectedPetID = normalizedConfig.pets[0].id
        }

        // 清理空字符串字段
        normalizedConfig.assets = normalizedConfig.assets.map { asset in
            var a = asset
            if a.sourceFileName == "" { a.sourceFileName = nil }
            if a.sourceRelativePath == "" { a.sourceRelativePath = nil }
            return a
        }

        // 移除旧版内置 bundled 占位 asset（文件系统同步已完整接管）
        normalizedConfig.assets.removeAll { $0.isBundled }

        // selectedAssetID 兜底
        if !normalizedConfig.assets.contains(where: { $0.id == normalizedConfig.selectedAssetID }) {
            normalizedConfig.selectedAssetID = normalizedConfig.assets.first?.id ?? ""
        }

        // selectedPetID 兜底
        if !normalizedConfig.assets.contains(where: { $0.petID == normalizedConfig.selectedPetID }) {
            normalizedConfig.selectedPetID = normalizedConfig.assets.first?.petID ?? normalizedConfig.pets[0].id
        }

        // 让主界面素材和当前宠物分组保持一致
        if !normalizedConfig.assets.contains(where: {
            $0.id == normalizedConfig.selectedAssetID && $0.petID == normalizedConfig.selectedPetID
        }) {
            normalizedConfig.selectedAssetID =
                Self.preferredAssetID(for: normalizedConfig.selectedPetID, in: normalizedConfig)
                ?? normalizedConfig.assets.first?.id
                ?? ""
        }

        return normalizedConfig
    }

    private static func preferredAssetID(for petID: String, in configuration: PetConfiguration) -> String? {
        let petAssets = configuration.assets.filter { $0.petID == petID }
        guard !petAssets.isEmpty else {
            return nil
        }

        if let defaultID = configuration.defaultAnimationAssetID,
           let defaultAsset = petAssets.first(where: { $0.id == defaultID }) {
            return defaultAsset.id
        }

        if let animatedAsset = petAssets.first(where: { $0.kind == .animation }) {
            return animatedAsset.id
        }

        if let videoAsset = petAssets.first(where: { $0.kind == .video }) {
            return videoAsset.id
        }

        return petAssets.first?.id
    }
}
