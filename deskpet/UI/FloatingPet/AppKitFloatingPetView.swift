//
//  AppKitFloatingPetView.swift
//  DeskPet
//

import AppKit
import AVFoundation
import Combine
import CoreFoundation
import ImageIO

@MainActor
final class AppKitFloatingPetView: NSView {
    private let viewModel: FloatingPetViewModel
    private let controlPanelAction: () -> Void
    private let mediaView = PetMediaPlaybackView()
    private let bubbleContainer = NSView()
    private let bubbleLabel = NSTextField(labelWithString: "")
    private let countdownContainer = NSView()
    private let countdownStack = NSStackView()
    private let countdownIconView = NSImageView()
    private let countdownLabel = NSTextField(labelWithString: "")
    private let buttonStack = NSStackView()
    private let settingsButton = FloatingActionButton(title: L10n.tr("floating.settings"), target: nil, action: nil)
    private let quitButton = FloatingActionButton(title: L10n.tr("floating.quit"), target: nil, action: nil)
    private var cancellables = Set<AnyCancellable>()
    private let resolver = PetAssetResolver()
    private var loadedMediaURL: URL?
    private var loadedAssetID: String?
    private var loadedPlaybackID = UUID()
    private var prewarmTask: Task<Void, Never>?
    private var latestBubbleText: String?
    private var latestGuardianReminderText: String?
    private var bubbleLabelBaseFont: NSFont?
    private static let floatingButtonWidth: CGFloat = 108
    private static let floatingButtonHeight: CGFloat = 32
    private static let floatingButtonCornerRadius: CGFloat = 10

    init(viewModel: FloatingPetViewModel, controlPanelAction: @escaping () -> Void) {
        self.viewModel = viewModel
        self.controlPanelAction = controlPanelAction

        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupSubviews()
        bindViewModel()
        rebuildInteractionButtons()
        refreshMedia()
        prewarmPrimaryAssets(includeInteractionAssets: true)
        refreshLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override func layout() {
        super.layout()
        refreshLayout()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
        )
    }

