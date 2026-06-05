//
//  AppKitFloatingPetView.swift
//  DeskPet
//

import AppKit
import AVFoundation
import Combine
import ImageIO

@MainActor
final class AppKitFloatingPetView: NSView {
    private let viewModel: FloatingPetViewModel
    private let controlPanelAction: () -> Void
    private let mediaView = PetMediaPlaybackView()
    private let bubbleContainer = NSView()
    private let bubbleLabel = NSTextField(labelWithString: "")
    private let buttonStack = NSStackView()
    private let settingsButton = FloatingActionButton(title: "设置", target: nil, action: nil)
    private let quitButton = FloatingActionButton(title: "退出", target: nil, action: nil)
    private var cancellables = Set<AnyCancellable>()
    private let resolver = PetAssetResolver()
    private var loadedMediaURL: URL?
    private var prewarmTask: Task<Void, Never>?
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
        viewModel.setHovering(true)
    }

    override func mouseExited(with event: NSEvent) {
        viewModel.setHovering(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        controlPanelAction()
    }

    override func mouseDown(with event: NSEvent) {
        let clickPoint = convert(event.locationInWindow, from: nil)
        if !settingsButton.isHidden, settingsButton.frame.contains(clickPoint) {
            openSettings()
            return
        }
        if !quitButton.isHidden, quitButton.frame.contains(clickPoint) {
            quitApp()
            return
        }

        let initialOrigin = window?.frame.origin
        viewModel.setDragging(true)
        window?.performDrag(with: event)
        viewModel.setDragging(false)

        if initialOrigin == window?.frame.origin {
            viewModel.triggerPrimaryTap()
        }
    }

    private func setupSubviews() {
        mediaView.wantsLayer = true
        mediaView.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(mediaView)

        bubbleLabel.isEditable = false
        bubbleLabel.isSelectable = false
        bubbleLabel.isBezeled = false
        bubbleLabel.drawsBackground = false
        bubbleLabel.textColor = .labelColor
        bubbleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        bubbleLabel.alignment = .left
        bubbleLabel.lineBreakMode = .byWordWrapping
        bubbleLabel.maximumNumberOfLines = 3
        bubbleLabel.translatesAutoresizingMaskIntoConstraints = false

        bubbleContainer.wantsLayer = true
        bubbleContainer.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.94).cgColor
        bubbleContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        bubbleContainer.layer?.borderWidth = 1
        bubbleContainer.layer?.cornerRadius = 14
        bubbleContainer.layer?.masksToBounds = true
        bubbleContainer.isHidden = true
        bubbleContainer.addSubview(bubbleLabel)
        addSubview(bubbleContainer)

        NSLayoutConstraint.activate([
            bubbleLabel.leadingAnchor.constraint(equalTo: bubbleContainer.leadingAnchor, constant: 12),
            bubbleLabel.trailingAnchor.constraint(equalTo: bubbleContainer.trailingAnchor, constant: -12),
            bubbleLabel.topAnchor.constraint(equalTo: bubbleContainer.topAnchor, constant: 8),
            bubbleLabel.bottomAnchor.constraint(equalTo: bubbleContainer.bottomAnchor, constant: -8)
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
        settingsButton.title = "设置"
        settingsButton.image = NSImage(systemSymbolName: "pawprint.circle", accessibilityDescription: "设置")
        applyFloatingButtonStyle(settingsButton)
        settingsButton.isHidden = true
        addSubview(settingsButton)

        quitButton.target = self
        quitButton.action = #selector(quitApp)
        quitButton.imagePosition = .imageLeading
        quitButton.imageHugsTitle = true
        quitButton.alignment = .center
        quitButton.contentTintColor = .labelColor
        quitButton.title = "退出"
        quitButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "退出")
        applyFloatingButtonStyle(quitButton)
        quitButton.isHidden = true
        addSubview(quitButton)
    }

    private func bindViewModel() {
        viewModel.$configuration
            .sink { [weak self] _ in
                self?.rebuildInteractionButtons()
                self?.refreshLayout()
            }
            .store(in: &cancellables)

        viewModel.$activeAsset
            .sink { [weak self] asset in
                self?.refreshMedia(asset: asset)
            }
            .store(in: &cancellables)

        viewModel.$bubbleText
            .sink { [weak self] text in
                guard let self else { return }
                self.bubbleLabel.stringValue = text ?? ""
                self.bubbleContainer.isHidden = text == nil
                self.refreshLayout()
            }
            .store(in: &cancellables)

        viewModel.$isShowingInteractionButtons
            .sink { [weak self] isShowing in
                self?.buttonStack.isHidden = !isShowing
                self?.settingsButton.isHidden = !isShowing
                self?.quitButton.isHidden = !isShowing
                if isShowing {
                    self?.prewarmInteractionAssets()
                } else {
                    self?.prewarmTask?.cancel()
                    self?.prewarmTask = nil
                }
            }
            .store(in: &cancellables)
    }

    private func rebuildInteractionButtons() {
        buttonStack.arrangedSubviews.forEach {
            buttonStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for item in viewModel.configuration.interactionButtons {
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

    private func prewarmInteractionAssets() {
        prewarmTask?.cancel()
        let actionAssets = viewModel.configuration.interactionButtons.compactMap { interaction -> PetAsset? in
            guard let actionAssetID = interaction.actionAssetID else {
                return nil
            }
            return viewModel.configuration.assets.first { $0.id == actionAssetID }
        }

        prewarmTask = Task { [weak self] in
            guard let self else { return }
            for asset in actionAssets where !Task.isCancelled {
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

    private func refreshMedia(asset: PetAsset? = nil) {
        let assetToLoad = asset ?? viewModel.activeAsset

        guard let assetToLoad, let url = resolver.url(for: assetToLoad) else {
            loadedMediaURL = nil
            mediaView.showPlaceholder(label: "DeskPet")
            return
        }

        guard loadedMediaURL != url else {
            return
        }

        loadedMediaURL = url
        mediaView.load(url: url, fileExtension: assetToLoad.fileExtension)
    }

    private func refreshLayout() {
        let petSize = viewModel.petSize
        let topPadding: CGFloat = 64
        mediaView.frame = CGRect(x: 0, y: topPadding, width: petSize, height: petSize)
        buttonStack.frame = CGRect(
            x: petSize + 14,
            y: topPadding + 24,
            width: Self.floatingButtonWidth,
            height: 180
        )

        let settingsX = buttonStack.frame.minX
        let settingsHeight = Self.floatingButtonHeight
        let settingsY = mediaView.frame.maxY - settingsHeight - 64
        settingsButton.frame = CGRect(x: settingsX, y: settingsY, width: Self.floatingButtonWidth, height: settingsHeight)

        quitButton.frame = CGRect(x: settingsX, y: settingsY + settingsHeight + 8, width: Self.floatingButtonWidth, height: settingsHeight)

        let bubbleWidth: CGFloat = min(260, max(150, petSize))
        let bubbleHeight = measuredBubbleHeight(width: bubbleWidth - 24)
        bubbleContainer.frame = CGRect(
            x: max(0, (petSize - bubbleWidth) / 2),
            y: 8,
            width: bubbleWidth,
            height: bubbleHeight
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

    private func measuredBubbleHeight(width: CGFloat) -> CGFloat {
        guard !bubbleLabel.stringValue.isEmpty else {
            return 42
        }

        let attributes: [NSAttributedString.Key: Any] = [.font: bubbleLabel.font as Any]
        let rect = (bubbleLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let textHeight = ceil(rect.height)
        return min(110, max(42, textHeight + 16))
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
        if label == "预览" {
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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        isHighlighted = true
        sendAction(action, to: target)
        isHighlighted = false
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

    private static var frameCache: [FrameCacheKey: [Frame]] = [:]
    private static var frameCacheOrder: [FrameCacheKey] = []
    private static var pendingPrewarms = Set<FrameCacheKey>()
    private static let maxCachedAssets = 3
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
        imageLayer.frame = bounds
        playerLayer?.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func load(url: URL, fileExtension: String) {
        stopPlayback()

        switch fileExtension {
        case "webp":
            loadAnimatedImage(url: url, label: "WEBP")
        case "gif":
            loadAnimatedImage(url: url, label: "GIF")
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
        stopPlayback()
        imageLayer.contents = Self.placeholderImage(label: label)
    }

    func loadThumbnail(url: URL, fileExtension: String) {
        stopPlayback()

        switch fileExtension {
        case "webp":
            imageLayer.contents = Self.firstImage(from: url, maxPixelSize: animationMaxPixelSize()) ?? Self.placeholderImage(label: "WEBP")
        case "gif":
            imageLayer.contents = Self.firstImage(from: url, maxPixelSize: animationMaxPixelSize()) ?? Self.placeholderImage(label: "GIF")
        case "webm", "mp4", "mov":
            loadVideoThumbnail(url: url, label: fileExtension.uppercased())
        default:
            imageLayer.contents = Self.placeholderImage(label: fileExtension.uppercased())
        }
    }

    private func loadAnimatedImage(url: URL, label: String) {
        let loadedFrames = Self.loadFrames(from: url, maxPixelSize: animationMaxPixelSize())

        guard !loadedFrames.isEmpty else {
            showPlaceholder(label: label)
            return
        }

        imageLayer.contents = loadedFrames[0].image

        guard loadedFrames.count > 1 else {
            return
        }

        animate(frames: loadedFrames)
    }

    private func loadVideo(url: URL) {
        imageLayer.contents = nil

        let playerItem = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: playerItem)
        player.actionAtItemEnd = .none
        imageLayer.contents = nil

        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.clear.cgColor
        layer.frame = bounds

        self.player = player
        self.playerLayer = layer
        self.layer?.addSublayer(layer)

        statusObserver = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.imageLayer.contents = nil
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
                    self?.imageLayer.contents = image
                }
            }
        } else {
            imageLayer.contents = Self.copyVideoThumbnail(generator: generator)
        }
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

    private func stopPlayback() {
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
        imageLayer.contents = nil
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
}

final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
