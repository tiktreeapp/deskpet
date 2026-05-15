//
//  JSONConfigStore.swift
//  DeskPet
//

import Foundation

struct JSONConfigStore {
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
                let config = PetConfiguration.default
                try save(config)
                return config
            }

            let data = try Data(contentsOf: url)
            let decodedConfig = try decoder.decode(PetConfiguration.self, from: data)
            let normalizedConfig = normalized(decodedConfig)

            if normalizedConfig != decodedConfig {
                try save(normalizedConfig)
            }

            return normalizedConfig
        } catch {
            return .default
        }
    }

    func save(_ config: PetConfiguration) throws {
        try DeskPetDirectories.ensureCreated()
        let data = try encoder.encode(config)
        try data.write(to: DeskPetDirectories.userConfig, options: [.atomic])
    }

    private func normalized(_ config: PetConfiguration) -> PetConfiguration {
        var normalizedConfig = config
        let defaultAsset = PetConfiguration.default.assets[0]
        let defaultPet = PetConfiguration.default.pets[0]

        if normalizedConfig.pets.isEmpty {
            normalizedConfig.pets = [defaultPet]
        }
        if !normalizedConfig.pets.contains(where: { $0.id == normalizedConfig.selectedPetID }) {
            normalizedConfig.selectedPetID = normalizedConfig.pets[0].id
        }

        normalizedConfig.assets = normalizedConfig.assets.map { asset in
            var normalizedAsset = asset
            if normalizedAsset.sourceFileName == "" {
                normalizedAsset.sourceFileName = nil
            }
            if normalizedAsset.sourceRelativePath == "" {
                normalizedAsset.sourceRelativePath = nil
            }
            if normalizedAsset.petID.isEmpty {
                normalizedAsset.petID = defaultPet.id
            }
            return normalizedAsset
        }

        if let index = normalizedConfig.assets.firstIndex(where: { $0.id == defaultAsset.id }) {
            normalizedConfig.assets[index] = defaultAsset
        } else {
            normalizedConfig.assets.insert(defaultAsset, at: 0)
        }

        if !normalizedConfig.assets.contains(where: { $0.id == normalizedConfig.selectedAssetID }) {
            normalizedConfig.selectedAssetID = normalizedConfig.assets.first?.id ?? "default-cat"
        }

        if !normalizedConfig.assets.contains(where: { $0.petID == normalizedConfig.selectedPetID }) {
            normalizedConfig.selectedPetID = normalizedConfig.assets.first?.petID ?? defaultPet.id
        }

        return normalizedConfig
    }
}
