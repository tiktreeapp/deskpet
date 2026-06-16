//
//  PetConfig.swift
//  DeskPet
//

import Foundation

struct PetProfile: Codable, Identifiable, Equatable {
    let id: String
    var name: String
}

enum PetAssetKind: String, Codable, CaseIterable, Identifiable {
    case image
    case video
    case animation

    var id: String { rawValue }
}

struct PetAsset: Codable, Identifiable, Equatable {
    let id: String
    var petID: String
    var name: String
    var fileName: String
    var relativePath: String
    var kind: PetAssetKind
    var isBundled: Bool
    var sourceFileName: String?
    var sourceRelativePath: String?

    var fileExtension: String {
        URL(fileURLWithPath: fileName).pathExtension.lowercased()
    }

    var displayExtension: String {
        guard let sourceFileName else {
            return fileExtension
        }

        return URL(fileURLWithPath: sourceFileName).pathExtension.lowercased()
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case petID
        case name
        case fileName
        case relativePath
        case kind
        case isBundled
        case sourceFileName
        case sourceRelativePath
    }

    init(
        id: String,
        petID: String,
        name: String,
        fileName: String,
        relativePath: String,
        kind: PetAssetKind,
        isBundled: Bool,
        sourceFileName: String?,
        sourceRelativePath: String?
    ) {
        self.id = id
        self.petID = petID
        self.name = name
        self.fileName = fileName
        self.relativePath = relativePath
        self.kind = kind
        self.isBundled = isBundled
        self.sourceFileName = sourceFileName
        self.sourceRelativePath = sourceRelativePath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        petID = try container.decodeIfPresent(String.self, forKey: .petID) ?? "默认"
        name = try container.decode(String.self, forKey: .name)
        fileName = try container.decode(String.self, forKey: .fileName)
        relativePath = try container.decode(String.self, forKey: .relativePath)
        kind = try container.decode(PetAssetKind.self, forKey: .kind)
        isBundled = try container.decode(Bool.self, forKey: .isBundled)
        sourceFileName = try container.decodeIfPresent(String.self, forKey: .sourceFileName)
        sourceRelativePath = try container.decodeIfPresent(String.self, forKey: .sourceRelativePath)
    }
}

enum InteractionMode: String, Codable, CaseIterable, Identifiable {
    case textOnly
    case actionAsset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .textOnly:
            "纯语言"
        case .actionAsset:
            "动作素材"
        }
    }
}

struct InteractionButtonConfig: Codable, Identifiable, Equatable {
    var id: String
    var petID: String
    var emoji: String
    var name: String
    var responses: [String]
    var mode: InteractionMode
    var actionAssetID: String?
    var actionDuration: Double
    var promptBefore: String
    var promptAfter: String
    var voiceAfter: String
    var voiceAfterDisplayName: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case petID
        case emoji
        case name
        case responses
        case mode
        case actionAssetID
        case actionDuration
        case promptBefore
        case promptAfter
        case voiceAfter
        case voiceAfterDisplayName
    }

    init(
        id: String,
        petID: String,
        emoji: String,
        name: String,
        responses: [String],
        mode: InteractionMode,
        actionAssetID: String?,
        actionDuration: Double,
        promptBefore: String,
        promptAfter: String,
        voiceAfter: String,
        voiceAfterDisplayName: String?
    ) {
        self.id = id
        self.petID = petID
        self.emoji = emoji
        self.name = name
        self.responses = responses
        self.mode = mode
        self.actionAssetID = actionAssetID
        self.actionDuration = actionDuration
        self.promptBefore = promptBefore
        self.promptAfter = promptAfter
        self.voiceAfter = voiceAfter
        self.voiceAfterDisplayName = voiceAfterDisplayName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        petID = try container.decodeIfPresent(String.self, forKey: .petID) ?? ""
        emoji = try container.decode(String.self, forKey: .emoji)
        name = try container.decode(String.self, forKey: .name)
        responses = try container.decode([String].self, forKey: .responses)
        mode = try container.decode(InteractionMode.self, forKey: .mode)
        actionAssetID = try container.decodeIfPresent(String.self, forKey: .actionAssetID)
        actionDuration = try container.decode(Double.self, forKey: .actionDuration)
        promptBefore = try container.decode(String.self, forKey: .promptBefore)
        promptAfter = try container.decode(String.self, forKey: .promptAfter)
        voiceAfter = try container.decode(String.self, forKey: .voiceAfter)
        voiceAfterDisplayName = try container.decodeIfPresent(String.self, forKey: .voiceAfterDisplayName)
    }
}