    override func mouseEntered(with event: NSEvent) {
        guard !viewModel.isBlockingInteraction else { return }
        viewModel.setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard !viewModel.isBlockingInteraction else { return }
        viewModel.setHovering(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !viewModel.isBlockingInteraction else { return }
        controlPanelAction()
    }

    override func mouseDown(with event: NSEvent) {
        guard !viewModel.isBlockingInteraction else { return }
        let clickPoint = convert(event.locationInWindow, from: nil)
        if !settingsButton.isHidden, settingsButton.frame.contains(clickPoint) {
            openSettings()
            return
        }
        if !quitButton.isHidden, quitButton.frame.contains(clickPoint) {
            quitApp()
            return
        }

        viewModel.setDragging(true)
        window?.performDrag(with: event)
        viewModel.setDragging(false)
    }

    private func setupSubviews() {
        mediaView.wantsLayer = true
        mediaView.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(mediaView)

        bubbleLabel.isEditable = false
        bubbleLabel.isSelectable = false
        bubbleLabel.isBezeled = false
        bubbleLabel.drawsBackground = false
        bubbleLabel.textColor = NSColor.black.withAlphaComponent(0.86)
        bubbleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        bubbleLabelBaseFont = bubbleLabel.font
        bubbleLabel.alignment = .center
        bubbleLabel.lineBreakMode = .byWordWrapping
        bubbleLabel.maximumNumberOfLines = 3
        bubbleLabel.translatesAutoresizingMaskIntoConstraints = false

        bubbleContainer.wantsLayer = true
        bubbleContainer.layer?.backgroundColor = NSColor.white.cgColor
        bubbleContainer.layer?.borderColor = NSColor.clear.cgColor
        bubbleContainer.layer?.borderWidth = 0
        bubbleContainer.layer?.cornerRadius = Self.floatingButtonCornerRadius
        bubbleContainer.layer?.shadowColor = NSColor.black.cgColor
        bubbleContainer.layer?.shadowOpacity = 0.14
        bubbleContainer.layer?.shadowOffset = NSSize(width: 0, height: -1)
        bubbleContainer.layer?.shadowRadius = 5
        bubbleContainer.layer?.masksToBounds = false
        bubbleContainer.isHidden = true
        bubbleContainer.addSubview(bubbleLabel)
        addSubview(bubbleContainer)

        NSLayoutConstraint.activate([
            bubbleLabel.leadingAnchor.constraint(equalTo: bubbleContainer.leadingAnchor, constant: 18),
            bubbleLabel.trailingAnchor.constraint(equalTo: bubbleContainer.trailingAnchor, constant: -18),
            bubbleLabel.topAnchor.constraint(equalTo: bubbleContainer.topAnchor, constant: 8),
            bubbleLabel.bottomAnchor.constraint(equalTo: bubbleContainer.bottomAnchor, constant: -8)
        ])

        countdownLabel.isEditable = false
        countdownLabel.isSelectable = false
        countdownLabel.isBezeled = false
        countdownLabel.drawsBackground = false
        countdownLabel.textColor = NSColor.black.withAlphaComponent(0.9)
        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .bold)
        countdownLabel.alignment = .center
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false

        countdownIconView.image = NSImage(systemSymbolName: "timer", accessibilityDescription: L10n.tr("floating.countdown.icon"))
        countdownIconView.contentTintColor = NSColor.black.withAlphaComponent(0.86)
        countdownIconView.imageScaling = .scaleProportionallyUpOrDown
        countdownIconView.translatesAutoresizingMaskIntoConstraints = false

        countdownStack.orientation = .horizontal
        countdownStack.alignment = .centerY
        countdownStack.spacing = 8
        countdownStack.translatesAutoresizingMaskIntoConstraints = false
        countdownStack.addArrangedSubview(countdownIconView)
        countdownStack.addArrangedSubview(countdownLabel)

        countdownContainer.wantsLayer = true
        countdownContainer.layer?.backgroundColor = NSColor.white.cgColor
        countdownContainer.layer?.cornerRadius = 14
        countdownContainer.layer?.shadowColor = NSColor.black.cgColor
        countdownContainer.layer?.shadowOpacity = 0.14
        countdownContainer.layer?.shadowOffset = NSSize(width: 0, height: -1)
        countdownContainer.layer?.shadowRadius = 5
        countdownContainer.layer?.masksToBounds = false
        countdownContainer.isHidden = true
        countdownContainer.addSubview(countdownStack)
        addSubview(countdownContainer)

        NSLayoutConstraint.activate([
            countdownStack.centerXAnchor.constraint(equalTo: countdownContainer.centerXAnchor),
            countdownStack.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor),
            countdownStack.leadingAnchor.constraint(greaterThanOrEqualTo: countdownContainer.leadingAnchor, constant: 18),
            countdownStack.trailingAnchor.constraint(lessThanOrEqualTo: countdownContainer.trailingAnchor, constant: -18),
            countdownStack.topAnchor.constraint(greaterThanOrEqualTo: countdownContainer.topAnchor, constant: 10),
            countdownStack.bottomAnchor.constraint(lessThanOrEqualTo: countdownContainer.bottomAnchor, constant: -10),
            countdownIconView.widthAnchor.constraint(equalToConstant: 22),
            countdownIconView.heightAnchor.constraint(equalToConstant: 22)
        ])

        buttonStack.orientation = .vertical
        buttonStack.alignment = .width
        buttonStack.spacing = 10
        buttonStack.isHidden = true
        addSubview(buttonStack)

        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.imagePosition = .imageLeading
        settingsButton.imageHugsTitle = true
        settingsButton.alignment = .center
        settingsButton.contentTintColor = .labelColor
        settingsButton.title = L10n.tr("floating.settings")
        settingsButton.image = NSImage(systemSymbolName: "pawprint.circle", accessibilityDescription: L10n.tr("floating.settings"))
        applyFloatingButtonStyle(settingsButton)
        settingsButton.isHidden = true
        addSubview(settingsButton)

