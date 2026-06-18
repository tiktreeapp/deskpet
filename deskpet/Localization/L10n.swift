//
//  L10n.swift
//  DeskPet
//

import Foundation

enum L10n {
    nonisolated static func tr(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), table: "Localizable")
    }

    nonisolated static func format(_ key: String, arguments: [CVarArg]) -> String {
        String(format: tr(key), locale: Locale.current, arguments: arguments)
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
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? Locale.current.identifier.lowercased()
        if preferred.hasPrefix("en") {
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