struct InteractionCycleSettings: Codable, Equatable {
    var petID: String
    var autoCycleEnabled: Bool
    var autoCycleInterval: Double

    init(petID: String, autoCycleEnabled: Bool, autoCycleInterval: Double) {
        self.petID = petID
        self.autoCycleEnabled = autoCycleEnabled
        self.autoCycleInterval = autoCycleInterval
    }

    private enum CodingKeys: String, CodingKey {
        case petID
        case autoCycleEnabled
        case autoCycleInterval
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        petID = try container.decodeIfPresent(String.self, forKey: .petID) ?? ""
        autoCycleEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoCycleEnabled) ?? false
        autoCycleInterval = try container.decodeIfPresent(Double.self, forKey: .autoCycleInterval) ?? 30
    }
}

struct IdleMessageConfig: Codable, Identifiable, Equatable {
    let id: String
    var petID: String
    var text: String
    var enabled: Bool

    init(id: String, petID: String, text: String, enabled: Bool) {
        self.id = id
        self.petID = petID
        self.text = text
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case petID
        case text
        case enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        petID = try container.decodeIfPresent(String.self, forKey: .petID) ?? ""
        text = try container.decode(String.self, forKey: .text)
        enabled = try container.decode(Bool.self, forKey: .enabled)
    }
}

struct AppearanceSettings: Codable, Equatable {
    struct HealthGuardianSettings: Codable, Equatable {
        var title: String
        var isEnabled: Bool
        var appearanceDelay: Double
        var petSize: Double
        var forcedRestDuration: Double
        var restReminders: [String]

        static let `default` = HealthGuardianSettings(
            title: "桌宠健康官",
            isEnabled: false,
            appearanceDelay: 30 * 60,
            petSize: 800,
            forcedRestDuration: 3 * 60,
            restReminders: defaultRestReminders
        )

        static let defaultRestReminders = [
            "起身伸个懒腰",
            "看风景注意护眼",
            "提个肛有助拉撒",
            "放个水有助吃喝",
            "来杯咖啡醒脑",
            "来杯茶放松心情"
        ]

        private enum CodingKeys: String, CodingKey {
            case title
            case isEnabled
            case appearanceDelay
            case petSize
            case forcedRestDuration
            case restReminders
        }

        init(
            title: String,
            isEnabled: Bool,
            appearanceDelay: Double,
            petSize: Double,
            forcedRestDuration: Double,
            restReminders: [String]
        ) {
            self.title = title
            self.isEnabled = isEnabled
            self.appearanceDelay = appearanceDelay
            self.petSize = petSize
            self.forcedRestDuration = forcedRestDuration
            self.restReminders = restReminders
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decodeIfPresent(String.self, forKey: .title) ?? "桌宠健康官"
            isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
            appearanceDelay = try container.decodeIfPresent(Double.self, forKey: .appearanceDelay) ?? 30 * 60
            petSize = try container.decodeIfPresent(Double.self, forKey: .petSize) ?? 800
            forcedRestDuration = try container.decodeIfPresent(Double.self, forKey: .forcedRestDuration) ?? 3 * 60
            restReminders = try container.decodeIfPresent([String].self, forKey: .restReminders) ?? Self.defaultRestReminders
        }
    }

    var petSize: Double
    var messageDisplayDuration: Double
    var healthGuardian: HealthGuardianSettings

    static let `default` = AppearanceSettings(
        petSize: 260,
        messageDisplayDuration: 4,
        healthGuardian: .default
    )
}

struct PetConfiguration: Codable, Equatable {
    var selectedPetID: String
    var pets: [PetProfile]
    var selectedAssetID: String
    var defaultAnimationAssetID: String?
    var afterInteractionAssetID: String?
    var assets: [PetAsset]
    var interactionButtons: [InteractionButtonConfig]
    var interactionCycleSettings: [InteractionCycleSettings]
    var idleMessages: [IdleMessageConfig]
    var appearance: AppearanceSettings
    var directDMGUnlocked: Bool
    var redeemedCodeHashes: [String]

