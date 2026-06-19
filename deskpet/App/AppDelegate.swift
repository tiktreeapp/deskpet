//
//  AppDelegate.swift
//  DeskPet
//

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState?
    private var floatingPetWindowController: FloatingPetWindowController?
    private var restBlockWindowController: RestBlockWindowController?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .aqua)
        configureMainMenu()

        let appState = AppState()
        self.appState = appState

        let windowController = FloatingPetWindowController(
            viewModel: appState.floatingPetViewModel,
            controlPanelAction: { [weak self] in
                self?.appState?.presentControlPanel(section: .assets)
            }
        )
        floatingPetWindowController = windowController
        restBlockWindowController = RestBlockWindowController(viewModel: appState.floatingPetViewModel)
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

    @objc private func showControlPanelFromMenu(_ sender: Any?) {
        Task { @MainActor in
            appState?.presentControlPanel()
        }
    }

    @objc private func showAssetsSectionFromMenu(_ sender: Any?) {
        showControlPanelSection(.assets)
    }

    @objc private func showInteractionsSectionFromMenu(_ sender: Any?) {
        showControlPanelSection(.interactions)
    }

    @objc private func showHealthGuardianSectionFromMenu(_ sender: Any?) {
        showControlPanelSection(.healthGuardian)
    }

    @objc private func showIdleSectionFromMenu(_ sender: Any?) {
        showControlPanelSection(.appearance)
    }

    @objc private func showAppearanceSectionFromMenu(_ sender: Any?) {
        showControlPanelSection(.appearance)
    }

    @objc private func setPetSizeFromMenu(_ sender: NSMenuItem) {
        let size = Double(sender.tag)
        Task { @MainActor in
            appState?.setPetSize(size)
        }
    }

    @objc private func openHelpFromMenu(_ sender: Any?) {
        guard let url = URL(string: "https://docs.qq.com/doc/DR2dZb2REaVJxR0VJ") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func showControlPanelSection(_ section: ControlPanelSection) {
        Task { @MainActor in
            appState?.presentControlPanel(section: section)
        }
    }

    @MainActor
    func refreshLocalizedInterface(using appState: AppState) {
        configureMainMenu()
        floatingPetWindowController?.reloadLocalizedChrome()
        ControlPanelWindowController.shared.reloadLocalizedChrome(appState: appState)
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(
            withTitle: L10n.format("menu.about", arguments: [appName]),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: L10n.tr("menu.show_control_panel"),
            action: #selector(showControlPanelFromMenu(_:)),
            keyEquivalent: ","
        ).target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: L10n.format("menu.hide_app", arguments: [appName]),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: L10n.tr("menu.hide_others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: L10n.tr("menu.show_all"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: L10n.format("menu.quit_app", arguments: [appName]),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: L10n.tr("menu.file"))
        fileMenu.addItem(
            withTitle: L10n.tr("menu.assets"),
            action: #selector(showAssetsSectionFromMenu(_:)),
            keyEquivalent: "1"
        ).target = self
        fileMenu.addItem(
            withTitle: L10n.tr("menu.interactions"),
            action: #selector(showInteractionsSectionFromMenu(_:)),
            keyEquivalent: "2"
        ).target = self
        fileMenu.addItem(
            withTitle: L10n.tr("menu.health_guardian"),
            action: #selector(showHealthGuardianSectionFromMenu(_:)),
            keyEquivalent: "3"
        ).target = self
        fileMenu.addItem(
            withTitle: L10n.tr("menu.appearance"),
            action: #selector(showAppearanceSectionFromMenu(_:)),
            keyEquivalent: "4"
        ).target = self
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(
            withTitle: L10n.tr("menu.close_window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.tr("menu.edit"))
        editMenu.addItem(withTitle: L10n.tr("menu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L10n.tr("menu.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L10n.tr("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.tr("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.tr("menu.select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.tr("menu.view"))
        let sizeMenuItem = NSMenuItem()
        let sizeMenu = NSMenu(title: L10n.tr("menu.pet_size"))
        for size in [240, 480, 960, 1200] {
            let item = sizeMenu.addItem(
                withTitle: "\(size)px",
                action: #selector(setPetSizeFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = size
        }
        sizeMenuItem.title = L10n.tr("menu.pet_size")
        sizeMenuItem.submenu = sizeMenu
        viewMenu.addItem(sizeMenuItem)
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(
            withTitle: L10n.tr("menu.enter_full_screen"),
            action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f"
        ).keyEquivalentModifierMask = [.command, .control]
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.tr("menu.window"))
        windowMenu.addItem(
            withTitle: L10n.tr("menu.minimize"),
            action: #selector(NSWindow.miniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: L10n.tr("menu.zoom"),
            action: #selector(NSWindow.zoom(_:)),
            keyEquivalent: ""
        )
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(
            withTitle: L10n.tr("menu.bring_all_to_front"),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: L10n.tr("menu.help"))
        helpMenu.addItem(
            withTitle: L10n.format("menu.app_help", arguments: [appName]),
            action: #selector(openHelpFromMenu(_:)),
            keyEquivalent: "?"
        ).target = self
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = mainMenu
    }
}
