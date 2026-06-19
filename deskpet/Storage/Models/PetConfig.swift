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
            L10n.tr("interaction.mode.text_only")
        case .actionAsset:
            L10n.tr("interaction.mode.action_asset")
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

        static var `default`: HealthGuardianSettings {
            HealthGuardianSettings(
                title: L10n.tr("health_guardian.title"),
                isEnabled: false,
                appearanceDelay: 30 * 60,
                petSize: 800,
                forcedRestDuration: 3 * 60,
                restReminders: defaultRestReminders
            )
        }

        static var defaultRestReminders: [String] {
            L10n.defaultRestReminders
        }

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
            title = try container.decodeIfPresent(String.self, forKey: .title) ?? L10n.tr("health_guardian.title")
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

    static var `default`: AppearanceSettings {
        AppearanceSettings(
            petSize: 260,
            messageDisplayDuration: 4,
            healthGuardian: .default
        )
    }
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
        normalizeLocalizedDefaults()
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
            if messagesForPet.isEmpty || Self.supportedIdleMessageDefaultSets.contains(textsForPet) {
                idleMessages.removeAll { $0.petID == pet.id }
                idleMessages.append(contentsOf: Self.defaultIdleMessages(for: pet.id))
            }
        }
    }

    mutating func normalizeLocalizedDefaults() {
        interactionButtons = interactionButtons.map { button in
            if Self.matchesDefaultPrimaryInteraction(button) {
                var next = button
                next.name = L10n.tr("interaction.default.primary.name")
                next.responses = L10n.defaultInteractionPrimaryResponses
                next.promptBefore = L10n.tr("interaction.default.primary.prompt_before")
                next.promptAfter = L10n.tr("interaction.default.primary.prompt_after")
                return next
            }

            if Self.matchesDefaultSecondaryInteraction(button) {
                var next = button
                next.name = L10n.tr("interaction.default.secondary.name")
                next.responses = L10n.defaultInteractionSecondaryResponses
                next.promptBefore = L10n.tr("interaction.default.secondary.prompt_before")
                next.promptAfter = L10n.tr("interaction.default.secondary.prompt_after")
                return next
            }

            return button
        }

        if Self.matchesSupportedRestReminderDefaults(appearance.healthGuardian.restReminders) {
            appearance.healthGuardian.restReminders = AppearanceSettings.HealthGuardianSettings.defaultRestReminders
        }
    }

    static func defaultIdleMessages(for petID: String) -> [IdleMessageConfig] {
        L10n.defaultIdleMessages.map {
            IdleMessageConfig(id: UUID().uuidString, petID: petID, text: $0, enabled: true)
        }
    }

    static func defaultInteractionButtons(for petID: String) -> [InteractionButtonConfig] {
        [
            InteractionButtonConfig(
                id: UUID().uuidString,
                petID: petID,
                emoji: "✋",
                name: L10n.tr("interaction.default.primary.name"),
                responses: L10n.defaultInteractionPrimaryResponses,
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 4,
                promptBefore: L10n.tr("interaction.default.primary.prompt_before"),
                promptAfter: L10n.tr("interaction.default.primary.prompt_after"),
                voiceAfter: "",
                voiceAfterDisplayName: nil
            ),
            InteractionButtonConfig(
                id: UUID().uuidString,
                petID: petID,
                emoji: "🧶",
                name: L10n.tr("interaction.default.secondary.name"),
                responses: L10n.defaultInteractionSecondaryResponses,
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 4,
                promptBefore: L10n.tr("interaction.default.secondary.prompt_before"),
                promptAfter: L10n.tr("interaction.default.secondary.prompt_after"),
                voiceAfter: "",
                voiceAfterDisplayName: nil
            )
        ]
    }

    static func defaultInteractionCycleSettings(for petID: String) -> InteractionCycleSettings {
        InteractionCycleSettings(petID: petID, autoCycleEnabled: false, autoCycleInterval: 30)
    }

    private static let supportedIdleMessageDefaultSets: [Set<String>] = [
        Set(["今天也要摸鱼吗？", "喵，我在这里陪你。", "休息一下，看看窗外。"]),
        Set(["主人，我在这里陪你：）", "记得多喝水，主人~", "休息一下，看看窗外~"]),
        Set(["主人，我在這裡陪你：）", "記得多喝水，主人~", "休息一下，看看窗外~"]),
        Set(["I'm here with you, human :)", "Don't forget to drink some water", "Take a break and look outside"])
    ]

    private static let supportedRestReminderDefaults: [[String]] = [
        ["起身伸个懒腰", "看风景注意护眼", "提个肛有助拉撒", "放个水有助吃喝", "来杯咖啡醒脑", "来杯茶放松心情"],
        ["起身伸個懶腰", "看風景注意護眼", "提個肛有助拉撒", "放個水有助吃喝", "來杯咖啡醒腦", "來杯茶放鬆心情"],
        [
            "Stand up and stretch",
            "Look into the distance and rest your eyes",
            "Tighten your core for a quick reset",
            "Take a water break",
            "Grab a coffee to recharge",
            "Have some tea and relax"
        ],
        [
            "Stand up and stretch",
            "Look into the distance and rest your eyes",
            "Grab a coffee to recharge"
        ]
    ]

    private static func matchesSupportedRestReminderDefaults(_ reminders: [String]) -> Bool {
        let normalizedReminders = normalizedReminderList(reminders)
        return supportedRestReminderDefaults.contains { candidate in
            normalizedReminderList(candidate) == normalizedReminders
        }
    }

    private static func normalizedReminderList(_ reminders: [String]) -> [String] {
        reminders
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func matchesDefaultPrimaryInteraction(_ button: InteractionButtonConfig) -> Bool {
        guard ["✋", "✋🏻"].contains(button.emoji) else {
            return false
        }

        return supportedPrimaryInteractionDefaults.contains {
            button.name == $0.name &&
            button.responses == $0.responses &&
            button.promptBefore == $0.promptBefore &&
            button.promptAfter == $0.promptAfter
        }
    }

    private static func matchesDefaultSecondaryInteraction(_ button: InteractionButtonConfig) -> Bool {
        guard button.emoji == "🧶" else {
            return false
        }

        return supportedSecondaryInteractionDefaults.contains {
            button.name == $0.name &&
            button.responses == $0.responses &&
            button.promptBefore == $0.promptBefore &&
            button.promptAfter == $0.promptAfter
        }
    }

    private static let supportedPrimaryInteractionDefaults: [(name: String, responses: [String], promptBefore: String, promptAfter: String)] = [
        ("摸摸", ["喵，好舒服", "再摸一下嘛", "呼噜呼噜"], "伸手摸摸猫猫", "猫猫眯起了眼睛"),
        ("摸摸", ["喵，好舒服", "再摸一下嘛", "呼嚕呼嚕"], "伸手摸摸貓貓", "貓貓瞇起了眼睛"),
        ("Pet", ["Meow, that feels great", "One more time", "Purr purr"], "Reach out and pet the kitty", "The kitty squints happily"),
        ("Pat", ["Meow, that feels great", "One more time", "Purr purr"], "Reach out and pet the kitty", "The kitty squints happily")
    ]

    private static let supportedSecondaryInteractionDefaults: [(name: String, responses: [String], promptBefore: String, promptAfter: String)] = [
        ("逗它", ["抓到了！", "再来一次", "猫猫盯住了你"], "拿出玩具", "猫猫跳了起来"),
        ("逗牠", ["抓到了！", "再來一次", "貓貓盯住了你"], "拿出玩具", "貓貓跳了起來"),
        ("Tease", ["Got it!", "Again!", "The kitty is staring at you"], "Take out a toy", "The kitty jumps up"),
        ("Yarn", ["Caught it!", "Throw it again!", "The kitty is locked on"], "Take out the yarn ball", "The kitty leaps after it")
    ]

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
        idleMessages: PetConfiguration.defaultIdleMessages(for: "默认"),
        appearance: .default,
        directDMGUnlocked: false,
        redeemedCodeHashes: []
    )
}
