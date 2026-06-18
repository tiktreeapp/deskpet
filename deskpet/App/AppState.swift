//
//  AppState.swift
//  DeskPet
//

import AVFoundation
import AppKit
import Combine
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
            return L10n.tr("error.asset.unsupported_format")
        case .invalidDuration:
            return L10n.tr("error.asset.invalid_duration")
        case .tooLong:
            return L10n.tr("error.asset.too_long")
        case .missingVideoTrack:
            return L10n.tr("error.asset.missing_video_track")
        case .webpEncoderUnavailable:
            return L10n.tr("error.asset.webp_encoder_unavailable")
        case .ffmpegFailed(let reason):
            return L10n.format("error.asset.ffmpeg_failed", arguments: [reason])
        case .webpToolUnavailable:
            return L10n.tr("error.asset.webp_tool_unavailable")
        case .frameExtractionFailed(let reason):
            return L10n.format("error.asset.frame_extraction_failed", arguments: [reason])
        case .coreMLMattingFailed(let reason):
            return L10n.format("error.asset.coreml_matting_failed", arguments: [reason])
        case .animatedOutputRequired:
            return L10n.tr("error.asset.animated_output_required")
        case .destinationCreateFailed:
            return L10n.tr("error.asset.destination_create_failed")
        case .readerAddOutputFailed:
            return L10n.tr("error.asset.reader_add_output_failed")
        case .readerStartFailed(let reason):
            return L10n.format("error.asset.reader_start_failed", arguments: [reason])
        case .readerFailed(let reason):
            return L10n.format("error.asset.reader_failed", arguments: [reason])
        case .finalizeFailed:
            return L10n.tr("error.asset.finalize_failed")
        case .ffmpegUnavailable:
            return L10n.tr("error.asset.ffmpeg_unavailable")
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
    @Published private(set) var availableUpdate: DeskPetUpdate?

    let floatingPetViewModel: FloatingPetViewModel
    private let configStore = JSONConfigStore()

    init() {
        var initialConfiguration = configStore.load()
        initialConfiguration.appearance.healthGuardian.isEnabled = false
        if initialConfiguration.idleMessages.isEmpty {
            initialConfiguration.idleMessages = PetConfiguration.default.idleMessages
        }
        initialConfiguration.normalizeIdleMessages()
        initialConfiguration.normalizeLocalizedDefaults()
        try? configStore.save(initialConfiguration)
        self.configuration = initialConfiguration
        self.floatingPetViewModel = FloatingPetViewModel(configuration: initialConfiguration)
        self.floatingPetViewModel.healthGuardianDidComplete = { [weak self] in
            self?.disableHealthGuardianAfterCompletion()
        }
#if DIRECT_DMG
        Task {
            await refreshAvailableUpdate()
        }
#endif
    }

    func refreshAvailableUpdate() async {
#if DIRECT_DMG
        do {
            availableUpdate = try await DeskPetUpdateChecker.fetchAvailableUpdate()
        } catch {
            availableUpdate = nil
        }
#else
        availableUpdate = nil
#endif
    }

    func updateConfiguration(_ transform: (inout PetConfiguration) -> Void) {
        var nextConfiguration = configuration
        transform(&nextConfiguration)
        nextConfiguration.normalizeInteractionConfiguration()
        nextConfiguration.normalizeIdleMessages()
        nextConfiguration.normalizeLocalizedDefaults()
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble(L10n.tr("error.config_save_failed"))
        }
    }

    private func disableHealthGuardianAfterCompletion() {
        guard configuration.appearance.healthGuardian.isEnabled else {
            return
        }

        updateConfiguration { config in
            config.appearance.healthGuardian.isEnabled = false
        }
        ControlPanelWindowController.shared.refreshIfBound(to: self)
    }

    func selectAsset(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedAssetID = id

        if let asset = nextConfiguration.assets.first(where: { $0.id == id }) {
            if asset.petID == nextConfiguration.selectedPetID {
                nextConfiguration.defaultAnimationAssetID = id
            }
            floatingPetViewModel.selectAsset(asset, configuration: nextConfiguration)
        } else {
            floatingPetViewModel.apply(configuration: nextConfiguration)
        }
        configuration = nextConfiguration

        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble(L10n.tr("error.config_save_failed"))
        }
    }

    func selectPet(id: String) {
        var nextConfiguration = configuration
        nextConfiguration.selectedPetID = id
        nextConfiguration.selectedAssetID = preferredAssetID(for: id, in: nextConfiguration) ?? nextConfiguration.selectedAssetID
        nextConfiguration.normalizeInteractionConfiguration()
        nextConfiguration.normalizeIdleMessages()
        nextConfiguration.normalizeLocalizedDefaults()
        configuration = nextConfiguration
        floatingPetViewModel.apply(configuration: nextConfiguration)
        do {
            try configStore.save(nextConfiguration)
        } catch {
            floatingPetViewModel.showBubble(L10n.tr("error.config_save_failed"))
        }
    }

    private func preferredAssetID(for petID: String, in configuration: PetConfiguration) -> String? {
        let petAssets = configuration.assets.filter { $0.petID == petID }
        guard !petAssets.isEmpty else {
            return nil
        }

        if let defaultID = configuration.defaultAnimationAssetID,
           let defaultAsset = petAssets.first(where: { $0.id == defaultID }) {
            return defaultAsset.id
        }

        if let animatedAsset = petAssets.first(where: { $0.kind == .animation }) {
            return animatedAsset.id
        }

        if let videoAsset = petAssets.first(where: { $0.kind == .video }) {
            return videoAsset.id
        }

        return petAssets.first?.id
    }

    func addPet(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateConfiguration { config in
            let petID = Self.uniquePetID(preferredName: trimmed, existingPets: config.pets)
            let pet = PetProfile(id: petID, name: trimmed)
            config.pets.append(pet)
            config.selectedPetID = pet.id
            config.interactionButtons.append(contentsOf: PetConfiguration.defaultInteractionButtons(for: pet.id))
            config.interactionCycleSettings.append(PetConfiguration.defaultInteractionCycleSettings(for: pet.id))
            config.idleMessages.append(contentsOf: PetConfiguration.defaultIdleMessages(for: pet.id))
        }
    }

    private static func uniquePetID(preferredName: String, existingPets: [PetProfile]) -> String {
        let baseName = preferredName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "／")
            .replacingOccurrences(of: ":", with: "：")
        let safeName = baseName.isEmpty ? L10n.tr("app.new_pet.default_name") : baseName
        let existingIDs = Set(existingPets.map(\.id))
        guard existingIDs.contains(safeName) else {
            return safeName
        }

        var index = 2
        while existingIDs.contains("\(safeName)\(index)") {
            index += 1
        }
        return "\(safeName)\(index)"
    }

    func presentControlPanel(section: ControlPanelSection? = nil, refreshContent: Bool = false) {
        ControlPanelWindowController.shared.show(appState: self, section: section, refreshContent: refreshContent)
    }

    func setAppLanguage(_ language: AppLanguage) {
        guard L10n.currentAppLanguage != language else {
            return
        }

        AppLanguage.persist(language)
        updateConfiguration { _ in }
        (NSApp.delegate as? AppDelegate)?.refreshLocalizedInterface(using: self)
        presentControlPanel(section: .settingsInfo, refreshContent: true)
    }

    func setPetSize(_ size: Double) {
        let clampedSize = min(max(size, 240), 1200)
        updateConfiguration { config in
            config.appearance.petSize = clampedSize
        }
        presentControlPanel(section: .appearance, refreshContent: true)
    }

    func importAssets(from urls: [URL], petID: String? = nil) {
        let allowedExtensions = Set(["webp", "mov"])
        let targetPetID = petID ?? configuration.selectedPetID

        try? DeskPetDirectories.ensureCreated()
        let targetPetFolder = DeskPetDirectories.localPetAssets.appendingPathComponent(targetPetID)
        try? FileManager.default.createDirectory(at: targetPetFolder, withIntermediateDirectories: true)

        updateConfiguration { config in
            for sourceURL in urls {
                let fileExtension = sourceURL.pathExtension.lowercased()
                guard allowedExtensions.contains(fileExtension) else {
                    continue
                }

                let id = UUID().uuidString
                let playable: (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?)

                do {
                    if fileExtension == "mov" {
                        let destinationFileName = "\(id).webp"
                        let destinationURL = targetPetFolder.appendingPathComponent(destinationFileName)
                        try Self.convertMOVToAnimatedWebP(sourceURL: sourceURL, destinationURL: destinationURL) { _ in }
                        playable = (destinationFileName, .image, nil, nil)
                    } else {
                        let sourceFileName = "\(id).\(fileExtension)"
                        let sourceURLInLibrary = targetPetFolder.appendingPathComponent(sourceFileName)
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
                    continue
                }

                config.assets.append(
                    PetAsset(
                        id: id,
                        petID: targetPetID,
                        name: sourceURL.deletingPathExtension().lastPathComponent,
                        fileName: playable.fileName,
                        relativePath: "Pets/Local/\(targetPetID)/\(playable.fileName)",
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
            progress(L10n.tr("progress.unsupported_format"), 0)
            return nil
        }

        let targetPetID = petID ?? configuration.selectedPetID
        let id = UUID().uuidString

        do {
            try DeskPetDirectories.ensureCreated()
            let targetPetFolder = DeskPetDirectories.localPetAssets.appendingPathComponent(targetPetID)
            try? FileManager.default.createDirectory(at: targetPetFolder, withIntermediateDirectories: true)
            
            progress(L10n.tr("progress.uploading"), 0.15)

            let playable: (fileName: String, kind: PetAssetKind, sourceFileName: String?, sourceRelativePath: String?)
            let previewURL: URL
            if fileExtension == "mov" {
                let destinationFileName = "\(id).webp"
                let destinationURL = targetPetFolder.appendingPathComponent(destinationFileName)

                progress(L10n.tr("progress.mov_processing_start"), 0.35)
                try await Task.detached(priority: .userInitiated) {
                    try Self.convertMOVToAnimatedWebP(sourceURL: sourceURL, destinationURL: destinationURL) { fraction in
                        Task { @MainActor in
                            let mapped = 0.35 + min(max(fraction, 0), 1) * 0.60
                            progress(L10n.format("progress.mov_processing_percent", arguments: [Int(mapped * 100)]), mapped)
                        }
                    }
                }.value
                playable = (destinationFileName, .image, nil, nil)
                previewURL = destinationURL
            } else {
                let sourceFileName = "\(id).\(fileExtension)"
                let sourceURLInLibrary = targetPetFolder.appendingPathComponent(sourceFileName)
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
                progress(L10n.tr("progress.upload_complete"), 0.95)
            }

            updateConfiguration { config in
                config.assets.append(
                    PetAsset(
                        id: id,
                        petID: targetPetID,
                        name: sourceURL.deletingPathExtension().lastPathComponent,
                        fileName: playable.fileName,
                        relativePath: "Pets/Local/\(targetPetID)/\(playable.fileName)",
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
            progress(L10n.tr("progress.asset_added"), 1.0)
            return AssetImportResult(previewURL: previewURL, assetID: id)
        } catch {
            progress(L10n.format("progress.processing_failed", arguments: [sourceURL.lastPathComponent]), 0)
            floatingPetViewModel.showBubble(L10n.format("error.asset_upload_failed", arguments: [sourceURL.lastPathComponent]))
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

        do {
            try DeskPetDirectories.ensureCreated()
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let uploadTempDir = DeskPetDirectories.temp.appendingPathComponent("Uploads", isDirectory: true)
            try FileManager.default.createDirectory(at: uploadTempDir, withIntermediateDirectories: true)
            let outputExtension = Self.canWriteWebP() ? "webp" : "gif"
            let outputURL = uniqueURL(in: uploadTempDir, preferredFilename: "\(baseName).\(outputExtension)")

            progress(L10n.tr("progress.animation_conversion_start"), 0.2)

            try await Task.detached(priority: .userInitiated) {
                if outputExtension == "webp" {
                    try Self.convertMOVToAnimatedWebP(sourceURL: sourceURL, destinationURL: outputURL) { fraction in
                        Task { @MainActor in
                            let mapped = 0.2 + min(max(fraction, 0), 1) * 0.75
                            progress(L10n.format("progress.animation_conversion_percent", arguments: [Int(mapped * 100)]), mapped)
                        }
                    }
                } else {
                    try Self.convertMOVToAnimatedGIF(sourceURL: sourceURL, destinationURL: outputURL) { fraction in
                        Task { @MainActor in
                            let mapped = 0.2 + min(max(fraction, 0), 1) * 0.75
                            progress(L10n.format("progress.animation_conversion_percent", arguments: [Int(mapped * 100)]), mapped)
                        }
                    }
                }
            }.value
            progress(L10n.format("progress.animation_conversion_complete", arguments: [outputExtension.uppercased()]), 1.0)
            return ConvertedWebPResult(
                fileURL: outputURL,
                displayName: outputURL.lastPathComponent
            )
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            progress(L10n.format("progress.animation_conversion_failed", arguments: [message]), 0)
            floatingPetViewModel.showBubble(L10n.format("progress.animation_conversion_failed", arguments: [message]))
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
        let targetPetFolder = DeskPetDirectories.localPetAssets.appendingPathComponent(targetPetID, isDirectory: true)
        let destinationURL: URL

        do {
            try DeskPetDirectories.ensureCreated()
            try FileManager.default.createDirectory(at: targetPetFolder, withIntermediateDirectories: true)
            destinationURL = uniqueURL(in: targetPetFolder, preferredFilename: result.fileURL.lastPathComponent)
            if result.fileURL.standardizedFileURL != destinationURL.standardizedFileURL {
                try FileManager.default.copyItem(at: result.fileURL, to: destinationURL)
            }
        } catch {
            floatingPetViewModel.showBubble(L10n.tr("error.asset_add_failed"))
            return nil
        }

        let fileName = destinationURL.lastPathComponent
        let ext = destinationURL.pathExtension.lowercased()
        let kind: PetAssetKind = ext == "webp" ? .animation : .video

        updateConfiguration { config in
            config.assets.append(
                PetAsset(
                    id: id,
                    petID: targetPetID,
                    name: result.displayName,
                    fileName: fileName,
                    relativePath: "Pets/Local/\(targetPetID)/\(fileName)",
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
            throw AssetConversionError.webpToolUnavailable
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

        let sourceFPS = Double(track.nominalFrameRate)
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(sourceFPS, 10.0) : 10.0
        let frameStep = 1.0 / targetFPS
        let expectedFrameCount = max(1, Int(ceil(durationSeconds / frameStep)))

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.webP.identifier as CFString,
            expectedFrameCount,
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

        var nextFrameTime: Double = 0
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var writtenFrames = 0

        var isFinished = false
        while reader.status == .reading && !isFinished {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer(),
                      let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    isFinished = true
                    return
                }

                let presentationTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                if presentationTime + 0.015 < nextFrameTime {
                    return
                }
                nextFrameTime = presentationTime + frameStep

                let ciImage = CIImage(cvImageBuffer: imageBuffer)
                let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
                guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
                    return
                }
                let scaledFrame = downsampleImageIfNeeded(cgImage, maxPixelSize: 512) ?? cgImage
                let processedFrame = applySmartFloodFillMatting(to: scaledFrame)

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

    nonisolated private static func convertMOVToAnimatedGIF(
        sourceURL: URL,
        destinationURL: URL,
        progress: @escaping (Double) -> Void
    ) throws {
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

        let sourceFPS = Double(track.nominalFrameRate)
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(sourceFPS, 10.0) : 10.0
        let frameStep = 1.0 / targetFPS
        let expectedFrameCount = max(1, Int(ceil(durationSeconds / frameStep)))

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            expectedFrameCount,
            nil
        ) else {
            throw AssetConversionError.destinationCreateFailed
        }

        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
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

        var nextFrameTime: Double = 0
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        var writtenFrames = 0

        var isFinished = false
        while reader.status == .reading && !isFinished {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer(),
                      let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    isFinished = true
                    return
                }

                let presentationTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                if presentationTime + 0.015 < nextFrameTime {
                    return
                }
                nextFrameTime = presentationTime + frameStep

                let ciImage = CIImage(cvImageBuffer: imageBuffer)
                let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
                guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else {
                    return
                }
                let scaledFrame = downsampleImageIfNeeded(cgImage, maxPixelSize: 512) ?? cgImage
                let processedFrame = applySmartFloodFillMatting(to: scaledFrame)

                let frameProps: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFDelayTime: frameStep,
                        kCGImagePropertyGIFUnclampedDelayTime: frameStep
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

    nonisolated private static func canWriteWebP() -> Bool {
        let writableTypes = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return writableTypes.contains(UTType.webP.identifier)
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
        let targetFPS: Double = sourceFPS.isFinite && sourceFPS > 1 ? min(sourceFPS, 10.0) : 10.0
        let frameDelayMS = Int(round(1000.0 / targetFPS))
        try extractFramesWithAVFoundation(sourceURL: sourceURL, outputDir: tempRoot, fps: targetFPS, forceMatting: true)
        progress(0.55)

        let frames = (try? FileManager.default.contentsOfDirectory(at: tempRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) ?? []
        guard !frames.isEmpty else {
            throw AssetConversionError.frameExtractionFailed(L10n.tr("error.asset.frame_reason.no_frames_generated"))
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

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])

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
                let scaledFrame = downsampleImageIfNeeded(cgImage, maxPixelSize: 512) ?? cgImage
                let processedFrame = forceMatting ? applySmartFloodFillMatting(to: scaledFrame) : scaledFrame

                let frameURL = outputDir.appendingPathComponent(String(format: "frame_%04d.png", index + 1))
                guard let dest = CGImageDestinationCreateWithURL(frameURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    return // throw Error in autoreleasepool is tricky, let it skip frame
                }
                CGImageDestinationAddImage(dest, processedFrame, nil)
                if CGImageDestinationFinalize(dest) {
                    index += 1
                }
            }
        }

        if index == 0 {
            throw AssetConversionError.frameExtractionFailed(L10n.tr("error.asset.frame_reason.no_frames_extracted"))
        }
    }

    nonisolated private static func downsampleImageIfNeeded(_ image: CGImage, maxPixelSize: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        let longestSide = max(width, height)
        guard longestSide > maxPixelSize else {
            return image
        }

        let scale = CGFloat(maxPixelSize) / CGFloat(longestSide)
        let targetWidth = max(1, Int(CGFloat(width) * scale))
        let targetHeight = max(1, Int(CGFloat(height) * scale))

        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }


    // MARK: - Smart Flood Fill Matting (边缘连通域算法)
    /// 自动检测黑底或绿幕，并使用从边缘向内的泛洪填充算法抠除背景。
    /// 优势：只有与画面边缘连通的背景才会被扣除，宠物内部的黑色眼睛/嘴巴会被完美保留。
    nonisolated private static func applySmartFloodFillMatting(to image: CGImage) -> CGImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }
        
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        let bitsPerComponent = 8
        
        // 必须传 nil 让 CGContext 自己管理内存，否则由于 CGImage 的延迟渲染特性，
        // 函数结束时局部的 Swift 数组会被销毁，导致野指针和 PAC Signature 崩溃。
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        // 获取底层内存指针
        guard let rawData = context.data else { return image }
        let data = rawData.bindMemory(to: UInt8.self, capacity: height * bytesPerRow)
        
        // 1. 从四角检测背景色倾向
        let cornerSize = max(2, min(width, height) / 20)
        let corners = [
            (0, 0),
            (max(0, width - cornerSize), 0),
            (0, max(0, height - cornerSize)),
            (max(0, width - cornerSize), max(0, height - cornerSize))
        ]
        
        var sumR = 0, sumG = 0, sumB = 0, count = 0
        for (cx, cy) in corners {
            for y in cy..<min(cy + cornerSize, height) {
                for x in cx..<min(cx + cornerSize, width) {
                    let i = y * bytesPerRow + x * bytesPerPixel
                    sumR += Int(data[i])
                    sumG += Int(data[i + 1])
                    sumB += Int(data[i + 2])
                    count += 1
                }
            }
        }
        
        guard count > 0 else { return image }
        let avgR = sumR / count
        let avgG = sumG / count
        let avgB = sumB / count
        
        let isBlackBg = (avgR <= 35 && avgG <= 35 && avgB <= 35)
        let isGreenBg = (avgG > avgR + 15 && avgG > avgB + 15 && avgG > 40)
        
        // 如果既不是明显的黑底也不是明显的绿幕，不进行处理
        guard isBlackBg || isGreenBg else { return image }
        
        // 2. 泛洪填充初始化
        var visited = [Bool](repeating: false, count: width * height)
        var queue = [Int32](repeating: 0, count: width * height)
        var head = 0
        var tail = 0
        
        @inline(__always)
        func isBgColor(x: Int, y: Int) -> Bool {
            let i = y * bytesPerRow + x * bytesPerPixel
            let r = Int(data[i])
            let g = Int(data[i+1])
            let b = Int(data[i+2])
            
            if isBlackBg {
                // 黑键阈值放宽到 22，处理由于视频压缩带来的边缘噪点
                return r <= 22 && g <= 22 && b <= 22
            } else {
                // 绿幕色度判定：G 必须显著大于 R 和 B
                return g > r + 10 && g > b + 10 && g > 35
            }
        }
        
        @inline(__always)
        func push(_ x: Int, _ y: Int) {
            let idx = y * width + x
            if !visited[idx] {
                visited[idx] = true
                queue[tail] = Int32(idx)
                tail += 1
            }
        }
        
        // 将四周边缘的疑似背景点推入队列
        for x in 0..<width {
            if isBgColor(x: x, y: 0) { push(x, 0) }
            if isBgColor(x: x, y: height - 1) { push(x, height - 1) }
        }
        for y in 0..<height {
            if isBgColor(x: 0, y: y) { push(0, y) }
            if isBgColor(x: width - 1, y: y) { push(width - 1, y) }
        }
        
        // 3. 泛洪执行 (BFS)
        let dx = [0, 0, -1, 1]
        let dy = [-1, 1, 0, 0]
        
        while head < tail {
            let idx = Int(queue[head])
            head += 1
            
            let cx = idx % width
            let cy = idx / width
            
            // 将此点设为透明
            let i = cy * bytesPerRow + cx * bytesPerPixel
            data[i + 3] = 0 // Alpha = 0
            // 清空 RGB 以免留下彩色边缘毛边
            data[i] = 0
            data[i+1] = 0
            data[i+2] = 0
            
            // 扩展四邻域
            for k in 0..<4 {
                let nx = cx + dx[k]
                let ny = cy + dy[k]
                
                if nx >= 0 && nx < width && ny >= 0 && ny < height {
                    let nIdx = ny * width + nx
                    if !visited[nIdx] && isBgColor(x: nx, y: ny) {
                        push(nx, ny)
                    }
                }
            }
        }
        
        return context.makeImage() ?? image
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
            floatingPetViewModel.showBubble(L10n.tr("error.voice_upload_failed"))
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
        loadVoices(
            from: [
                (Bundle.main.resourceURL, "Resources"),
                (Bundle.main.resourceURL?.appendingPathComponent("Resources/Sounds"), "Resources/Sounds"),
                (DeskPetDirectories.sounds, "Sounds"),
                (Bundle.main.resourceURL?.appendingPathComponent("Sounds"), "Sounds")
            ]
        )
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
        let petID = configuration.interactionButtons.first(where: { $0.id == interactionID })?.petID ?? configuration.selectedPetID
        let targetPetFolder = DeskPetDirectories.localPetAssets.appendingPathComponent(petID, isDirectory: true)
        let sourceURLInLibrary = targetPetFolder.appendingPathComponent(sourceFileName)

        do {
            try DeskPetDirectories.ensureCreated()
            try FileManager.default.createDirectory(at: targetPetFolder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: sourceURLInLibrary.path) {
                try FileManager.default.removeItem(at: sourceURLInLibrary)
            }
            try FileManager.default.copyItem(at: sourceURL, to: sourceURLInLibrary)
        } catch {
            floatingPetViewModel.showBubble(L10n.format("error.asset_upload_failed", arguments: [sourceURL.lastPathComponent]))
            return
        }

        let playable = makePlayableAsset(
            id: id,
            sourceFileName: sourceFileName,
            sourceExtension: ext
        )

        updateConfiguration { config in
            config.assets.append(
                PetAsset(
                    id: id,
                    petID: petID,
                    name: sourceURL.lastPathComponent,
                    fileName: playable.fileName,
                    relativePath: "Pets/Local/\(petID)/\(playable.fileName)",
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
