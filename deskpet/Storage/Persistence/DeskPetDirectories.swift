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

    static var pets: URL {
        applicationSupport.appendingPathComponent("Pets", isDirectory: true)
    }

    static var localPetAssets: URL {
        pets.appendingPathComponent("Local", isDirectory: true)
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

    static func ensureCreated() throws {
        let directories = [
            applicationSupport,
            pets,
            localPetAssets,
            configs,
            sounds,
            applicationSupport.appendingPathComponent("Cache", isDirectory: true),
            applicationSupport.appendingPathComponent("Temp", isDirectory: true)
        ]

        for directory in directories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}