        quitButton.target = self
        quitButton.action = #selector(quitApp)
        quitButton.imagePosition = .imageLeading
        quitButton.imageHugsTitle = true
        quitButton.alignment = .center
        quitButton.contentTintColor = .labelColor
        quitButton.title = L10n.tr("floating.quit")
        quitButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: L10n.tr("floating.quit"))
        applyFloatingButtonStyle(quitButton)
        quitButton.isHidden = true
        addSubview(quitButton)
    }

    private func bindViewModel() {
        viewModel.$configuration
            .sink { [weak self] _ in
                self?.refreshLayout()
                self?.prewarmPrimaryAssets(includeInteractionAssets: true)
            }
            .store(in: &cancellables)

        viewModel.$visibleInteractionButtons
            .sink { [weak self] buttons in
                self?.rebuildInteractionButtons(with: buttons)
                self?.refreshLayout()
                self?.prewarmPrimaryAssets(includeInteractionAssets: true)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(viewModel.$activeAsset, viewModel.$activeAssetPlaybackID)
            .sink { [weak self] asset, playbackID in
                self?.refreshMedia(asset: asset, playbackID: playbackID)
            }
            .store(in: &cancellables)

        viewModel.$bubbleText
            .sink { [weak self] text in
                guard let self else { return }
                self.latestBubbleText = text
                self.updateTopMessagePresentation()
            }
            .store(in: &cancellables)

        viewModel.$guardianReminderText
            .sink { [weak self] text in
                self?.latestGuardianReminderText = text
                self?.updateTopMessagePresentation()
            }
            .store(in: &cancellables)

        viewModel.$guardianCountdownText
            .sink { [weak self] text in
                guard let self else { return }
                self.countdownLabel.stringValue = text ?? ""
                self.countdownContainer.isHidden = text == nil
                self.refreshLayout()
            }
            .store(in: &cancellables)

        viewModel.$isShowingInteractionButtons
            .sink { [weak self] isShowing in
                self?.buttonStack.isHidden = !isShowing
                self?.settingsButton.isHidden = !isShowing
                self?.quitButton.isHidden = !isShowing
                if isShowing {
                    self?.prewarmPrimaryAssets(includeInteractionAssets: true)
                }
            }
            .store(in: &cancellables)
    }

    func reloadLocalizedUI() {
        countdownIconView.image = NSImage(
            systemSymbolName: "timer",
            accessibilityDescription: L10n.tr("floating.countdown.icon")
        )

        settingsButton.title = L10n.tr("floating.settings")
        settingsButton.image = NSImage(
            systemSymbolName: "pawprint.circle",
            accessibilityDescription: L10n.tr("floating.settings")
        )
        applyFloatingButtonStyle(settingsButton)

        quitButton.title = L10n.tr("floating.quit")
        quitButton.image = NSImage(
            systemSymbolName: "xmark.circle",
            accessibilityDescription: L10n.tr("floating.quit")
        )
        applyFloatingButtonStyle(quitButton)

        rebuildInteractionButtons()
        updateTopMessagePresentation()
        refreshLayout()
    }

    private func rebuildInteractionButtons(with buttons: [InteractionButtonConfig]? = nil) {
        buttonStack.arrangedSubviews.forEach {
            buttonStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for item in buttons ?? visibleInteractionButtons() {
            let button = InteractionActionButton(interactionID: item.id, title: interactionTitle(for: item))
            button.target = self
            button.action = #selector(runInteraction(_:))
            applyFloatingButtonStyle(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: Self.floatingButtonWidth),
                button.heightAnchor.constraint(equalToConstant: Self.floatingButtonHeight)
            ])
            buttonStack.addArrangedSubview(button)
        }
    }

    private func interactionTitle(for item: InteractionButtonConfig) -> String {
        let emoji = item.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !emoji.isEmpty, name.hasPrefix(emoji) || name.hasPrefix(String(emoji.prefix(1))) {
            return name
        }
        return emoji.isEmpty ? name : "\(emoji) \(name)"
    }

    private func visibleInteractionButtons() -> [InteractionButtonConfig] {
        viewModel.visibleInteractionButtons
    }

    private func prewarmPrimaryAssets(includeInteractionAssets: Bool = false) {
        prewarmTask?.cancel()
        var assetsToPrewarm = [PetAsset]()
        if let activeAsset = viewModel.activeAsset {
            assetsToPrewarm.append(activeAsset)
        }
        if includeInteractionAssets {
            let actionAssets = visibleInteractionButtons().compactMap { interaction -> PetAsset? in
                guard let actionAssetID = interaction.actionAssetID else {
                    return nil
                }
                return viewModel.configuration.assets.first { $0.id == actionAssetID }
            }
            assetsToPrewarm.append(contentsOf: actionAssets)
        }

        var deduplicatedAssets = [PetAsset]()
        var seenAssetIDs = Set<String>()
        for asset in assetsToPrewarm where seenAssetIDs.insert(asset.id).inserted {
            deduplicatedAssets.append(asset)
        }

        prewarmTask = Task { [weak self] in
            guard let self else { return }
            for asset in deduplicatedAssets where !Task.isCancelled {
                guard let url = self.resolver.url(for: asset) else {
                    continue
                }
                PetMediaPlaybackView.prewarm(url: url, fileExtension: asset.fileExtension)
                await Task.yield()
            }
        }
    }

    private func applyFloatingButtonStyle(_ button: NSButton) {
        let title = button.title.trimmingCharacters(in: .whitespaces)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.alignment = .center
        button.controlSize = .regular
        button.imageHugsTitle = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.white.cgColor
        button.layer?.cornerRadius = Self.floatingButtonCornerRadius
        button.layer?.borderWidth = 0
        button.layer?.shadowColor = NSColor.black.cgColor
        button.layer?.shadowOpacity = 0.14
        button.layer?.shadowOffset = NSSize(width: 0, height: -1)
        button.layer?.shadowRadius = 5
        button.layer?.masksToBounds = false
        button.bezelColor = .clear
        button.contentTintColor = NSColor.black.withAlphaComponent(0.86)
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: NSColor.black.withAlphaComponent(0.86)
            ]
        )
    }

    private func refreshMedia(asset: PetAsset? = nil, playbackID: UUID? = nil) {
        let assetToLoad = asset ?? viewModel.activeAsset
        let nextPlaybackID = playbackID ?? viewModel.activeAssetPlaybackID

        guard let assetToLoad, let url = resolver.url(for: assetToLoad) else {
            loadedAssetID = nil
            loadedMediaURL = nil
            loadedPlaybackID = nextPlaybackID
            mediaView.showPlaceholder(label: "DeskPet")
            return
        }

        guard loadedMediaURL != url || loadedAssetID != assetToLoad.id || loadedPlaybackID != nextPlaybackID else {
            return
        }

        loadedAssetID = assetToLoad.id
        loadedMediaURL = url
        loadedPlaybackID = nextPlaybackID
        mediaView.load(url: url, fileExtension: assetToLoad.fileExtension)
    }

    private func refreshLayout() {
        let petSize = viewModel.petSize
        let hasBubble = !bubbleContainer.isHidden
        let hasCountdown = !countdownContainer.isHidden
        let baseTopPadding: CGFloat = 64
        let topPadding: CGFloat = hasBubble || hasCountdown ? 144 : baseTopPadding
        mediaView.frame = CGRect(x: 0, y: topPadding, width: petSize, height: petSize)
        buttonStack.frame = CGRect(
            x: petSize + 14,
            y: baseTopPadding + 24,
            width: Self.floatingButtonWidth,
            height: 180
        )

        let settingsX = buttonStack.frame.minX
        let settingsHeight = Self.floatingButtonHeight
        let settingsY = baseTopPadding + petSize - settingsHeight - 64
        settingsButton.frame = CGRect(x: settingsX, y: settingsY, width: Self.floatingButtonWidth, height: settingsHeight)

        quitButton.frame = CGRect(x: settingsX, y: settingsY + settingsHeight + 8, width: Self.floatingButtonWidth, height: settingsHeight)

        let bubbleMaxWidth: CGFloat
        let availableWidth = max(0, bounds.width - 32)
        let screenWidth = window?.screen?.visibleFrame.width ?? NSScreen.main?.visibleFrame.width ?? 1440
        if latestGuardianReminderText != nil {
            bubbleMaxWidth = min(560, max(260, min(availableWidth, screenWidth - 80)))
        } else {
            bubbleMaxWidth = min(420, max(220, min(availableWidth, screenWidth - 80)))
        }
        let countdownSize = measuredCountdownSize()
        var bubbleSize = measuredBubbleSize(maxWidth: bubbleMaxWidth)
        if latestGuardianReminderText != nil, !countdownContainer.isHidden {
            bubbleSize.width = min(bubbleMaxWidth, countdownSize.width)
            bubbleSize.height = max(50, bubbleSize.height)
        }
        let bubbleCenterX = latestGuardianReminderText == nil ? petSize / 2 : bounds.midX
        bubbleContainer.frame = CGRect(
            x: max(0, bubbleCenterX - bubbleSize.width / 2),
            y: 8,
            width: bubbleSize.width,
            height: bubbleSize.height
        )

        let countdownCenterX = latestGuardianReminderText == nil ? petSize / 2 : bounds.midX
        countdownContainer.frame = CGRect(
            x: max(0, countdownCenterX - countdownSize.width / 2),
            y: bubbleContainer.frame.maxY + (hasBubble ? 8 : 0),
            width: countdownSize.width,
            height: countdownSize.height
        )
    }

    @objc private func runInteraction(_ sender: InteractionActionButton) {
        viewModel.performInteraction(id: sender.interactionID)
    }

    @objc private func openSettings() {
        Task { @MainActor in
            controlPanelAction()
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    private func measuredBubbleSize(maxWidth: CGFloat) -> NSSize {
        guard !bubbleLabel.stringValue.isEmpty else {
            return NSSize(width: 96, height: 42)
        }

        let attributes: [NSAttributedString.Key: Any] = [.font: bubbleLabel.font as Any]
        let singleLineWidth = ceil((bubbleLabel.stringValue as NSString).size(withAttributes: attributes).width)
        let horizontalPadding: CGFloat = 44
        let measurementSlack: CGFloat = 18
        let constrainedTextWidth = min(maxWidth - horizontalPadding, max(100, singleLineWidth + measurementSlack))
        let rect = (bubbleLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: constrainedTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let textWidth = ceil(rect.width)
        let textHeight = ceil(rect.height)
        return NSSize(
            width: min(maxWidth, max(120, textWidth + horizontalPadding + measurementSlack)),
            height: min(110, max(42, textHeight + 16))
        )
    }

    private func measuredCountdownSize() -> NSSize {
        guard !countdownLabel.stringValue.isEmpty else {
            return NSSize(width: 0, height: 0)
        }

        let attributes: [NSAttributedString.Key: Any] = [.font: countdownLabel.font as Any]
        let textSize = ceil((countdownLabel.stringValue as NSString).size(withAttributes: attributes).width)
        return NSSize(width: max(158, textSize + 66) * 1.2, height: 50)
    }

    private func updateTopMessagePresentation() {
        let displayText = latestGuardianReminderText ?? latestBubbleText
        bubbleLabel.stringValue = displayText ?? ""
        if latestGuardianReminderText != nil {
            bubbleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
            bubbleLabel.alignment = .center
        } else {
            bubbleLabel.font = bubbleLabelBaseFont
        }
        bubbleContainer.isHidden = displayText == nil
        refreshLayout()
    }

    fileprivate static func videoPlaceholderImage(label: String) -> NSImage {
        let size = NSSize(width: 320, height: 320)
        let image = NSImage(size: size)
        image.lockFocus()

        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.controlBackgroundColor.setFill()
        let squareLength: CGFloat = 216
        let squareRect = NSRect(
            x: (size.width - squareLength) / 2,
            y: (size.height - squareLength) / 2,
            width: squareLength,
            height: squareLength
        )
        NSBezierPath(rect: squareRect).fill()

        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let text = NSString(string: label)
        let textSize = text.size(withAttributes: textAttributes)
        if label == L10n.tr("asset.preview.label") {
            let emoji = NSString(string: ["🐱", "🐶", "🧸"].randomElement() ?? "🐱")
            let emojiAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 56, weight: .regular)
            ]
            let emojiSize = emoji.size(withAttributes: emojiAttributes)
            let spacing: CGFloat = 12
            let totalHeight = emojiSize.height + spacing + textSize.height
            let topY = squareRect.midY + totalHeight / 2 - emojiSize.height
            emoji.draw(
                at: NSPoint(x: squareRect.midX - emojiSize.width / 2, y: topY),
                withAttributes: emojiAttributes
            )
            text.draw(
                at: NSPoint(x: squareRect.midX - textSize.width / 2, y: topY - spacing - textSize.height),
                withAttributes: textAttributes
            )
        } else {
            text.draw(
                at: NSPoint(x: squareRect.midX - textSize.width / 2, y: squareRect.midY - textSize.height / 2),
                withAttributes: textAttributes
            )
        }

        image.unlockFocus()
        return image
    }
}

