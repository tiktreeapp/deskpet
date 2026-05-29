//
//  AppState.swift
//  DeskPet
//

import Combine
import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum AssetConversionError: LocalizedError {
    case unsupportedFormat
    case invalidDuration
    case tooLong
    case missingVideoTrack
    case webpEncoderUnavailable
    case ffmpegFailed(String)
    case webpToolUnavailable
    case frameExtractionFailed(String)
    case coreMLMattingFailed(String)
    case animatedOutputRequired
    case destinationCreateFailed
    case readerAddOutputFailed
    case readerStartFailed(String)
    case readerFailed(String)
    case finalizeFailed
    case ffmpegUnavailable

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return "仅支持 mov 格式"
        case .invalidDuration:
            return "视频时长无效"
        case .tooLong:
            return "视频超过3秒，请裁剪后重试"
        case .missingVideoTrack:
            return "未检测到视频轨道"
        case .webpEncoderUnavailable:
            return "当前系统不支持 WebP 编码，尝试 ffmpeg 回退"
        case .ffmpegFailed(let reason):
            return "ffmpeg 转换失败：\(reason)"
        case .webpToolUnavailable:
            return "系统未找到 img2webp/cwebp，请先安装 webp 工具链"
        case .frameExtractionFailed(let reason):
            return "抽帧失败：\(reason)"
        case .coreMLMattingFailed(let reason):
            return "CoreML抠图失败：\(reason)"
        case .animatedOutputRequired:
            return "转换结果只有单帧，请重试或检查输入视频"
        case .destinationCreateFailed:
            return "创建 WebP 输出失败"
        case .readerAddOutputFailed:
            return "视频读取器初始化失败"
        case .readerStartFailed(let reason):
            return "读取启动失败：\(reason)"
        case .readerFailed(let reason):
            return "读取失败：\(reason)"
        case .finalizeFailed:
            return "写入 WebP 失败"
        case .ffmpegUnavailable:
            return "系统未找到 ffmpeg"
        }
    }
}

struct VoiceOption: Equatable {
    let id: String
    let displayName: String
    let storedPath: String
}

struct AssetImportResult {
    let previewURL: URL
    let assetID: String
}

