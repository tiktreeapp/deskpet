//
//  deskpetApp.swift
//  deskpet
//
//  Created by apple on 5/11/26.
//

import SwiftUI
import CoreData

@main
struct deskpetApp: App {
    let persistenceController = PersistenceController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
        }
    }
}