class FloatingActionButton: NSButton {
    private enum VisualState {
        case normal
        case hover
        case selected
    }

    private var selectedResetTask: Task<Void, Never>?
    private var isPointerInside = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        updateAppearance(for: .normal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                owner: self,
                userInfo: nil
            )
        )
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        guard selectedResetTask == nil else { return }
        updateAppearance(for: .hover)
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        guard selectedResetTask == nil else { return }
        updateAppearance(for: .normal)
    }

    override func mouseDown(with event: NSEvent) {
        isHighlighted = true
        activateSelectedState()
        sendAction(action, to: target)
        isHighlighted = false
    }

    private func activateSelectedState() {
        selectedResetTask?.cancel()
        updateAppearance(for: .selected)
        selectedResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self else { return }
            self.selectedResetTask = nil
            self.updateAppearance(for: self.isPointerInside ? .hover : .normal)
        }
    }

    private func updateAppearance(for state: VisualState) {
        wantsLayer = true
        let titleColor: NSColor
        switch state {
        case .normal:
            layer?.backgroundColor = NSColor.white.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            layer?.shadowOpacity = 0.14
            titleColor = NSColor.black.withAlphaComponent(0.86)
        case .hover:
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
            layer?.borderColor = NSColor.systemBlue.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = 1
            layer?.shadowOpacity = 0.18
            titleColor = NSColor.black.withAlphaComponent(0.9)
        case .selected:
            layer?.backgroundColor = NSColor.selectedControlColor.withAlphaComponent(0.5).cgColor
            layer?.borderColor = NSColor.selectedControlColor.withAlphaComponent(0.72).cgColor
            layer?.borderWidth = 1.5
            layer?.shadowOpacity = 0.22
            titleColor = NSColor.labelColor
        }
        contentTintColor = titleColor
        attributedTitle = NSAttributedString(
            string: title.trimmingCharacters(in: .whitespaces),
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: titleColor
            ]
        )
    }
}