    private enum CodingKeys: String, CodingKey {
        case selectedPetID
        case pets
        case selectedAssetID
        case defaultAnimationAssetID
        case afterInteractionAssetID
        case assets
        case interactionButtons
        case interactionCycleSettings
        case idleMessages
        case appearance
        case directDMGUnlocked
        case redeemedCodeHashes
    }

    init(
        selectedPetID: String,
        pets: [PetProfile],
        selectedAssetID: String,
        defaultAnimationAssetID: String?,
        afterInteractionAssetID: String?,
        assets: [PetAsset],
        interactionButtons: [InteractionButtonConfig],
        interactionCycleSettings: [InteractionCycleSettings],
        idleMessages: [IdleMessageConfig],
        appearance: AppearanceSettings,
        directDMGUnlocked: Bool = false,
        redeemedCodeHashes: [String] = []
    ) {
        self.selectedPetID = selectedPetID
        self.pets = pets
        self.selectedAssetID = selectedAssetID
        self.defaultAnimationAssetID = defaultAnimationAssetID
        self.afterInteractionAssetID = afterInteractionAssetID
        self.assets = assets
        self.interactionButtons = interactionButtons
        self.interactionCycleSettings = interactionCycleSettings
        self.idleMessages = idleMessages
        self.appearance = appearance
        self.directDMGUnlocked = directDMGUnlocked
        self.redeemedCodeHashes = redeemedCodeHashes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedAssets = try container.decodeIfPresent([PetAsset].self, forKey: .assets) ?? []
        let availablePets = try container.decodeIfPresent([PetProfile].self, forKey: .pets) ?? [PetProfile(id: "默认", name: "默认")]

        selectedPetID = try container.decodeIfPresent(String.self, forKey: .selectedPetID) ?? availablePets.first?.id ?? "默认"
        pets = availablePets
        selectedAssetID = try container.decodeIfPresent(String.self, forKey: .selectedAssetID) ?? decodedAssets.first?.id ?? ""
        defaultAnimationAssetID = try container.decodeIfPresent(String.self, forKey: .defaultAnimationAssetID)
        afterInteractionAssetID = try container.decodeIfPresent(String.self, forKey: .afterInteractionAssetID)
        assets = decodedAssets.map { asset in
            var next = asset
            if next.petID.isEmpty {
                next.petID = "默认"
            }
            return next
        }
        interactionButtons = try container.decodeIfPresent([InteractionButtonConfig].self, forKey: .interactionButtons) ?? PetConfiguration.default.interactionButtons
        interactionCycleSettings = try container.decodeIfPresent([InteractionCycleSettings].self, forKey: .interactionCycleSettings) ?? PetConfiguration.default.interactionCycleSettings
        idleMessages = try container.decodeIfPresent([IdleMessageConfig].self, forKey: .idleMessages) ?? PetConfiguration.default.idleMessages
        appearance = try container.decodeIfPresent(AppearanceSettings.self, forKey: .appearance) ?? .default
        directDMGUnlocked = try container.decodeIfPresent(Bool.self, forKey: .directDMGUnlocked) ?? false
        redeemedCodeHashes = try container.decodeIfPresent([String].self, forKey: .redeemedCodeHashes) ?? []
        normalizeInteractionConfiguration()
        normalizeIdleMessages()
    }

    mutating func normalizeInteractionConfiguration() {
        let fallbackPetID = selectedPetID.isEmpty ? pets.first?.id ?? "默认" : selectedPetID
        let validPetIDs = Set(pets.map(\.id))
        let legacyButtons = interactionButtons.filter { $0.petID.isEmpty }

        if !legacyButtons.isEmpty {
            var migratedButtons = interactionButtons.filter { !$0.petID.isEmpty && validPetIDs.contains($0.petID) }
            for pet in pets {
                let hasPetSpecificButtons = migratedButtons.contains { $0.petID == pet.id }
                if hasPetSpecificButtons {
                    continue
                }
                migratedButtons.append(contentsOf: legacyButtons.map { legacy in
                    var next = legacy
                    next.id = UUID().uuidString
                    next.petID = pet.id
                    return next
                })
            }
            interactionButtons = migratedButtons
        } else {
            interactionButtons = interactionButtons.compactMap { button in
                var next = button
                if next.petID.isEmpty {
                    next.petID = fallbackPetID
                }
                return validPetIDs.contains(next.petID) ? next : nil
            }
        }

        interactionCycleSettings = interactionCycleSettings.compactMap { setting in
            var next = setting
            if next.petID.isEmpty {
                next.petID = fallbackPetID
            }
            guard validPetIDs.contains(next.petID) else {
                return nil
            }
            if next.autoCycleInterval <= 0 {
                next.autoCycleInterval = 30
            }
            return next
        }

        for pet in pets where !interactionCycleSettings.contains(where: { $0.petID == pet.id }) {
            interactionCycleSettings.append(Self.defaultInteractionCycleSettings(for: pet.id))
        }
    }

