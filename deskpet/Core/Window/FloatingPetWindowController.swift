//
//  FloatingPetWindowController.swift
//  DeskPet
//

import Combine
import AppKit

@MainActor
final class FloatingPetWindowController: NSWindowController {
    private let viewModel: FloatingPetViewModel
    private var cancellables = Set<AnyCancellable>()
    private let controlPanelAction: () -> Void

    init(viewModel: FloatingPetViewModel, controlPanelAction: @escaping () -> Void) {
        self.viewModel = viewModel
        self.controlPanelAction = controlPanelAction

        let contentRect = NSRect(origin: .zero, size: Self.windowSize(for: viewModel.petSize))
        let panel = FloatingPetPanel(contentRect: contentRect)
        panel.appearance = NSAppearance(named: .aqua)
        let contentView = AppKitFloatingPetView(
            viewModel: viewModel,
            controlPanelAction: controlPanelAction
        )

        contentView.frame = contentRect
        panel.contentView = contentView

        super.init(window: panel)

        positionNearBottomRight(panel)
        bindWindowSize(panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.orderFrontRegardless()
    }

    private func positionNearBottomRight(_ panel: NSPanel) {
        guard let screen = NSScreen.main else {
            panel.center()
            return
        }

        let margin: CGFloat = 56
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.maxX - panel.frame.width - margin,
            y: visibleFrame.minY + margin
        )

        panel.setFrameOrigin(origin)
    }

    private func bindWindowSize(_ panel: NSPanel) {
        viewModel.$configuration
            .sink { [weak panel] configuration in
                guard let panel else { return }
                let size = Self.windowSize(for: CGFloat(configuration.appearance.petSize))
                var frame = panel.frame
                frame.origin.y += frame.height - size.height
                frame.size = size
                panel.setFrame(frame, display: true)
                panel.contentView?.frame = NSRect(origin: .zero, size: size)
                panel.contentView?.needsLayout = true
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
            }
            .store(in: &cancellables)

        viewModel.$isPetVisible
            .removeDuplicates()
            .sink { [weak panel] isVisible in
                guard let panel else { return }
                if isVisible {
                    panel.orderFrontRegardless()
                } else {
                    panel.orderOut(nil)
                }
            }
            .store(in: &cancellables)
    }

    private static func windowSize(for petSize: CGFloat) -> NSSize {
        NSSize(width: petSize + 170, height: petSize + 190)
    }
}
