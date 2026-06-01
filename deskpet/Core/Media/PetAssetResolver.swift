//
//  PetAssetResolver.swift
//  DeskPet
//

import Foundation

struct PetAssetResolver {
    func url(for asset: PetAsset) -> URL? {
        if asset.isBundled {
            let resourceURL = Bundle.main.resourceURL?.appendingPathComponent(asset.relativePath)
            if let resourceURL, FileManager.default.fileExists(atPath: resourceURL.path) {
                return resourceURL
            }

            let fallbackURL = Bundle.main.resourceURL?.appendingPathComponent(asset.fileName)
            if let fallbackURL, FileManager.default.fileExists(atPath: fallbackURL.path) {
                return fallbackURL
            }

            let defaultPetURL = Bundle.main.resourceURL?.appendingPathComponent("Resources/DefaultPet/default.webp")
            if asset.fileName == "default.webp",
               let defaultPetURL,
               FileManager.default.fileExists(atPath: defaultPetURL.path) {
                return defaultPetURL
            }
        }

        let supportURL = DeskPetDirectories.applicationSupport.appendingPathComponent(asset.relativePath)
        if FileManager.default.fileExists(atPath: supportURL.path) {
            return supportURL
        }

        let localURL = DeskPetDirectories.localPetAssets.appendingPathComponent(asset.fileName)
        if FileManager.default.fileExists(atPath: localURL.path) {
            return localURL
        }

        let legacySupportURL = DeskPetDirectories.legacyApplicationSupport.appendingPathComponent(asset.relativePath)
        if FileManager.default.fileExists(atPath: legacySupportURL.path) {
            return legacySupportURL
        }

        let legacyLocalURL = DeskPetDirectories.legacyLocalPetAssets.appendingPathComponent(asset.fileName)
        if FileManager.default.fileExists(atPath: legacyLocalURL.path) {
            return legacyLocalURL
        }

        return nil
    }
}