final class InteractionActionButton: FloatingActionButton {
    let interactionID: String

    override var intrinsicContentSize: NSSize {
        NSSize(width: 108, height: 32)
    }

    init(interactionID: String, title: String) {
        self.interactionID = interactionID
        super.init(frame: .zero)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class PetMediaPlaybackView: NSView {
    private struct FrameCacheKey: Hashable {
        let url: URL
        let maxPixelSize: Int
    }

    struct Frame {
        let image: CGImage
        let duration: TimeInterval
    }

    private let imageLayer = CALayer()
    private var playerLayer: AVPlayerLayer?
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var imageLoadTask: Task<Void, Never>?
    private var activeLoadToken = UUID()
    private var hasRenderedMedia = false
    private var currentMediaSize: CGSize?
    private let transitionDuration: CFTimeInterval = 0.5

    private static var frameCache: [FrameCacheKey: [Frame]] = [:]
    private static var frameCacheOrder: [FrameCacheKey] = []
    private static var pendingPrewarms = Set<FrameCacheKey>()
    private static let maxCachedAssets = 10
    private static let maxAnimatedImagePixelSize = 512

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(imageLayer)
    }

    deinit {
        imageLoadTask?.cancel()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        statusObserver?.invalidate()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateMediaLayerFrames()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func load(url: URL, fileExtension: String) {
        imageLoadTask?.cancel()
        let loadToken = UUID()
        activeLoadToken = loadToken
        prepareSwitchTransition()
        stopPlayback(clearImage: false)

        switch fileExtension {
        case "webp":
            loadAnimatedImage(url: url, label: "WEBP", loadToken: loadToken)
        case "gif":
            loadAnimatedImage(url: url, label: "GIF", loadToken: loadToken)
        case "webm", "mp4", "mov":
            loadVideo(url: url)
        default:
            showPlaceholder(label: fileExtension.uppercased())
        }
    }

    static func prewarm(url: URL, fileExtension: String) {
        let ext = fileExtension.lowercased()
        guard ext == "webp" || ext == "gif" else { return }
        let key = FrameCacheKey(url: url, maxPixelSize: maxAnimatedImagePixelSize)
        guard frameCache[key] == nil, !pendingPrewarms.contains(key) else {
            return
        }
        pendingPrewarms.insert(key)
        let maxPixelSize = maxAnimatedImagePixelSize

        Task.detached(priority: .utility) {
            let frames = decodeFrames(from: url, maxPixelSize: maxPixelSize)
            await MainActor.run {
                pendingPrewarms.remove(key)
                guard !frames.isEmpty else { return }
                frameCache[key] = frames
                touchCache(key)
                trimCacheIfNeeded()
            }
        }
    }

    func showPlaceholder(label: String) {
        imageLoadTask?.cancel()
        stopPlayback()
        let image = Self.placeholderImage(label: label)
        imageLayer.contents = image
        currentMediaSize = image.map(Self.cgImageSize(from:))
        updateMediaLayerFrames()
        fadeInImageLayer()
        hasRenderedMedia = true
    }

    func loadThumbnail(url: URL, fileExtension: String) {
        stopPlayback()

        switch fileExtension {
        case "webp":
            let image = Self.firstImage(from: url, maxPixelSize: animationMaxPixelSize()) ?? Self.placeholderImage(label: "WEBP")
            imageLayer.contents = image
            currentMediaSize = image.map(Self.cgImageSize(from:))
            updateMediaLayerFrames()
        case "gif":
            let image = Self.firstImage(from: url, maxPixelSize: animationMaxPixelSize()) ?? Self.placeholderImage(label: "GIF")
            imageLayer.contents = image
            currentMediaSize = image.map(Self.cgImageSize(from:))
            updateMediaLayerFrames()
        case "webm", "mp4", "mov":
            loadVideoThumbnail(url: url, label: fileExtension.uppercased())
        default:
            let image = Self.placeholderImage(label: fileExtension.uppercased())
            imageLayer.contents = image
            currentMediaSize = image.map(Self.cgImageSize(from:))
            updateMediaLayerFrames()
        }
    }

    private func loadAnimatedImage(url: URL, label: String, loadToken: UUID) {
        let maxPixelSize = Self.maxAnimatedImagePixelSize
        if let cachedFrames = Self.cachedFrames(from: url, maxPixelSize: maxPixelSize) {
            applyAnimatedFrames(cachedFrames, label: label, loadToken: loadToken)
            return
        }

        let decodeTask = Task.detached(priority: .userInitiated) {
            Self.decodeFrames(from: url, maxPixelSize: maxPixelSize)
        }
        imageLoadTask = Task { [weak self] in
            let loadedFrames = await decodeTask.value
            guard let self else { return }
            Self.storeFrames(loadedFrames, for: url, maxPixelSize: maxPixelSize)
            self.applyAnimatedFrames(loadedFrames, label: label, loadToken: loadToken)
        }
    }

    private func applyAnimatedFrames(_ loadedFrames: [Frame], label: String, loadToken: UUID) {
        guard activeLoadToken == loadToken else { return }
        guard !loadedFrames.isEmpty else {
            showPlaceholder(label: label)
            return
        }

        imageLayer.opacity = 0
        imageLayer.contents = loadedFrames[0].image
        currentMediaSize = Self.cgImageSize(from: loadedFrames[0].image)
        updateMediaLayerFrames()
        fadeInImageLayer()
        hasRenderedMedia = true

        guard loadedFrames.count > 1 else {
            return
        }

        animate(frames: loadedFrames)
    }

    private func loadVideo(url: URL) {
        imageLayer.contents = nil

        let asset = AVURLAsset(url: url)
        currentMediaSize = Self.videoPresentationSize(for: asset)
        updateMediaLayerFrames()

        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        player.actionAtItemEnd = .none
        imageLayer.contents = nil

        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.clear.cgColor
        layer.opacity = 0

        self.player = player
        self.playerLayer = layer
        self.layer?.addSublayer(layer)
        updateMediaLayerFrames()

        statusObserver = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.currentMediaSize = Self.videoPresentationSize(for: asset)
                    self.updateMediaLayerFrames()
                    self.imageLayer.contents = nil
                    self.fadeInPlayerLayer()
                    self.hasRenderedMedia = true
                    player.play()
                case .failed:
                    self.playerLayer?.removeFromSuperlayer()
                    self.playerLayer = nil
                    self.imageLayer.contents = nil
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: nil
        ) { [weak player] _ in
            Task { @MainActor in
                player?.seek(to: .zero)
                player?.play()
            }
        }
        player.play()
    }

    private func loadVideoThumbnail(url: URL, label: String) {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        imageLayer.contents = nil

        if #available(macOS 13.0, *) {
            generator.generateCGImageAsynchronously(for: .zero) { [weak self] image, _, _ in
                Task { @MainActor in
                    self?.currentMediaSize = image.map(Self.cgImageSize(from:))
                    self?.imageLayer.contents = image
                    self?.updateMediaLayerFrames()
                }
            }
        } else {
            let image = Self.copyVideoThumbnail(generator: generator)
            imageLayer.contents = image
            currentMediaSize = image.map(Self.cgImageSize(from:))
            updateMediaLayerFrames()
        }
    }

