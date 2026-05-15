//
//  AppDelegate.swift
//  DeskPet
//

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState?
    private var floatingPetWindowController: FloatingPetWindowController?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let appState = AppState()
        self.appState = appState

        let windowController = FloatingPetWindowController(
            viewModel: appState.floatingPetViewModel,
            controlPanelAction: { [weak appState] in
                appState?.presentControlPanel()
            }
        )
        floatingPetWindowController = windowController
        windowController.showWindow(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            appState?.presentControlPanel()
        }
        return true
    }
}
