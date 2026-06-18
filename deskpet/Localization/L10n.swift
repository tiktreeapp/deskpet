//
//  L10n.swift
//  DeskPet
//

import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"

    static let userDefaultsKey = "deskpet.selectedAppLanguage"

    var id: String { rawValue }

    var bundleLanguageCode: String { rawValue }

    var localeIdentifier: String { rawValue }

    var displayName: String {
        switch self {
        case .english:
            "English"
        case .simplifiedChinese:
            "简体中文"
        case .traditionalChinese:
            "繁體中文"
        }
    }

    var isEnglish: Bool {
        self == .english
    }

    static var current: AppLanguage {
        if let rawValue = UserDefaults.standard.string(forKey: userDefaultsKey),
           let stored = AppLanguage(rawValue: rawValue) {
            return stored
        }

        let preferred = Locale.preferredLanguages.first?.lowercased() ?? Locale.current.identifier.lowercased()
        if preferred.hasPrefix("zh-hant") || preferred.hasPrefix("zh-tw") || preferred.hasPrefix("zh-hk") {
            return .traditionalChinese
        }
        if preferred.hasPrefix("zh") {
            return .simplifiedChinese
        }
        return .english
    }

    static func persist(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: userDefaultsKey)
    }
}

enum L10n {
    nonisolated static var currentAppLanguage: AppLanguage {
        AppLanguage.current
    }

    nonisolated private static var currentBundle: Bundle {
        guard let path = Bundle.main.path(forResource: currentAppLanguage.bundleLanguageCode, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        return bundle
    }

    nonisolated static func tr(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: currentBundle, value: key, comment: "")
    }

    nonisolated static func format(_ key: String, arguments: [CVarArg]) -> String {
        String(format: tr(key), locale: Locale(identifier: currentAppLanguage.localeIdentifier), arguments: arguments)
    }

    nonisolated static var defaultPetDisplayName: String {
        tr("pet.default.name")
    }

    nonisolated static var defaultTapMessages: [String] {
        [
            tr("floating.tap_fallback.1"),
            tr("floating.tap_fallback.2"),
            tr("floating.tap_fallback.3")
        ]
    }

    nonisolated static var defaultRestReminders: [String] {
        if currentAppLanguage.isEnglish {
            return [
                tr("health_guardian.reminder.1"),
                tr("health_guardian.reminder.2"),
                tr("health_guardian.reminder.5")
            ]
        }

        return [
            tr("health_guardian.reminder.1"),
            tr("health_guardian.reminder.2"),
            tr("health_guardian.reminder.3"),
            tr("health_guardian.reminder.4"),
            tr("health_guardian.reminder.5"),
            tr("health_guardian.reminder.6")
        ]
    }

    nonisolated static var defaultIdleMessages: [String] {
        [
            tr("idle.default.1"),
            tr("idle.default.2"),
            tr("idle.default.3")
        ]
    }

    nonisolated static var defaultInteractionPrimaryResponses: [String] {
        [
            tr("interaction.default.primary.response.1"),
            tr("interaction.default.primary.response.2"),
            tr("interaction.default.primary.response.3")
        ]
    }

    nonisolated static var defaultInteractionSecondaryResponses: [String] {
        [
            tr("interaction.default.secondary.response.1"),
            tr("interaction.default.secondary.response.2"),
            tr("interaction.default.secondary.response.3")
        ]
    }
}
