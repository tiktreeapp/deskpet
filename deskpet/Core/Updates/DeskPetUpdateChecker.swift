//
//  DeskPetUpdateChecker.swift
//  DeskPet
//

import Foundation

struct DeskPetUpdate: Equatable {
    let version: String
    let build: Int
    let downloadURL: URL
    let releaseNotes: String?

    var displayVersion: String {
        "\(version) (\(build))"
    }
}

enum DeskPetUpdateChecker {
    static func fetchAvailableUpdate() async throws -> DeskPetUpdate? {
        guard let manifestURL else {
            return nil
        }

        var request = URLRequest(url: manifestURL)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            return nil
        }

        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        guard let remote = manifest.channel(for: currentChannel),
              let downloadURL = remote.downloadURL,
              isRemoteNewer(version: remote.version, build: remote.build) else {
            return nil
        }

        return DeskPetUpdate(
            version: remote.version,
            build: remote.build,
            downloadURL: downloadURL,
            releaseNotes: remote.releaseNotes
        )
    }

    private static var manifestURL: URL? {
        let override = UserDefaults.standard.string(forKey: "DeskPetUpdateManifestURL")
        let bundled = Bundle.main.object(forInfoDictionaryKey: "DeskPetUpdateManifestURL") as? String
        let value = (override ?? bundled ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return URL(string: value)
    }

    private static var currentChannel: String {
        #if DIRECT_DMG
        return "dmg"
        #else
        return "appstore"
        #endif
    }

    private static func isRemoteNewer(version remoteVersion: String, build remoteBuild: Int) -> Bool {
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let currentBuildString = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let currentBuild = Int(currentBuildString) ?? 0

        let versionComparison = compareVersion(remoteVersion, currentVersion)
        if versionComparison != 0 {
            return versionComparison > 0
        }
        return remoteBuild > currentBuild
    }

    private static func compareVersion(_ lhs: String, _ rhs: String) -> Int {
        let lhsParts = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let rhsParts = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(lhsParts.count, rhsParts.count)

        for index in 0..<count {
            let left = index < lhsParts.count ? lhsParts[index] : 0
            let right = index < rhsParts.count ? rhsParts[index] : 0
            if left != right {
                return left > right ? 1 : -1
            }
        }
        return 0
    }
}

private struct UpdateManifest: Decodable {
    let version: String?
    let build: Int?
    let downloadURL: URL?
    let releaseNotes: String?
    let dmg: UpdateChannel?
    let appstore: UpdateChannel?

    func channel(for name: String) -> UpdateChannel? {
        switch name {
        case "dmg":
            return dmg ?? flatChannel
        case "appstore":
            return appstore ?? flatChannel
        default:
            return flatChannel
        }
    }

    private var flatChannel: UpdateChannel? {
        guard let version, let build else {
            return nil
        }
        return UpdateChannel(
            version: version,
            build: build,
            downloadURL: downloadURL,
            releaseNotes: releaseNotes
        )
    }

    enum CodingKeys: String, CodingKey {
        case version
        case build
        case downloadURL
        case downloadUrl
        case download_url
        case releaseNotes
        case release_notes
        case dmg
        case appstore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        build = try container.decodeLossyIntIfPresent(forKey: .build)
        downloadURL = try container.decodeURLIfPresent(keys: [.downloadURL, .downloadUrl, .download_url])
        releaseNotes = try container.decodeStringIfPresent(keys: [.releaseNotes, .release_notes])
        dmg = try container.decodeIfPresent(UpdateChannel.self, forKey: .dmg)
        appstore = try container.decodeIfPresent(UpdateChannel.self, forKey: .appstore)
    }
}

private struct UpdateChannel: Decodable {
    let version: String
    let build: Int
    let downloadURL: URL?
    let releaseNotes: String?

    enum CodingKeys: String, CodingKey {
        case version
        case build
        case downloadURL
        case downloadUrl
        case download_url
        case releaseNotes
        case release_notes
    }

    init(
        version: String,
        build: Int,
        downloadURL: URL?,
        releaseNotes: String?
    ) {
        self.version = version
        self.build = build
        self.downloadURL = downloadURL
        self.releaseNotes = releaseNotes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(String.self, forKey: .version)
        build = try container.decodeLossyInt(forKey: .build)
        downloadURL = try container.decodeURLIfPresent(keys: [.downloadURL, .downloadUrl, .download_url])
        releaseNotes = try container.decodeStringIfPresent(keys: [.releaseNotes, .release_notes])
    }
}

private extension KeyedDecodingContainer {
    func decodeLossyInt(forKey key: Key) throws -> Int {
        if let value = try? decode(Int.self, forKey: key) {
            return value
        }
        if let value = try? decode(String.self, forKey: key),
           let intValue = Int(value) {
            return intValue
        }
        return 0
    }

    func decodeLossyIntIfPresent(forKey key: Key) throws -> Int? {
        if let value = try? decode(Int.self, forKey: key) {
            return value
        }
        if let value = try? decode(String.self, forKey: key),
           let intValue = Int(value) {
            return intValue
        }
        return nil
    }

    func decodeURLIfPresent(keys: [Key]) throws -> URL? {
        for key in keys {
            if let value = try decodeIfPresent(String.self, forKey: key) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: trimmed) {
                    return url
                }
            }
        }
        return nil
    }

    func decodeStringIfPresent(keys: [Key]) throws -> String? {
        for key in keys {
            if let value = try? decodeIfPresent(String.self, forKey: key) {
                return value
            }
        }
        return nil
    }
}
