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
    private let settingsButton = NSButton(title: "设置", target: nil, action: nil)
    private var cancellables = Set<AnyCancellable>()
    private let resolver = PetAssetResolver()
    private var loadedMediaURL: URL?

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
        buttonStack.alignment = .leading
        buttonStack.spacing = 10
        buttonStack.isHidden = true
        addSubview(buttonStack)

        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.bezelStyle = .rounded
        settingsButton.isBordered = true
        settingsButton.imagePosition = .imageLeading
        settingsButton.alignment = .left
        settingsButton.contentTintColor = .labelColor
        settingsButton.title = " 设置"
        settingsButton.image = NSImage(systemSymbolName: "pawprint.circle", accessibilityDescription: "设置")
        applyFloatingButtonStyle(settingsButton)
        settingsButton.isHidden = true
        addSubview(settingsButton)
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
            }
            .store(in: &cancellables)
    }

    private func rebuildInteractionButtons() {
        buttonStack.arrangedSubviews.forEach {
            buttonStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for item in viewModel.configuration.interactionButtons {
            let button = InteractionActionButton(interactionID: item.id, title: "\(item.emoji) \(item.name)")
            button.target = self
            button.action = #selector(runInteraction(_:))
            button.bezelStyle = .rounded
            applyFloatingButtonStyle(button)
            buttonStack.addArrangedSubview(button)
        }
    }

    private func applyFloatingButtonStyle(_ button: NSButton) {
        button.isBordered = true
        button.bezelStyle = .rounded
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.white.cgColor
        button.layer?.cornerRadius = 7
        button.layer?.borderWidth = 0
        button.bezelColor = .white
        button.contentTintColor = NSColor.black.withAlphaComponent(0.86)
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

        // Sprite化第一版：预热同分组下一素材，减少切换时首帧等待
        prewarmNextAsset(after: assetToLoad)
    }

    private func prewarmNextAsset(after current: PetAsset) {
        let candidates = viewModel.configuration.assets.filter { $0.petID == current.petID }
        guard !candidates.isEmpty,
              let idx = candidates.firstIndex(where: { $0.id == current.id }) else { return }
        let next = candidates[(idx + 1) % candidates.count]
        guard let nextURL = resolver.url(for: next) else { return }
        PetMediaPlaybackView.prewarm(url: nextURL, fileExtension: next.fileExtension)
    }

    private func refreshLayout() {
        let petSize = viewModel.petSize
        let topPadding: CGFloat = 64
        mediaView.frame = CGRect(x: 0, y: topPadding, width: petSize, height: petSize)
        buttonStack.frame = CGRect(x: petSize + 14, y: topPadding + 24, width: 132, height: 180)

        let settingsX = buttonStack.frame.minX
        let settingsHeight: CGFloat = 30
        let settingsY = mediaView.frame.maxY - settingsHeight
        settingsButton.sizeToFit()
        let settingsWidth = max(90, buttonStack.fittingSize.width)
        settingsButton.frame = CGRect(x: settingsX, y: settingsY, width: settingsWidth, height: settingsHeight)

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
        controlPanelAction()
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

        NSColor(calibratedRed: 0.94, green: 0.62, blue: 0.22, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 36, y: 36, width: 248, height: 248)).fill()

        let text = NSString(string: label)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.23, green: 0.14, blue: 0.06, alpha: 1)
        ]
        let textSize = text.size(withAttributes: attributes)
        text.draw(
            at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
            withAttributes: attributes
        )

        image.unlockFocus()
        return image
    }
}

final class InteractionActionButton: NSButton {
    let interactionID: String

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
    struct Frame {
        let image: CGImage
        let duration: TimeInterval
    }

    private let imageLayer = CALayer()
    private var playerLayer: AVPlayerLayer?
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?

    private static var frameCache: [URL: [Frame]] = [:]
    private static var frameCacheOrder: [URL] = []
    private static let maxCachedAssets = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(imageLayer)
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
        _ = loadFrames(from: url)
    }

    func showPlaceholder(label: String) {
        stopPlayback()
        imageLayer.contents = Self.placeholderImage(label: label)
    }

    func loadThumbnail(url: URL, fileExtension: String) {
        stopPlayback()

        switch fileExtension {
        case "webp":
            imageLayer.contents = Self.firstImage(from: url) ?? Self.placeholderImage(label: "WEBP")
        case "gif":
            imageLayer.contents = Self.firstImage(from: url) ?? Self.placeholderImage(label: "GIF")
        case "webm", "mp4", "mov":
            loadVideoThumbnail(url: url, label: fileExtension.uppercased())
        default:
            imageLayer.contents = Self.placeholderImage(label: fileExtension.uppercased())
        }
    }

    private func loadAnimatedImage(url: URL, label: String) {
        let loadedFrames = Self.loadFrames(from: url)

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
        player = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        imageLayer.contents = nil
    }

    private static func loadFrames(from url: URL) -> [Frame] {
        if let cached = frameCache[url] {
            touchCache(url)
            return cached
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return []
        }

        let count = CGImageSourceGetCount(source)
        let frames: [Frame] = (0..<count).compactMap { index in
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                return nil
            }

            return Frame(image: image, duration: frameDuration(source: source, index: index))
        }

        frameCache[url] = frames
        touchCache(url)
        trimCacheIfNeeded()
        return frames
    }

    private static func touchCache(_ url: URL) {
        frameCacheOrder.removeAll { $0 == url }
        frameCacheOrder.append(url)
    }

    private static func trimCacheIfNeeded() {
        while frameCacheOrder.count > maxCachedAssets {
            let victim = frameCacheOrder.removeFirst()
            frameCache.removeValue(forKey: victim)
        }
    }

    private static func firstImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }

        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    @available(macOS, introduced: 10.7, deprecated: 15.0)
    private static func copyVideoThumbnail(generator: AVAssetImageGenerator) -> CGImage? {
        try? generator.copyCGImage(at: .zero, actualTime: nil)
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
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