struct ConvertedWebPResult {
    let fileURL: URL
    let displayName: String
}

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var configuration: PetConfiguration

    let floatingPetViewModel: FloatingPetViewModel
    private let configStore = JSONConfigStore()

    init() {
        var initialConfiguration = configStore.load()
        if initialConfiguration.idleMessages.isEmpty {
            initialConfiguration.idleMessages = PetConfiguration.default.idleMessages
            try? configStore.save(initialConfiguration)
        }
        self.configuration = initialConfiguration
        self.floatingPetViewModel = FloatingPetViewModel(configuration: initialConfiguration)
    }

    func updateConfiguration(_ transform: (inout PetConfiguration) -> Void) {
        var nextConfiguration = configuration
        transform(&nextConfiguration)
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func selectAsset(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedAssetID = id

        if let asset = nextConfiguration.assets.first(where: { $0.id == id }) {
            floatingPetViewModel.selectAsset(asset, configuration: nextConfiguration)
        } else {
            floatingPetViewModel.apply(configuration: nextConfiguration)
        }
        configuration = nextConfiguration

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func selectPet(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedPetID = id
        if let firstAsset = nextConfiguration.assets.first(where: { $0.petID == id }) {
            nextConfiguration.selectedAssetID = firstAsset.id
        }
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)
        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble("配置保存失败")
        }
    }

    func addPet(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateConfiguration { config in
            let pet = PetProfile(id: UUID().uuidString, name: trimmed)
            config.pets.append(pet)
            config.selectedPetID = pet.id
        }
    }

    func presentControlPanel() {
        ControlPanelWindowController.shared.show(appState: self)
    }

    func importAssets(from urls: [URL], petID: String? = nil) {
        let allowedExtensions = Set(["webp", "mov"])
        let targetPetID = petID ?? configuration.selectedPetID

        updateConfiguration { config in
            for sourceURL in urls {
                let fileExtension = sourceURL.pathExtension.lowercased()
                guard allowedExtensions.contains(fileExtension) else {
                    continue
                }

                let id = UUID().uuidString
                let playable: (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?)
                do {
                    try DeskPetDirectories.ensureCreated()
                    if fileExtension == "mov" {
                        let destinationFileName = "\(id).webp"
                        let destinationURL = DeskPetDirectories.localPetAssets.appendingPathComponent(destinationFileName)
                        try Self.convertMOVToAnimatedWebP(sourceURL: sourceURL, destinationURL: destinationURL) { _ in }
                        playable = (destinationFileName, .image, nil, nil)
                    } else {
                        let sourceFileName = "\(id).\(fileExtension)"
                        let sourceURLInLibrary = DeskPetDirectories.localPetAssets.appendingPathComponent(sourceFileName)
                        if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                            try FileManager.default.removeItem(at: sourceURLInLibrary)
                        }
                        try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
                        playable = makePlayableAsset(
                            id: id,
                            sourceFileName: sourceFileName,
                            sourceExtension: fileExtension
                        )
                    }
                } catch {
                    floatingPetViewModel.showBubble("素材上传失败：\(sourceURL.lastPathComponent)")
                    continue
                }

                config.assets.append(
                    PetAsset(
                        id: id,
                        petID: targetPetID,
                        name: sourceURL.lastPathComponent,
                        fileName: playable.fileName,
                        relativePath: "Pets/Local/\(playable.fileName)",
                        kind: playable.kind,
                        isBundled: false,
                        sourceFileName: playable.sourceFileName,
                        sourceRelativePath: playable.sourceRelativePath
                    )
                )

                if config.selectedPetID == targetPetID {
                    config.selectedAssetID = id
                }
            }
        }
    }

    func importAsset(
        from sourceURL: URL,
        petID: String? = nil,
        progress: @escaping (_ message: String, _ value: Double) -> Void
    ) async -> AssetImportResult? {
        let fileExtension = sourceURL.pathExtension.lowercased()
        guard fileExtension == "webp" || fileExtension == "mov" || fileExtension == "gif" else {
            progress("不支持的格式", 0)
            return nil
        }

        let targetPetID = petID ?? configuration.selectedPetID
        let id = UUID().uuidString

        do {
            try DeskPetDirectories.ensureCreated()
            progress("上传中…", 0.15)

            let playable: (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?)
            let previewURL: URL
            if fileExtension == "mov" {
                let destinationFileName = "\(id).webp"
                let destinationURL = DeskPetDirectories.localPetAssets.appendingPathComponent(destinationFileName)

                progress("上传完成，开始CoreML抠图与转换…", 0.35)
                try await Task.detached(priority: .userInitiated) {
                    try Self.convertMOVToAnimatedWebP(sourceURL: sourceURL, destinationURL: destinationURL) { fraction in
                        Task { @MainActor in
                            let mapped = 0.35 + min(max(fraction, 0), 1) * 0.60
                            progress("CoreML抠图转换中… \(Int(mapped * 100))%", mapped)
                        }
                    }
                }.value
                playable = (destinationFileName, .image, nil, nil)
                previewURL = destinationURL
            } else {
                let sourceFileName = "\(id).\(fileExtension)"
                let sourceURLInLibrary = DeskPetDirectories.localPetAssets.appendingPathComponent(sourceFileName)
                if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                    try FileManager.default.removeItem(at: sourceURLInLibrary)
                }
                try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
                playable = makePlayableAsset(
                    id: id,
                    sourceFileName: sourceFileName,
                    sourceExtension: fileExtension
                )
                previewURL = sourceURLInLibrary
                progress("上传完成", 0.95)
            }

            updateConfiguration { config in
                config.assets.append(
                    PetAsset(
                        id: id,
                        petID: targetPetID,
                        name: sourceURL.deletingPathExtension().lastPathComponent,
                        fileName: playable.fileName,
                        relativePath: "Pets/Local/\(playable.fileName)",
                        kind: playable.kind,
                        isBundled: false,
                        sourceFileName: playable.sourceFileName,
                        sourceRelativePath: playable.sourceRelativePath
                    )
                )
                if config.selectedPetID == targetPetID {
                    config.selectedAssetID = id
                }
            }
            progress("已添加到素材列表", 1.0)
            return AssetImportResult(previewURL: previewURL, assetID: id)
        } catch {
            progress("处理失败：\(sourceURL.lastPathComponent)", 0)
            floatingPetViewModel.showBubble("素材上传失败：\(sourceURL.lastPathComponent)")
            return nil
        }
    }

    func convertMOVToWebMOnly(
        from sourceURL: URL,
        progress: @escaping (_ message: String, _ value: Double) -> Void
    ) async -> ConvertedWebPResult? {
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "mov" else {
            progress(AssetConversionError.unsupportedFormat.localizedDescription, 0)
            return nil
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let webpURL = uniqueURL(in: DeskPetDirectories.localPetAssets, preferredFilename: "\(baseName).webp")

        do {
            try DeskPetDirectories.ensureCreated()
            progress("上传完成，开始转换webp动画…", 0.2)

            try await Task.detached(priority: .userInitiated) {
                try Self.convertMOVToAnimatedWebPWithTools(sourceURL: sourceURL, destinationURL: webpURL) { fraction in
                    Task { @MainActor in
                        let mapped = 0.2 + min(max(fraction, 0), 1) * 0.75
                        progress("转换WebP中… \(Int(mapped * 100))%", mapped)
                    }
                }
            }.value
            progress("转换完成（WebP）", 1.0)
            return ConvertedWebPResult(
                fileURL: webpURL,
                displayName: webpURL.lastPathComponent
            )
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            progress("转换失败：\(message)", 0)
            floatingPetViewModel.showBubble("转换失败：\(message)")
            return nil
        }
    }

    nonisolated private static func convertMOVToWebMDirect(
        sourceURL: URL,
        destinationURL: URL,
        progress: @escaping (Double) -> Void
    ) throws {
        guard let ffmpegPath = resolveExecutable(["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]) else {
            throw AssetConversionError.ffmpegUnavailable
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }

        // WebM主链路也必须先做抠图，再编码；否则只是格式转换不会去背景。
        let asset = AVURLAsset(url: sourceURL)
        let sourceFPS = Double(asset.tracks(withMediaType: .video).first?.nominalFrameRate ?? 0)
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(max(sourceFPS, 24), 60) : 30.0

        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("deskpet_webm_frames_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        progress(0.2)
        // 通过“上传mov并抠除背景”入口时，必须强制执行抠图，避免自动判断误判导致未抠图。
        try extractFramesWithAVFoundation(sourceURL: sourceURL, outputDir: tempRoot, fps: targetFPS, forceMatting: true)
        progress(0.65)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-y",
            "-framerate", String(Int(round(targetFPS))),
            "-i", tempRoot.appendingPathComponent("frame_%04d.png").path,
            "-an",
            "-vf",
            "format=rgba,split=2[base][alphaSrc];[alphaSrc]alphaextract,tmix=frames=3:weights='1 2 1'[alphaSmooth];[base][alphaSmooth]alphamerge,format=yuva420p",
            "-c:v", "libvpx-vp9",
            "-pix_fmt", "yuva420p",
            "-lossless", "0",
            "-crf", "30",
            "-b:v", "0",
            "-row-mt", "1",
            "-deadline", "realtime",
            "-cpu-used", "4",
            "-auto-alt-ref", "0",
            destinationURL.path
        ]
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let data = err.fileHandleForReading.readDataToEndOfFile()
            let msg = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
            throw AssetConversionError.ffmpegFailed(msg)
        }

        progress(0.98)
    }

    nonisolated private static func isPlayableMedia(at url: URL) -> Bool {
        let asset = AVURLAsset(url: url)
        return asset.isPlayable
    }

    func addConvertedAssetToList(result: ConvertedWebPResult, petID: String?) -> String? {
        guard FileManager.default.fileExists(atPath: result.fileURL.path) else {
            return nil
        }

        let id = UUID().uuidString
        let targetPetID = petID ?? configuration.selectedPetID
        let fileName = result.fileURL.lastPathComponent
        let ext = result.fileURL.pathExtension.lowercased()
        let kind: PetAssetKind = ext == "webp" ? .animation : .video

        updateConfiguration { config in
            config.assets.append(
                PetAsset(
                    id: id,
                    petID: targetPetID,
                    name: result.displayName,
                    fileName: fileName,
                    relativePath: "Pets/Local/\(fileName)",
                    kind: kind,
                    isBundled: false,
                    sourceFileName: nil,
                    sourceRelativePath: nil
                )
            )
            if config.selectedPetID == targetPetID {
                config.selectedAssetID = id
            }
        }
        return id
    }

    nonisolated private static func convertMOVToAnimatedWebP(
        sourceURL: URL,
        destinationURL: URL,
        progress: @escaping (Double) -> Void
    ) throws {
        let writableTypes = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        guard writableTypes.contains(UTType.webP.identifier) else {
            try convertMOVToAnimatedWebPWithTools(sourceURL: sourceURL, destinationURL: destinationURL, progress: progress)
            progress(1.0)
            return
        }

        let asset = AVURLAsset(url: sourceURL)
        let durationSeconds = CMTimeGetSeconds(asset.duration)
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw AssetConversionError.invalidDuration
        }
        guard durationSeconds <= 3.0 else {
            throw AssetConversionError.tooLong
        }
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw AssetConversionError.missingVideoTrack
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.webP.identifier as CFString,
            Int(max(1, ceil(durationSeconds * 10))),
            nil
        ) else {
            throw AssetConversionError.destinationCreateFailed
        }

        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyWebPDictionary: [kCGImagePropertyWebPLoopCount: 0]
        ] as CFDictionary)

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AssetConversionError.readerAddOutputFailed
        }
        reader.add(output)

        guard reader.startReading() else {
            throw AssetConversionError.readerStartFailed(reader.error?.localizedDescription ?? "unknown")
        }

        // 不再强制锁死 30fps：优先跟随源视频帧率（上限 60）
        let sourceFPS = Double(track.nominalFrameRate)
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(max(sourceFPS, 24), 60) : 30.0
        let frameStep = 1.0 / targetFPS
        var nextFrameTime: Double = 0
        let ciContext = CIContext(options: nil)
        let expectedFrameCount = max(1, Int(ceil(durationSeconds / frameStep)))
        var writtenFrames = 0
        var shouldApplyMatting: Bool?
        var fixedBackgroundRGB: (Double, Double, Double)?
        var forceSolidColorKey = false

        var isFinished = false
        while reader.status == .reading && !isFinished {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer(),
                      let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    isFinished = true
                    return
                }

                let presentationTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                // 增加容差（如 0.015秒 即半帧的允许误差）避免因视频可变帧率(VFR)抖动导致的误丢帧
                if presentationTime + 0.015 < nextFrameTime {
                    return
                }
                // 基于当前帧时间向后推移，避免误差累积
                nextFrameTime = presentationTime + frameStep

                let ciImage = CIImage(cvImageBuffer: imageBuffer)
                let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
                guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
                    return
                }

                // 统一抠图：优先走人像分割；对宠物/绿幕素材回退到绿幕抠图。
                if shouldApplyMatting == nil {
                    shouldApplyMatting = !hasUsefulTransparency(in: cgImage)
                }
                if shouldApplyMatting == true && fixedBackgroundRGB == nil {
                    fixedBackgroundRGB = estimateBackgroundColor(from: cgImage)
                    if let bg = fixedBackgroundRGB {
                        forceSolidColorKey = isNearSolidBackground(bg)
                    }
                }
                let processedFrame = (shouldApplyMatting ?? true)
                    ? applyBestEffortMatting(
                        to: cgImage,
                        ciContext: ciContext,
                        fixedBackgroundRGB: fixedBackgroundRGB,
                        forceSolidColorKey: forceSolidColorKey
                    )
                    : cgImage

                let frameProps: [CFString: Any] = [
                    kCGImagePropertyWebPDictionary: [
                        kCGImagePropertyWebPDelayTime: frameStep
                    ]
                ]
                CGImageDestinationAddImage(destination, processedFrame, frameProps as CFDictionary)
                writtenFrames += 1
                if writtenFrames == 1 || writtenFrames % 3 == 0 || writtenFrames >= expectedFrameCount {
                    progress(min(1.0, Double(writtenFrames) / Double(expectedFrameCount)))
                }
            }
        }

        if reader.status == .failed {
            throw AssetConversionError.readerFailed(reader.error?.localizedDescription ?? "unknown")
        }

        guard CGImageDestinationFinalize(destination) else {
            throw AssetConversionError.finalizeFailed
        }
    }

    nonisolated private static func convertMOVToAnimatedWebPWithTools(
        sourceURL: URL,
        destinationURL: URL,
        progress: @escaping (Double) -> Void
    ) throws {
        guard let webpToolPath = resolveExecutable(["/opt/homebrew/bin/img2webp", "/usr/local/bin/img2webp"]) else {
            throw AssetConversionError.webpToolUnavailable
        }

        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("deskpet_webp_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceAsset = AVURLAsset(url: sourceURL)
        let sourceFPS = Double(sourceAsset.tracks(withMediaType: .video).first?.nominalFrameRate ?? 0)
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(max(sourceFPS, 24), 60) : 30.0
        let frameDelayMS = Int(round(1000.0 / targetFPS))
        try extractFramesWithAVFoundation(sourceURL: sourceURL, outputDir: tempRoot, fps: targetFPS, forceMatting: true)
        progress(0.55)

        let frames = (try? FileManager.default.contentsOfDirectory(at: tempRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) ?? []
        guard !frames.isEmpty else {
            throw AssetConversionError.frameExtractionFailed("未生成帧图")
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }

        let encode = Process()
        encode.executableURL = URL(fileURLWithPath: webpToolPath)
        var args = ["-loop", "0", "-o", destinationURL.path]
        for frame in frames {
            args.append("-d")
            args.append(String(frameDelayMS))
            args.append(frame.path)
        }
        encode.arguments = args
        let encodeErr = Pipe()
        encode.standardError = encodeErr
        encode.standardOutput = Pipe()
        try encode.run()
        encode.waitUntilExit()
        guard encode.terminationStatus == 0 else {
            let data = encodeErr.fileHandleForReading.readDataToEndOfFile()
            let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
            throw AssetConversionError.ffmpegFailed(msg)
        }

        // 硬校验：必须是动画webp，单帧结果直接判失败
        guard let source = CGImageSourceCreateWithURL(destinationURL as CFURL, nil) else {
            throw AssetConversionError.animatedOutputRequired
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 1 else {
            throw AssetConversionError.animatedOutputRequired
        }

        progress(0.95)
    }

    nonisolated private static func resolveExecutable(_ candidates: [String]) -> String? {
        candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    nonisolated private static func extractFramesWithAVFoundation(
        sourceURL: URL,
        outputDir: URL,
        fps: Double = 30.0,
        forceMatting: Bool = false
    ) throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw AssetConversionError.missingVideoTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AssetConversionError.readerAddOutputFailed
        }
        reader.add(output)

        guard reader.startReading() else {
            throw AssetConversionError.readerStartFailed(reader.error?.localizedDescription ?? "unknown")
        }

        let safeFPS = min(max(1.0, fps), 60.0)
        let step = 1.0 / safeFPS
        var nextFrameTime: Double = 0
        var index = 0

        let ciContext = CIContext(options: nil)
        var shouldApplyMatting: Bool?
        var fixedBackgroundRGB: (Double, Double, Double)?
        var forceSolidColorKey = false

        var isExtractFinished = false
        while reader.status == .reading && !isExtractFinished {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer(),
                      let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    isExtractFinished = true
                    return
                }

                let presentationTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                if presentationTime + 0.015 < nextFrameTime {
                    return
                }
                nextFrameTime = presentationTime + step

                let ciImage = CIImage(cvImageBuffer: imageBuffer)
                let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
                guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
                    return
                }

                if shouldApplyMatting == nil {
                    shouldApplyMatting = forceMatting ? true : !hasUsefulTransparency(in: cgImage)
                }
                if shouldApplyMatting == true && fixedBackgroundRGB == nil {
                    fixedBackgroundRGB = estimateBackgroundColor(from: cgImage)
                    if let bg = fixedBackgroundRGB {
                        forceSolidColorKey = isNearSolidBackground(bg)
                    }
                }
                let processed = (shouldApplyMatting ?? true)
                    ? applyBestEffortMatting(
                        to: cgImage,
                        ciContext: ciContext,
                        fixedBackgroundRGB: fixedBackgroundRGB,
                        forceSolidColorKey: forceSolidColorKey
                    )
                    : cgImage

                let frameURL = outputDir.appendingPathComponent(String(format: "frame_%04d.png", index + 1))
                guard let dest = CGImageDestinationCreateWithURL(frameURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    return // throw Error in autoreleasepool is tricky, let it skip frame
                }
                CGImageDestinationAddImage(dest, processed, nil)
                if CGImageDestinationFinalize(dest) {
                    index += 1
                }
            }
        }

        if index == 0 {
            throw AssetConversionError.frameExtractionFailed("未成功提取到任何帧")
        }
    }

    nonisolated private static func applyCoreMLMatting(to image: CGImage, ciContext: CIContext) throws -> CGImage {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        guard let maskBuffer = request.results?.first?.pixelBuffer else {
            throw AssetConversionError.coreMLMattingFailed("未生成前景mask")
        }

        let source = CIImage(cgImage: image)
        var mask = CIImage(cvPixelBuffer: maskBuffer)
        let sx = source.extent.width / mask.extent.width
        let sy = source.extent.height / mask.extent.height
        mask = mask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let clear = CIImage(color: .clear).cropped(to: source.extent)

        guard let output = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: source,
            kCIInputBackgroundImageKey: clear,
            kCIInputMaskImageKey: mask
        ])?.outputImage,
              let cg = ciContext.createCGImage(output, from: source.extent) else {
            throw AssetConversionError.coreMLMattingFailed("alpha合成失败")
        }
        return cg
    }

    nonisolated private static func applyBestEffortMatting(
        to image: CGImage,
        ciContext: CIContext,
        fixedBackgroundRGB: (Double, Double, Double)? = nil,
        forceSolidColorKey: Bool = false
    ) -> CGImage {
        // 纯黑/纯白背景视频优先走固定色键，避免 Vision 帧间抖动引起频闪
        if forceSolidColorKey,
           let solid = applyBackgroundColorMatting(to: image, fixedBackgroundRGB: fixedBackgroundRGB) {
            return solid
        }
        // 1) 先尝试 Vision 人像分割（对真人素材最好）
        if let human = try? applyCoreMLMatting(to: image, ciContext: ciContext) {
            return human
        }
        // 2) 白底兜底（对白背景拍摄的玩偶/宠物更稳）
        if let whiteBg = applyBackgroundColorMatting(to: image, fixedBackgroundRGB: fixedBackgroundRGB) {
            return whiteBg
        }
        // 3) 绿幕兜底
        return applyGreenScreenMatting(to: image, ciContext: ciContext)
    }

    nonisolated private static func applyBackgroundColorMatting(
        to image: CGImage,
        fixedBackgroundRGB: (Double, Double, Double)? = nil
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        let bitsPerComponent = 8

        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let context = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let bg: (Double, Double, Double)
        if let fixedBackgroundRGB {
            bg = fixedBackgroundRGB
        } else if let estimated = estimateBackgroundColor(from: image) {
            bg = estimated
        } else {
            return nil
        }
        let bgR = bg.0
        let bgG = bg.1
        let bgB = bg.2

        // 颜色距离阈值：太接近背景且低饱和度 => 透明
        let hardThreshold = 26.0
        let softThreshold = 54.0

        var alphaRaw = [UInt8](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * bytesPerPixel
                let r = Double(data[i])
                let g = Double(data[i + 1])
                let b = Double(data[i + 2])

                let dr = r - bgR
                let dg = g - bgG
                let db = b - bgB
                let distance = sqrt(dr * dr + dg * dg + db * db)

                let maxRGB = max(r, max(g, b))
                let minRGB = min(r, min(g, b))
                let saturation = maxRGB > 0 ? (maxRGB - minRGB) / maxRGB : 0

                let alpha: Double
                if distance <= hardThreshold && saturation < 0.30 {
                    alpha = 0
                } else if distance < softThreshold && saturation < 0.42 {
                    alpha = (distance - hardThreshold) / (softThreshold - hardThreshold)
                } else {
                    alpha = 1
                }

                let alphaByte = UInt8(max(0, min(255, Int(alpha * 255.0))))
                alphaRaw[y * width + x] = alphaByte
            }
        }

        // alpha 去噪：中值滤波 + 闭操作（先膨胀后腐蚀）+ 去孤立点
        let alphaMedian = alphaMedian3x3(alphaRaw, width: width, height: height)
        let alphaClosed = alphaErode3x3(alphaDilate3x3(alphaMedian, width: width, height: height), width: width, height: height)
        let alphaFinal = removeIsolatedAlpha(alphaClosed, width: width, height: height)

        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * bytesPerPixel
                let r = Double(data[i])
                let g = Double(data[i + 1])
                let b = Double(data[i + 2])

                let alphaByte = alphaFinal[y * width + x]
                data[i + 3] = alphaByte

                // 去黑边（decontaminate）：alpha 边缘区域做反预乘，减少黑色残留轮廓
                let a = Double(alphaByte) / 255.0
                if a > 0.02 && a < 0.98 {
                    // 边缘区增强去污，减少黑底残色挂边
                    let edgeBoost = a < 0.70 ? 1.12 : 1.0
                    let rr = min(255.0, (r / max(a, 0.001)) * edgeBoost)
                    let gg = min(255.0, (g / max(a, 0.001)) * edgeBoost)
                    let bb = min(255.0, (b / max(a, 0.001)) * edgeBoost)
                    data[i] = UInt8(rr.rounded())
                    data[i + 1] = UInt8(gg.rounded())
                    data[i + 2] = UInt8(bb.rounded())
                } else if a <= 0.02 {
                    data[i] = 0
                    data[i + 1] = 0
                    data[i + 2] = 0
                }
            }
        }

        return context.makeImage()
    }

    nonisolated private static func alphaMedian3x3(_ src: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = src
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var values = [UInt8]()
                values.reserveCapacity(9)
                for yy in (y - 1)...(y + 1) {
                    for xx in (x - 1)...(x + 1) {
                        values.append(src[yy * width + xx])
                    }
                }
                values.sort()
                out[y * width + x] = values[4]
            }
        }
        return out
    }

    nonisolated private static func alphaDilate3x3(_ src: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = src
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var m: UInt8 = 0
                for yy in (y - 1)...(y + 1) {
                    for xx in (x - 1)...(x + 1) {
                        m = max(m, src[yy * width + xx])
                    }
                }
                out[y * width + x] = m
            }
        }
        return out
    }

    nonisolated private static func alphaErode3x3(_ src: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = src
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var m: UInt8 = 255
                for yy in (y - 1)...(y + 1) {
                    for xx in (x - 1)...(x + 1) {
                        m = min(m, src[yy * width + xx])
                    }
                }
                out[y * width + x] = m
            }
        }
        return out
    }

    nonisolated private static func removeIsolatedAlpha(_ src: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = src
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let idx = y * width + x
                let a = src[idx]
                if a < 22 { continue }
                var strongNeighbors = 0
                for yy in (y - 1)...(y + 1) where yy != y {
                    for xx in (x - 1)...(x + 1) where xx != x {
                        if src[yy * width + xx] > 34 { strongNeighbors += 1 }
                    }
                }
                if strongNeighbors <= 1 {
                    out[idx] = 0
                }
            }
        }
        return out
    }

    nonisolated private static func isNearSolidBackground(_ bg: (Double, Double, Double)) -> Bool {
        let (r, g, b) = bg
        let maxRGB = max(r, max(g, b))
        let minRGB = min(r, min(g, b))
        let spread = maxRGB - minRGB
        let nearBlack = maxRGB < 42
        let nearWhite = minRGB > 210
        return (nearBlack || nearWhite) && spread < 22
    }

    nonisolated private static func estimateBackgroundColor(from image: CGImage) -> (Double, Double, Double)? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let context = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let sampleSize = max(12, min(width, height) / 12)
        let corners = [
            (0, 0),
            (max(0, width - sampleSize), 0),
            (0, max(0, height - sampleSize)),
            (max(0, width - sampleSize), max(0, height - sampleSize))
        ]
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, count = 0.0
        for (sx, sy) in corners {
            for y in sy..<(sy + sampleSize) {
                for x in sx..<(sx + sampleSize) {
                    let i = y * bytesPerRow + x * bytesPerPixel
                    sumR += Double(data[i])
                    sumG += Double(data[i + 1])
                    sumB += Double(data[i + 2])
                    count += 1
                }
            }
        }
        guard count > 0 else { return nil }
        return (sumR / count, sumG / count, sumB / count)
    }

    nonisolated private static func hasUsefulTransparency(in image: CGImage) -> Bool {
        let alphaInfo = image.alphaInfo
        switch alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }

        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return false }
        guard let data = image.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else {
            return false
        }
        let bytesPerRow = image.bytesPerRow
        let bytesPerPixel = max(1, image.bitsPerPixel / 8)
        guard bytesPerPixel >= 4 else { return false }

        let sampleStepX = max(1, width / 64)
        let sampleStepY = max(1, height / 64)
        for y in stride(from: 0, to: height, by: sampleStepY) {
            for x in stride(from: 0, to: width, by: sampleStepX) {
                let i = y * bytesPerRow + x * bytesPerPixel
                let a = ptr[i + 3]
                if a < 250 { return true }
            }
        }
        return false
    }

    nonisolated private static func applyGreenScreenMatting(to image: CGImage, ciContext: CIContext) -> CGImage {
        let source = CIImage(cgImage: image)
        guard let chroma = CIFilter(name: "CIColorCubeWithColorSpace") else {
            return image
        }

        let size = 32
        var cubeData = [Float](repeating: 0, count: size * size * size * 4)
        var offset = 0
        for b in 0..<size {
            let blue = Float(b) / Float(size - 1)
            for g in 0..<size {
                let green = Float(g) / Float(size - 1)
                for r in 0..<size {
                    let red = Float(r) / Float(size - 1)

                    // 绿幕去除：G 明显高于 R/B 时降低 alpha
                    let maxRB = max(red, blue)
                    let diff = green - maxRB
                    let alpha: Float
                    if diff > 0.10 {
                        alpha = 0
                    } else if diff > 0.03 {
                        alpha = max(0, 1 - (diff - 0.03) / 0.07)
                    } else {
                        alpha = 1
                    }

                    cubeData[offset] = red
                    cubeData[offset + 1] = green
                    cubeData[offset + 2] = blue
                    cubeData[offset + 3] = alpha
                    offset += 4
                }
            }
        }

        let dataSize = cubeData.count * MemoryLayout<Float>.size
        let data = Data(bytes: cubeData, count: dataSize)
        chroma.setValue(size, forKey: "inputCubeDimension")
        chroma.setValue(data, forKey: "inputCubeData")
        chroma.setValue(CGColorSpaceCreateDeviceRGB(), forKey: "inputColorSpace")
        chroma.setValue(source, forKey: kCIInputImageKey)

        guard let output = chroma.outputImage,
              let cg = ciContext.createCGImage(output, from: source.extent) else {
            return image
        }
        return cg
    }

    func deleteAsset(id: String) {
        updateConfiguration { config in
            guard let asset = config.assets.first(where: { $0.id == id }), !asset.isBundled else {
                return
            }

            if let url = PetAssetResolver().url(for: asset) {
                try? FileManager.default.removeItem(at: url)
            }
            if let sourceRelativePath = asset.sourceRelativePath {
                let sourceURL = DeskPetDirectories.applicationSupport.appendingPathComponent(sourceRelativePath)
                try? FileManager.default.removeItem(at: sourceURL)
            }

            config.assets.removeAll { $0.id == id }
            config.interactionButtons = config.interactionButtons.map { button in
                var nextButton = button
                if nextButton.actionAssetID == id {
                    nextButton.actionAssetID = nil
                    nextButton.mode = .textOnly
                }
                return nextButton
            }

            if config.selectedAssetID == id {
                config.selectedAssetID = config.assets.first?.id ?? PetConfiguration.default.selectedAssetID
            }
        }
    }

    func importInteractionVoice(interactionID: String, from sourceURL: URL) {
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "mp3" || ext == "wav" else {
            return
        }

        let filename = preferredVoiceFilename(from: sourceURL)
        let destinationURL = uniqueURL(in: DeskPetDirectories.sounds, preferredFilename: filename)

        do {
            try DeskPetDirectories.ensureCreated()
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            floatingPetViewModel.showBubble("语音上传失败")
            return
        }

        updateConfiguration { config in
            guard let index = config.interactionButtons.firstIndex(where: { $0.id == interactionID }) else {
                return
            }
            config.interactionButtons[index].voiceAfter = "Sounds/\(destinationURL.lastPathComponent)"
            config.interactionButtons[index].voiceAfterDisplayName = sourceURL.lastPathComponent
        }
    }

    func availableVoices() -> [VoiceOption] {
        // 1) 强优先：开发期项目目录（用户手动放入的本地文件）
        let workspaceVoices = loadVoices(
            from: [(workspaceSoundsURL(), "Resources/Sounds")]
        )
        if !workspaceVoices.isEmpty {
            return workspaceVoices
        }

        // 2) App Bundle 内置资源
        let bundled = loadVoices(
            from: [
                (Bundle.main.resourceURL?.appendingPathComponent("Resources/Sounds"), "Resources/Sounds"),
                (Bundle.main.resourceURL?.appendingPathComponent("Sounds"), "Sounds")
            ]
        )

        if !bundled.isEmpty {
            return bundled
        }

        return loadVoices(from: [(DeskPetDirectories.sounds, "Sounds")])
    }

    private func workspaceSoundsURL() -> URL? {
        // Debug/本地开发固定路径：/Users/apple/Desktop/deskpet/deskpet/Resources/Sounds
        // 若不存在则返回 nil，不影响正式包运行。
        let path = "/Users/apple/Desktop/deskpet/deskpet/Resources/Sounds"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func loadVoices(from candidates: [(URL?, String)]) -> [VoiceOption] {
        var options: [VoiceOption] = []
        var seen = Set<String>()

        for (directory, prefix) in candidates {
            guard let directory else { continue }
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for file in files {
                let ext = file.pathExtension.lowercased()
                guard ext == "mp3" || ext == "wav" else { continue }
                let name = file.lastPathComponent
                let storedPath = "\(prefix)/\(name)"
                if seen.insert(storedPath).inserted {
                    options.append(VoiceOption(id: storedPath, displayName: name, storedPath: storedPath))
                }
            }
        }

        return options.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    func importActionAssetForInteraction(interactionID: String, from sourceURL: URL) {
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "webp" || ext == "mp4" else {
            return
        }

        let id = UUID().uuidString
        let sourceFileName = "\(id).\(ext)"
        let sourceURLInLibrary = DeskPetDirectories.localPetAssets.appendingPathComponent(sourceFileName)

        do {
            try DeskPetDirectories.ensureCreated()
            if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                try FileManager.default.removeItem(at: sourceURLInLibrary)
            }
            try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
        } catch {
            floatingPetViewModel.showBubble("素材上传失败")
            return
        }

        let playable = makePlayableAsset(
            id: id,
            sourceFileName: sourceFileName,
            sourceExtension: ext
        )

        updateConfiguration { config in
            let petID = config.selectedPetID
            config.assets.append(
                PetAsset(
                    id: id,
                    petID: petID,
                    name: sourceURL.lastPathComponent,
                    fileName: playable.fileName,
                    relativePath: "Pets/Local/\(playable.fileName)",
                    kind: playable.kind,
                    isBundled: false,
                    sourceFileName: playable.sourceFileName,
                    sourceRelativePath: playable.sourceRelativePath
                )
            )

            guard let index = config.interactionButtons.firstIndex(where: { $0.id == interactionID }) else {
                return
            }
            config.interactionButtons[index].actionAssetID = id
            config.interactionButtons[index].mode = .actionAsset
        }
    }

    private static func randomShortID(count: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<count).compactMap { _ in chars.randomElement() })
    }

    private func preferredVoiceFilename(from sourceURL: URL) -> String {
        let base = sourceURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = sourceURL.pathExtension.lowercased()
        let safeBase = base.isEmpty ? "voice" : base
        return "\(safeBase).\(ext)"
    }

    private func uniqueURL(in directory: URL, preferredFilename: String) -> URL {
        let target = directory.appendingPathComponent(preferredFilename)
        guard FileManager.default.fileExists(atPath: target.path) else {
            return target
        }

        let ext = target.pathExtension
        let base = target.deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let candidate = directory.appendingPathComponent("\(base)-\(counter).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    private func makePlayableAsset(
        id: String,
        sourceFileName: String,
        sourceExtension: String
    ) -> (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?) {
        let kind: PetAssetKind = sourceExtension == "webp" ? .animation : .video
        return (
            fileName: sourceFileName,
            kind: kind,
            sourceFileName: nil,
            sourceRelativePath: nil
        )
    }
}
