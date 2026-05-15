//
//  PetAction.swift
//  DeskPet
//

import Foundation

enum ActionType: String, Codable {
    case idle
    case touch
    case happy
    case angry
    case sleep
    case custom
}

struct PetAction: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let filePath: String
    let duration: Double
    let loop: Bool
    let type: ActionType
}