    private func updateMediaLayerFrames() {
        let frame = bottomAlignedAspectFrame(for: currentMediaSize, in: bounds)
        imageLayer.frame = frame
        playerLayer?.frame = frame
    }

    private func bottomAlignedAspectFrame(for mediaSize: CGSize?, in bounds: CGRect) -> CGRect {
        guard let mediaSize,
              mediaSize.width > 0,
              mediaSize.height > 0,
              bounds.width > 0,
              bounds.height > 0 else {
            return bounds
        }

        let scale = min(bounds.width / mediaSize.width, bounds.height / mediaSize.height)
        let width = mediaSize.width * scale
        let height = mediaSize.height * scale
        return CGRect(
            x: bounds.midX - width / 2,
            y: bounds.maxY - height,
            width: width,
            height: height
        )
    }

    private func animate(frames: [Frame]) {
        let totalDuration = frames.reduce(0) { $0 + max($1.duration, 0.03) }
        guard totalDuration > 0 else { return }

        var elapsed: TimeInterval = 0
        let keyTimes = frames.map { frame -> NSNumber in
            let keyTime = elapsed / totalDuration
            elapsed += max(frame.duration, 0.03)
            return NSNumber(value: keyTime)
        }

        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames.map(\.image)
        animation.keyTimes = keyTimes
        animation.duration = totalDuration
        animation.repeatCount = .infinity
        animation.calculationMode = .discrete
        animation.isRemovedOnCompletion = false
        imageLayer.add(animation, forKey: "webp.contents")
    }

