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

    func reloadLocalizedChrome() {
        guard let contentView = window?.contentView as? AppKitFloatingPetView else {
            return
        }
        contentView.reloadLocalizedUI()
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

    private var isShowingHealthGuardianSession: Bool {
        viewModel.guardianReminderText != nil || viewModel.guardianCountdownText != nil
    }

    private var isShowingInteractionBubble: Bool {
        let text = viewModel.bubbleText?.trimmingCharacters(in: .whitespacesAndNewlines)
        return !(text?.isEmpty ?? true)
    }

    private func bindWindowSize(_ panel: NSPanel) {
        viewModel.$configuration
            .sink { [weak self, weak panel] _ in
                guard let self, let panel else { return }
                self.resize(panel)
            }
            .store(in: &cancellables)

        viewModel.$guardianReminderText
            .sink { [weak self, weak panel] _ in
                guard let self, let panel else { return }
                self.resize(panel)
            }
            .store(in: &cancellables)

        viewModel.$guardianCountdownText
            .sink { [weak self, weak panel] _ in
                guard let self, let panel else { return }
                self.resize(panel)
            }
            .store(in: &cancellables)

        viewModel.$bubbleText
            .sink { [weak self, weak panel] _ in
                guard let self, let panel else { return }
                self.resize(panel)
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

    private func resize(_ panel: NSPanel) {
        let size = Self.windowSize(
            for: viewModel.petSize,
            reservesHealthGuardianMessageWidth: isShowingHealthGuardianSession,
            reservesInteractionBubbleWidth: isShowingInteractionBubble
        )
        var frame = panel.frame
        frame.size = size
        if let screen = panel.screen ?? NSScreen.main {
            let visibleFrame = screen.visibleFrame
            if isShowingHealthGuardianSession {
                frame.origin.y = visibleFrame.minY
            } else if panel.frame.size != size {
                frame.origin.y += panel.frame.height - size.height
            }
            frame.origin.x = min(frame.origin.x, visibleFrame.maxX - size.width - 12)
            frame.origin.x = max(frame.origin.x, visibleFrame.minX + 12)
        } else if panel.frame.size != size {
            frame.origin.y += panel.frame.height - size.height
        }
        panel.setFrame(frame, display: true)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        panel.contentView?.needsLayout = true
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    private static func windowSize(
        for petSize: CGFloat,
        reservesHealthGuardianMessageWidth: Bool = false,
        reservesInteractionBubbleWidth: Bool = false
    ) -> NSSize {
        let baseWidth = petSize + 170
        let width: CGFloat
        if reservesHealthGuardianMessageWidth {
            width = max(baseWidth, petSize + 280)
        } else if reservesInteractionBubbleWidth {
            width = max(baseWidth, 452)
        } else {
            width = baseWidth
        }
        return NSSize(width: width, height: petSize + 190)
    }
}