    func interactionButtons(for petID: String) -> [InteractionButtonConfig] {
        interactionButtons.filter { $0.petID == petID }
    }

    func interactionCycleSettings(for petID: String) -> InteractionCycleSettings {
        interactionCycleSettings.first(where: { $0.petID == petID })
            ?? Self.defaultInteractionCycleSettings(for: petID)
    }

    mutating func normalizeIdleMessages() {
        let fallbackPetID = selectedPetID.isEmpty ? pets.first?.id ?? "默认" : selectedPetID
        let oldDefaultTexts = Set(["今天也要摸鱼吗？", "喵，我在这里陪你。", "休息一下，看看窗外。"])

        idleMessages = idleMessages.map { message in
            var next = message
            if next.petID.isEmpty {
                next.petID = fallbackPetID
            }
            return next
        }

        for pet in pets {
            let messagesForPet = idleMessages.filter { $0.petID == pet.id }
            let textsForPet = Set(messagesForPet.map(\.text))
            if messagesForPet.isEmpty || textsForPet == oldDefaultTexts {
                idleMessages.removeAll { $0.petID == pet.id }
                idleMessages.append(contentsOf: Self.defaultIdleMessages(for: pet.id))
            }
        }
    }

    static func defaultIdleMessages(for petID: String) -> [IdleMessageConfig] {
        [
            IdleMessageConfig(id: UUID().uuidString, petID: petID, text: "主人，我在这里陪你：）", enabled: true),
            IdleMessageConfig(id: UUID().uuidString, petID: petID, text: "记得多喝水，主人~", enabled: true),
            IdleMessageConfig(id: UUID().uuidString, petID: petID, text: "休息一下，看看窗外~", enabled: true)
        ]
    }

    static func defaultInteractionButtons(for petID: String) -> [InteractionButtonConfig] {
        [
            InteractionButtonConfig(
                id: UUID().uuidString,
                petID: petID,
                emoji: "✋",
                name: "摸摸",
                responses: ["喵，好舒服", "再摸一下嘛", "呼噜呼噜"],
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 4,
                promptBefore: "伸手摸摸猫猫",
                promptAfter: "猫猫眯起了眼睛",
                voiceAfter: "",
                voiceAfterDisplayName: nil
            ),
            InteractionButtonConfig(
                id: UUID().uuidString,
                petID: petID,
                emoji: "🧶",
                name: "逗它",
                responses: ["抓到了！", "再来一次", "猫猫盯住了你"],
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 4,
                promptBefore: "拿出玩具",
                promptAfter: "猫猫跳了起来",
                voiceAfter: "",
                voiceAfterDisplayName: nil
            )
        ]
    }

    static func defaultInteractionCycleSettings(for petID: String) -> InteractionCycleSettings {
        InteractionCycleSettings(petID: petID, autoCycleEnabled: false, autoCycleInterval: 30)
    }

    static let `default` = PetConfiguration(
        selectedPetID: "默认",
        pets: [
            PetProfile(id: "默认", name: "默认")
        ],
        selectedAssetID: "",
        defaultAnimationAssetID: nil,
        afterInteractionAssetID: nil,
        assets: [],
        interactionButtons: PetConfiguration.defaultInteractionButtons(for: "默认"),
        interactionCycleSettings: [PetConfiguration.defaultInteractionCycleSettings(for: "默认")],
        idleMessages: [
            IdleMessageConfig(id: UUID().uuidString, petID: "默认", text: "主人，我在这里陪你：）", enabled: true),
            IdleMessageConfig(id: UUID().uuidString, petID: "默认", text: "记得多喝水，主人~", enabled: true),
            IdleMessageConfig(id: UUID().uuidString, petID: "默认", text: "休息一下，看看窗外~", enabled: true)
        ],
        appearance: .default,
        directDMGUnlocked: false,
        redeemedCodeHashes: []
    )
}
