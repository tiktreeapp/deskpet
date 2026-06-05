//
//  DeskPetDirectories.swift
//  DeskPet
//

import Foundation

enum DeskPetDirectories {
    static var applicationSupport: URL {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return baseURL.appendingPathComponent("DeskPet", isDirectory: true)
    }

    static var legacyApplicationSupport: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DeskPet", isDirectory: true)
    }

    static var pets: URL {
        applicationSupport.appendingPathComponent("Pets", isDirectory: true)
    }

    static var localPetAssets: URL {
        pets.appendingPathComponent("Local", isDirectory: true)
    }

    static var legacyLocalPetAssets: URL {
        legacyApplicationSupport
            .appendingPathComponent("Pets", isDirectory: true)
            .appendingPathComponent("Local", isDirectory: true)
    }

    static var configs: URL {
        applicationSupport.appendingPathComponent("Configs", isDirectory: true)
    }

    static var userConfig: URL {
        configs.appendingPathComponent("config.json")
    }

    static var sounds: URL {
        applicationSupport.appendingPathComponent("Sounds", isDirectory: true)
    }

    static var temp: URL {
        applicationSupport.appendingPathComponent("Temp", isDirectory: true)
    }

    static func ensureCreated() throws {
        let directories = [
            applicationSupport,
            pets,
            localPetAssets,
            configs,
            sounds,
            applicationSupport.appendingPathComponent("Cache", isDirectory: true),
            temp
        ]

        for directory in directories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        migrateLegacyDataIfNeeded()
    }

    private static func migrateLegacyDataIfNeeded() {
        let fm = FileManager.default
        guard legacyApplicationSupport.standardizedFileURL != applicationSupport.standardizedFileURL,
              fm.fileExists(atPath: legacyApplicationSupport.path) else {
            return
        }

        for folder in ["Configs", "Pets", "Sounds"] {
            let source = legacyApplicationSupport.appendingPathComponent(folder, isDirectory: true)
            let destination = applicationSupport.appendingPathComponent(folder, isDirectory: true)
            copyDirectoryContents(from: source, to: destination)
        }
    }

    private static func copyDirectoryContents(from source: URL, to destination: URL) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }

        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)

        for child in children {
            let target = destination.appendingPathComponent(child.lastPathComponent, isDirectory: false)
            if fm.fileExists(atPath: target.path) {
                continue
            }
            try? fm.copyItem(at: child, to: target)
        }
    }
}
