//
//  RestBlockWindowController.swift
//  DeskPet
//

import AppKit
import Combine

@MainActor
final class RestBlockWindowController: NSWindowController {
    private let viewModel: FloatingPetViewModel
    private var cancellables = Set<AnyCancellable>()

    init(viewModel: FloatingPetViewModel) {
        self.viewModel = viewModel

        let window = RestBlockWindow(
            contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        )
        super.init(window: window)
        bindVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func bindVisibility() {
        viewModel.$isBlockingInteraction
            .removeDuplicates()
            .sink { [weak self] isBlocking in
                guard let self, let window = self.window else { return }
                if isBlocking {
                    if let screen = NSScreen.main {
                        window.setFrame(screen.frame, display: true)
                    }
                    window.orderFrontRegardless()
                    window.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                } else {
                    window.orderOut(nil)
                }
            }
            .store(in: &cancellables)
    }
}

private final class RestBlockWindow: NSWindow {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.04)
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        ignoresMouseEvents = false
        hasShadow = false
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}
