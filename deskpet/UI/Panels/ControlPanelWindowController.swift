//
//  ControlPanelWindowController.swift
//  DeskPet
//

import AppKit

@MainActor
final class ControlPanelWindowController: NSWindowController {
    static let shared = ControlPanelWindowController()
    private weak var boundAppState: AppState?
    private var panelView: AppKitControlPanelView?

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 700),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )

        window.title = "DeskPet 控制面板"
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(appState: AppState) {
        if panelView == nil || boundAppState !== appState {
            panelView = AppKitControlPanelView(appState: appState)
            boundAppState = appState
            window?.contentView = panelView
        }
        window?.setContentSize(NSSize(width: 680, height: 700))
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
