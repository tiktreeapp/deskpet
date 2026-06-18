//
//  ControlPanelWindowController.swift
//  DeskPet
//

import AppKit

enum ControlPanelSection: String {
    case assets
    case interactions
    case healthGuardian
    case appearance
    case settingsInfo
}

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

        window.title = L10n.tr("window.control_panel.title")
        window.appearance = NSAppearance(named: .aqua)
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(appState: AppState, section: ControlPanelSection? = nil, refreshContent: Bool = false) {
        if panelView == nil || boundAppState !== appState {
            panelView = AppKitControlPanelView(appState: appState)
            boundAppState = appState
            window?.contentView = panelView
        } else if refreshContent {
            panelView?.refreshContent()
        }
        if let section {
            panelView?.selectSection(section)
        }
        guard let window else { return }
        NSApp.setActivationPolicy(.regular)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        window.setContentSize(NSSize(width: 680, height: 700))
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.deminiaturize(nil)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshIfBound(to appState: AppState) {
        guard boundAppState === appState else {
            return
        }
        panelView?.refreshContent()
    }

    func reloadLocalizedChrome(appState: AppState) {
        window?.title = L10n.tr("window.control_panel.title")
        guard boundAppState === appState else {
            return
        }
        panelView?.reloadLocalizedUI()
    }
}