    private func prepareSwitchTransition() {
        guard hasRenderedMedia else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = transitionDuration
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(transition, forKey: "deskpet.media.transition")
    }

    private func fadeInImageLayer() {
        addOpacityAnimation(to: imageLayer, from: 0, to: 1)
    }

    private func fadeInPlayerLayer() {
        guard let playerLayer else { return }
        addOpacityAnimation(to: playerLayer, from: 0, to: 1)
    }

    private func addOpacityAnimation(to layer: CALayer?, from: Float, to: Float) {
        guard let layer else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = transitionDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.opacity = to
        layer.add(animation, forKey: "deskpet.media.opacity")
    }

    private func stopPlayback(clearImage: Bool = true) {
        imageLayer.removeAllAnimations()

        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }

        statusObserver?.invalidate()
        statusObserver = nil

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        if clearImage {
            imageLayer.contents = nil
        }
    }

    private func animationMaxPixelSize() -> Int {
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let visiblePixelSize = Int(ceil(max(bounds.width, bounds.height) * backingScale))
        return min(max(visiblePixelSize, 160), Self.maxAnimatedImagePixelSize)
    }

    private static func loadFrames(from url: URL, maxPixelSize: Int) -> [Frame] {
        let key = FrameCacheKey(url: url, maxPixelSize: maxPixelSize)
        if let cached = frameCache[key] {
            touchCache(key)
            return cached
        }

        let frames = decodeFrames(from: url, maxPixelSize: maxPixelSize)

        frameCache[key] = frames
        touchCache(key)
        trimCacheIfNeeded()
        return frames
    }

    private static func cachedFrames(from url: URL, maxPixelSize: Int) -> [Frame]? {
        let key = FrameCacheKey(url: url, maxPixelSize: maxPixelSize)
        guard let cached = frameCache[key] else {
            return nil
        }
        touchCache(key)
        return cached
    }

    private static func storeFrames(_ frames: [Frame], for url: URL, maxPixelSize: Int) {
        let key = FrameCacheKey(url: url, maxPixelSize: maxPixelSize)
        frameCache[key] = frames
        touchCache(key)
        trimCacheIfNeeded()
    }

    nonisolated private static func decodeFrames(from url: URL, maxPixelSize: Int) -> [Frame] {
        let sourceOptions = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return []
        }

        let imageOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ] as CFDictionary
        let count = CGImageSourceGetCount(source)
        return (0..<count).compactMap { index in
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, imageOptions) else {
                return nil
            }

            return Frame(image: image, duration: frameDuration(source: source, index: index))
        }
    }

    private static func touchCache(_ key: FrameCacheKey) {
        frameCacheOrder.removeAll { $0 == key }
        frameCacheOrder.append(key)
    }

    private static func trimCacheIfNeeded() {
        while frameCacheOrder.count > maxCachedAssets {
            let victim = frameCacheOrder.removeFirst()
            frameCache.removeValue(forKey: victim)
        }
    }

    private static func firstImage(from url: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }

        let imageOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, imageOptions)
    }

    @available(macOS, introduced: 10.7, deprecated: 15.0)
    private static func copyVideoThumbnail(generator: AVAssetImageGenerator) -> CGImage? {
        try? generator.copyCGImage(at: .zero, actualTime: nil)
    }

    nonisolated private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }

        if let webP = properties[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let unclamped = webP[kCGImagePropertyWebPUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }

            if let delay = webP[kCGImagePropertyWebPDelayTime] as? Double, delay > 0 {
                return delay
            }
        }

        if let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
                return unclamped
            }

            if let delay = gif[kCGImagePropertyGIFDelayTime] as? Double, delay > 0 {
                return delay
            }
        }

        return 0.1
    }

    private static func placeholderImage(label: String) -> CGImage? {
        let image = AppKitFloatingPetView.videoPlaceholderImage(label: label)
        var proposedRect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposedRect, context: nil as NSGraphicsContext?, hints: nil)
    }

    private static func cgImageSize(from image: CGImage) -> CGSize {
        return CGSize(width: image.width, height: image.height)
    }

    private static func videoPresentationSize(for asset: AVAsset) -> CGSize? {
        guard let track = asset.tracks(withMediaType: .video).first else {
            return nil
        }
        let transformedSize = track.naturalSize.applying(track.preferredTransform)
        return CGSize(width: abs(transformedSize.width), height: abs(transformedSize.height))
    }
}

final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
