import AppKit
import CoreGraphics
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

// MARK: - Persistent Application Settings (`<stateDir>/settings.json`)

public struct AppSettings: Codable, Sendable, Equatable {
    // General & Tray
    public var launchAtLogin: Bool
    public var keepInTray: Bool
    public var showTrayShortcuts: Bool

    // Still Capture & Naming Defaults
    public var defaultImageFormat: String
    public var defaultRetinaScale: String
    public var includeWindowShadow: Bool
    public var includeCursorInStillCapture: Bool
    public var playCaptureSound: Bool
    public var openInEditorAfterCapture: Bool
    public var openVideoInEditorAfterRecording: Bool
    public var autoCopyToClipboard: Bool
    public var autoCopyVideoToClipboard: Bool
    public var clipboardFormatPreset: ClipboardFormatPreset
    public var showQuickShelfAfterCapture: Bool
    public var quickShelfAutoDismissSeconds: Int
    public var autoUploadAfterCapture: Bool
    public var filenameTemplate: String

    // Video & Audio Defaults
    public var videoCodec: String
    public var videoFps: String
    public var separateAudioTracks: Bool
    public var showCursorInVideo: Bool
    public var systemAudioOn: Bool
    public var micOn: Bool
    public var replaySeconds: Int
    public var countdownSeconds: Int
    public var hideDesktopIcons: Bool

    // Appearance & Storage
    // A rendered fallback must never become the user's local choice.
    public var themeId: String {
        didSet { followsSharedAppearance = false }
    }
    public var followsSharedAppearance: Bool
    public var themeOverrideID: String? {
        followsSharedAppearance ? nil : themeId
    }
    public var defaultProviderId: String
    public var localVaultPath: String?

    // AI Studio
    public var aiOfflineOnly: Bool
    public var aiProposeMode: Bool

    // Video Studio
    public var videoAutoZoom: Bool
    public var videoMotionBlur: Bool
    public var videoClickRipples: Bool
    public var videoCursorSmoothing: Double
    public var videoWebcamLayout: String
    public var videoExportFormat: String
    public var videoSizeTarget: String
    public var livePrivacyRules: [LivePrivacyRule]

    public static let `default` = AppSettings()

    public init(
        launchAtLogin: Bool = false,
        keepInTray: Bool = true,
        showTrayShortcuts: Bool = true,
        defaultImageFormat: String = "PNG",
        defaultRetinaScale: String = "2×",
        includeWindowShadow: Bool = true,
        includeCursorInStillCapture: Bool = false,
        playCaptureSound: Bool = false,
        openInEditorAfterCapture: Bool = true,
        openVideoInEditorAfterRecording: Bool = true,
        autoCopyToClipboard: Bool = true,
        autoCopyVideoToClipboard: Bool = true,
        clipboardFormatPreset: ClipboardFormatPreset = .rawImage,
        showQuickShelfAfterCapture: Bool = true,
        quickShelfAutoDismissSeconds: Int = QuickShelfPolicy.defaultAutoDismissSeconds,
        autoUploadAfterCapture: Bool = false,
        filenameTemplate: String = "{date}_{time}_{app}.{ext}",
        videoCodec: String = "H.264 Hardware",
        videoFps: String = "60 fps",
        separateAudioTracks: Bool = true,
        showCursorInVideo: Bool = true,
        systemAudioOn: Bool = true,
        micOn: Bool = true,
        replaySeconds: Int = 60,
        countdownSeconds: Int = 3,
        hideDesktopIcons: Bool = false,
        themeId: String? = nil,
        defaultProviderId: String = StorageProviderId.local.rawValue,
        localVaultPath: String? = nil,
        aiOfflineOnly: Bool = true,
        aiProposeMode: Bool = true,
        videoAutoZoom: Bool = true,
        videoMotionBlur: Bool = true,
        videoClickRipples: Bool = false,
        videoCursorSmoothing: Double = 0.78,
        videoWebcamLayout: String = "Circle · Bottom Right",
        videoExportFormat: String = "MP4 · H.264 Hardware",
        videoSizeTarget: String = "GitHub ≤ 10 MB",
        livePrivacyRules: [LivePrivacyRule] = LivePrivacyEngine.defaultRules
    ) {
        self.launchAtLogin = launchAtLogin
        self.keepInTray = keepInTray
        self.showTrayShortcuts = showTrayShortcuts
        self.defaultImageFormat = defaultImageFormat
        self.defaultRetinaScale = defaultRetinaScale
        self.includeWindowShadow = includeWindowShadow
        self.includeCursorInStillCapture = includeCursorInStillCapture
        self.playCaptureSound = playCaptureSound
        self.openInEditorAfterCapture = openInEditorAfterCapture
        self.openVideoInEditorAfterRecording = openVideoInEditorAfterRecording
        self.autoCopyToClipboard = autoCopyToClipboard
        self.autoCopyVideoToClipboard = autoCopyVideoToClipboard
        self.clipboardFormatPreset = clipboardFormatPreset
        self.showQuickShelfAfterCapture = showQuickShelfAfterCapture
        self.quickShelfAutoDismissSeconds = QuickShelfPolicy.normalizedAutoDismissSeconds(quickShelfAutoDismissSeconds)
        self.autoUploadAfterCapture = autoUploadAfterCapture
        self.filenameTemplate = filenameTemplate
        self.videoCodec = videoCodec
        self.videoFps = videoFps
        self.separateAudioTracks = separateAudioTracks
        self.showCursorInVideo = showCursorInVideo
        self.systemAudioOn = systemAudioOn
        self.micOn = micOn
        self.replaySeconds = replaySeconds
        self.countdownSeconds = countdownSeconds
        self.hideDesktopIcons = hideDesktopIcons
        self.themeId = themeId ?? "ferro"
        self.followsSharedAppearance = themeId == nil
        self.defaultProviderId = defaultProviderId
        self.localVaultPath = localVaultPath
        self.aiOfflineOnly = aiOfflineOnly
        self.aiProposeMode = aiProposeMode
        self.videoAutoZoom = videoAutoZoom
        self.videoMotionBlur = videoMotionBlur
        self.videoClickRipples = videoClickRipples
        self.videoCursorSmoothing = videoCursorSmoothing
        self.videoWebcamLayout = videoWebcamLayout
        self.videoExportFormat = videoExportFormat
        self.videoSizeTarget = videoSizeTarget
        self.livePrivacyRules = livePrivacyRules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.keepInTray = try c.decodeIfPresent(Bool.self, forKey: .keepInTray) ?? d.keepInTray
        self.showTrayShortcuts = try c.decodeIfPresent(Bool.self, forKey: .showTrayShortcuts) ?? d.showTrayShortcuts
        self.defaultImageFormat = try c.decodeIfPresent(String.self, forKey: .defaultImageFormat) ?? d.defaultImageFormat
        self.defaultRetinaScale = try c.decodeIfPresent(String.self, forKey: .defaultRetinaScale) ?? d.defaultRetinaScale
        self.includeWindowShadow = try c.decodeIfPresent(Bool.self, forKey: .includeWindowShadow) ?? d.includeWindowShadow
        self.includeCursorInStillCapture = try c.decodeIfPresent(Bool.self, forKey: .includeCursorInStillCapture) ?? d.includeCursorInStillCapture
        self.playCaptureSound = try c.decodeIfPresent(Bool.self, forKey: .playCaptureSound) ?? d.playCaptureSound
        let openImg = try c.decodeIfPresent(Bool.self, forKey: .openInEditorAfterCapture) ?? d.openInEditorAfterCapture
        self.openInEditorAfterCapture = openImg
        self.openVideoInEditorAfterRecording = try c.decodeIfPresent(Bool.self, forKey: .openVideoInEditorAfterRecording) ?? openImg
        self.autoCopyToClipboard = try c.decodeIfPresent(Bool.self, forKey: .autoCopyToClipboard) ?? d.autoCopyToClipboard
        self.autoCopyVideoToClipboard = try c.decodeIfPresent(Bool.self, forKey: .autoCopyVideoToClipboard) ?? d.autoCopyVideoToClipboard
        self.clipboardFormatPreset = try c.decodeIfPresent(ClipboardFormatPreset.self, forKey: .clipboardFormatPreset) ?? d.clipboardFormatPreset
        self.showQuickShelfAfterCapture = try c.decodeIfPresent(Bool.self, forKey: .showQuickShelfAfterCapture) ?? d.showQuickShelfAfterCapture
        let rawShelfDismiss = try c.decodeIfPresent(Int.self, forKey: .quickShelfAutoDismissSeconds) ?? d.quickShelfAutoDismissSeconds
        self.quickShelfAutoDismissSeconds = QuickShelfPolicy.normalizedAutoDismissSeconds(rawShelfDismiss)
        self.autoUploadAfterCapture = try c.decodeIfPresent(Bool.self, forKey: .autoUploadAfterCapture) ?? d.autoUploadAfterCapture
        self.filenameTemplate = try c.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? d.filenameTemplate
        self.videoCodec = try c.decodeIfPresent(String.self, forKey: .videoCodec) ?? d.videoCodec
        self.videoFps = try c.decodeIfPresent(String.self, forKey: .videoFps) ?? d.videoFps
        self.separateAudioTracks = try c.decodeIfPresent(Bool.self, forKey: .separateAudioTracks) ?? d.separateAudioTracks
        self.showCursorInVideo = try c.decodeIfPresent(Bool.self, forKey: .showCursorInVideo) ?? d.showCursorInVideo
        self.systemAudioOn = try c.decodeIfPresent(Bool.self, forKey: .systemAudioOn) ?? d.systemAudioOn
        self.micOn = try c.decodeIfPresent(Bool.self, forKey: .micOn) ?? d.micOn
        self.replaySeconds = try c.decodeIfPresent(Int.self, forKey: .replaySeconds) ?? d.replaySeconds
        self.countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? d.countdownSeconds
        self.hideDesktopIcons = try c.decodeIfPresent(Bool.self, forKey: .hideDesktopIcons) ?? d.hideDesktopIcons
        let savedTheme = try c.decodeIfPresent(String.self, forKey: .themeId)
        self.themeId = savedTheme ?? d.themeId
        self.followsSharedAppearance = try c.decodeIfPresent(Bool.self, forKey: .followsSharedAppearance)
            ?? (savedTheme == nil)
        self.defaultProviderId = try c.decodeIfPresent(String.self, forKey: .defaultProviderId) ?? d.defaultProviderId
        self.localVaultPath = try c.decodeIfPresent(String.self, forKey: .localVaultPath)
        self.aiOfflineOnly = try c.decodeIfPresent(Bool.self, forKey: .aiOfflineOnly) ?? d.aiOfflineOnly
        self.aiProposeMode = try c.decodeIfPresent(Bool.self, forKey: .aiProposeMode) ?? d.aiProposeMode
        self.videoAutoZoom = try c.decodeIfPresent(Bool.self, forKey: .videoAutoZoom) ?? d.videoAutoZoom
        self.videoMotionBlur = try c.decodeIfPresent(Bool.self, forKey: .videoMotionBlur) ?? d.videoMotionBlur
        self.videoClickRipples = try c.decodeIfPresent(Bool.self, forKey: .videoClickRipples) ?? d.videoClickRipples
        self.videoCursorSmoothing = try c.decodeIfPresent(Double.self, forKey: .videoCursorSmoothing) ?? d.videoCursorSmoothing
        self.videoWebcamLayout = try c.decodeIfPresent(String.self, forKey: .videoWebcamLayout) ?? d.videoWebcamLayout
        self.videoExportFormat = try c.decodeIfPresent(String.self, forKey: .videoExportFormat) ?? d.videoExportFormat
        self.videoSizeTarget = try c.decodeIfPresent(String.self, forKey: .videoSizeTarget) ?? d.videoSizeTarget
        self.livePrivacyRules = try c.decodeIfPresent([LivePrivacyRule].self, forKey: .livePrivacyRules) ?? d.livePrivacyRules
    }
}

public struct AppSettingsStore: Sendable {
    public let fileURL: URL

    public init(stateDirectory: URL) {
        self.fileURL = stateDirectory.appendingPathComponent("settings.json")
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings.default
        }
        return decoded
    }

    public func save(_ settings: AppSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func reset() throws -> AppSettings {
        let defaults = AppSettings.default
        try save(defaults)
        return defaults
    }
}

// MARK: - Capture Defaults Post-Processor (Format, Retina Scale & Filename Template)

public struct FinalizedCapture: Sendable, Equatable {
    public let finalURL: URL
    public let data: Data
    public let width: Int
    public let height: Int
    public let fileExtension: String
    public let isFallback: Bool

    public init(
        finalURL: URL,
        data: Data,
        width: Int,
        height: Int,
        fileExtension: String,
        isFallback: Bool
    ) {
        self.finalURL = finalURL
        self.data = data
        self.width = width
        self.height = height
        self.fileExtension = fileExtension
        self.isFallback = isFallback
    }
}

public enum CaptureDefaultsProcessor {
    public static func resolveScale(from label: String) -> Double {
        let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("1") { return 1.0 }
        return 2.0
    }

    /// Memory-first finalization: encodes an in-memory `CGImage` directly to the final Vault path with zero temp files.
    public static func finalizeImage(
        _ sourceCG: CGImage,
        targetDirectory: URL,
        filenameTemplate: String,
        appSlug: String,
        formatLabel: String,
        retinaScaleLabel: String,
        sourceBackingScale: Double = 2.0,
        date: Date = Date(),
        memoryPool: CaptureMemoryPool = .shared
    ) throws -> FinalizedCapture {
        let pooled = memoryPool.store(sourceCG)
        defer { pooled.release() }

        let fm = FileManager.default
        if !fm.fileExists(atPath: targetDirectory.path) {
            try fm.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        }

        let targetScale = resolveScale(from: retinaScaleLabel)
        let ratio: Double = (sourceBackingScale > 1.0 && targetScale < sourceBackingScale)
            ? (targetScale / sourceBackingScale)
            : 1.0

        let workingCG = scaledImage(sourceCG, ratio: ratio)
        let format = ImageStudioRenderer.ExportFormat.from(displayLabel: formatLabel)
        guard let encoded = ImageStudioRenderer.encodeWithMetadata(workingCG, format: format) else {
            throw NSError(
                domain: "FerroCapture.CaptureDefaults",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode capture as \(formatLabel)"]
            )
        }
        let fileName = LocalVaultStore.formatFilename(
            template: filenameTemplate,
            app: appSlug,
            ext: encoded.fileExtension,
            date: date
        )
        let finalURL = try LocalVaultStore.saveUnique(encoded.data, fileName: fileName, in: targetDirectory)
        return FinalizedCapture(
            finalURL: finalURL,
            data: encoded.data,
            width: workingCG.width,
            height: workingCG.height,
            fileExtension: encoded.fileExtension,
            isFallback: encoded.isFallback
        )
    }

    public static func finalizeCapture(
        tempPNGURL: URL,
        targetDirectory: URL,
        filenameTemplate: String,
        appSlug: String,
        formatLabel: String,
        retinaScaleLabel: String,
        sourceBackingScale: Double = 2.0,
        date: Date = Date()
    ) throws -> FinalizedCapture {
        let fm = FileManager.default
        if !fm.fileExists(atPath: targetDirectory.path) {
            try fm.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        }
        guard let sourceCG = ImageStudioRenderer.loadCGImage(fromPath: tempPNGURL.path) else {
            throw NSError(
                domain: "FerroCapture.CaptureDefaults",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to read captured PNG at \(tempPNGURL.path)"]
            )
        }

        let targetScale = resolveScale(from: retinaScaleLabel)
        let ratio: Double = (sourceBackingScale > 1.0 && targetScale < sourceBackingScale)
            ? (targetScale / sourceBackingScale)
            : 1.0
        let workingCG = scaledImage(sourceCG, ratio: ratio)
        let didResize = (workingCG.width != sourceCG.width || workingCG.height != sourceCG.height)

        let format = ImageStudioRenderer.ExportFormat.from(displayLabel: formatLabel)
        let encodedData: Data
        let ext: String
        let isFallback: Bool

        if format == .png && !didResize {
            encodedData = try Data(contentsOf: tempPNGURL)
            ext = "png"
            isFallback = false
        } else {
            guard let encoded = ImageStudioRenderer.encodeWithMetadata(workingCG, format: format) else {
                throw NSError(
                    domain: "FerroCapture.CaptureDefaults",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to encode capture as \(formatLabel)"]
                )
            }
            encodedData = encoded.data
            ext = encoded.fileExtension
            isFallback = encoded.isFallback
        }

        let fileName = LocalVaultStore.formatFilename(
            template: filenameTemplate,
            app: appSlug,
            ext: ext,
            date: date
        )
        let finalURL = try LocalVaultStore.saveUnique(encodedData, fileName: fileName, in: targetDirectory)
        if tempPNGURL.standardizedFileURL != finalURL.standardizedFileURL {
            try? fm.removeItem(at: tempPNGURL)
        }
        return FinalizedCapture(
            finalURL: finalURL,
            data: encodedData,
            width: workingCG.width,
            height: workingCG.height,
            fileExtension: ext,
            isFallback: isFallback
        )
    }

    private static func scaledImage(_ sourceCG: CGImage, ratio: Double) -> CGImage {
        guard ratio < 0.99 else { return sourceCG }
        let newW = max(1, Int((Double(sourceCG.width) * ratio).rounded()))
        let newH = max(1, Int((Double(sourceCG.height) * ratio).rounded()))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return sourceCG
        }
        ctx.interpolationQuality = .high
        ctx.draw(sourceCG, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? sourceCG
    }
}

// MARK: - Default Image Editor Registration & File Routing

public struct DefaultEditorStatus: Sendable, Equatable {
    public let isDefaultForAll: Bool
    public let defaultedTypes: [UTType]
    public let totalTypes: Int
    public let statusSummary: String

    public init(
        isDefaultForAll: Bool,
        defaultedTypes: [UTType],
        totalTypes: Int,
        statusSummary: String
    ) {
        self.isDefaultForAll = isDefaultForAll
        self.defaultedTypes = defaultedTypes
        self.totalTypes = totalTypes
        self.statusSummary = statusSummary
    }
}

public struct DefaultEditorResult: Sendable, Equatable {
    public let status: DefaultEditorStatus
    public let errors: [String]

    public init(status: DefaultEditorStatus, errors: [String]) {
        self.status = status
        self.errors = errors
    }
}

public enum DefaultImageEditorService {
    public static let supportedImageTypes: [UTType] = [
        .png, .jpeg, .webP, .gif, .tiff, .heic,
    ]

    private static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "tiff", "tif", "gif", "heic", "heif", "bmp",
    ]

    private static let supportedVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "webm",
    ]

    public static func isImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedImageExtensions.contains(ext)
    }

    public static func isVideoURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedVideoExtensions.contains(ext)
    }

    public static func currentStatus(appBundleURL: URL = Bundle.main.bundleURL) -> DefaultEditorStatus {
        let targetURL = appBundleURL.standardizedFileURL
        let targetBundleId = Bundle(url: targetURL)?.bundleIdentifier
        var defaulted: [UTType] = []
        var firstOtherHandlerName: String?

        for type in supportedImageTypes {
            guard let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: type)?.standardizedFileURL else {
                continue
            }
            let handlerBundleId = Bundle(url: handlerURL)?.bundleIdentifier
            let matchesPath = handlerURL == targetURL
            let matchesId = (targetBundleId != nil && handlerBundleId == targetBundleId)
            if matchesPath || matchesId {
                defaulted.append(type)
            } else if firstOtherHandlerName == nil {
                firstOtherHandlerName = handlerURL.deletingPathExtension().lastPathComponent
            }
        }

        let total = supportedImageTypes.count
        let all = defaulted.count == total
        let summary: String
        if all {
            summary = "Default editor for all \(total) image formats"
        } else if !defaulted.isEmpty {
            summary = "Default for \(defaulted.count)/\(total) image formats"
        } else if let other = firstOtherHandlerName, !other.isEmpty {
            summary = "Not default (\(other) handles PNG)"
        } else {
            summary = "Not set as default image editor"
        }

        return DefaultEditorStatus(
            isDefaultForAll: all,
            defaultedTypes: defaulted,
            totalTypes: total,
            statusSummary: summary
        )
    }

    public static func setAsDefaultImageEditor(appBundleURL: URL = Bundle.main.bundleURL) async -> DefaultEditorResult {
        let targetURL = appBundleURL.standardizedFileURL
        guard targetURL.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: targetURL.path) else {
            let status = currentStatus(appBundleURL: targetURL)
            return DefaultEditorResult(
                status: status,
                errors: ["Run the bundled FerroCapture.app to register as default image editor."]
            )
        }

        var errors: [String] = []
        for type in supportedImageTypes {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: targetURL, toOpen: type)
            } catch {
                errors.append("\(type.preferredFilenameExtension?.uppercased() ?? type.identifier): \(error.localizedDescription)")
            }
        }

        let updated = currentStatus(appBundleURL: targetURL)
        return DefaultEditorResult(status: updated, errors: errors)
    }
}

// MARK: - Dual Image + File URL Clipboard Helper

private final class DirectImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let image: CGImage

    init(image: CGImage) {
        self.image = image
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .png {
            let buffer = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            if CGImageDestinationFinalize(dest) {
                item.setData(buffer as Data, forType: .png)
            }
        } else if type == .tiff {
            let buffer = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(buffer, UTType.tiff.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            if CGImageDestinationFinalize(dest) {
                item.setData(buffer as Data, forType: .tiff)
            }
        }
    }
}

public enum CaptureClipboard {
    private static let providerLock = OSAllocatedUnfairLock<DirectImagePasteboardProvider?>(initialState: nil)

    /// Zero-copy pasteboard handoff backed by a lazy `NSPasteboardItemDataProvider` (encodes PNG/TIFF only on paste).
    public static func copyDirectImage(
        _ image: CGImage,
        to pasteboard: NSPasteboard = .general
    ) {
        let provider = DirectImagePasteboardProvider(image: image)
        providerLock.withLock { $0 = provider }

        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// Writes a smart clipboard payload (raw image, Markdown image/table, CSV, or plain OCR).
    public static func writeSmartPayload(
        _ payload: SmartClipboardPayload,
        image: CGImage? = nil,
        to pasteboard: NSPasteboard = .general
    ) {
        if payload.preset == .rawImage, let image {
            copyDirectImage(image, to: pasteboard)
            return
        }
        pasteboard.clearContents()
        if let text = payload.text {
            pasteboard.setString(text, forType: .string)
        } else if let url = payload.imageURL {
            pasteboard.writeObjects([url.standardizedFileURL as NSURL])
        }
    }

    /// What to copy instead of the picture, or nil when the picture itself is right.
    /// Secrets are masked first, because people paste this text elsewhere.
    public static func payload(for preset: ClipboardFormatPreset, imageURL: URL, blocks: [OcrTextBlock]) -> SmartClipboardPayload? {
        switch preset {
        case .rawImage:
            return nil
        case .markdownImage:
            return SmartClipboardFormatter.format(preset: preset, imageURL: imageURL, ocrText: "")
        case .markdownTable, .csvTable, .plainOcr:
            let clean = blocks.map {
                OcrTextBlock(text: PiiScanner.scan(text: $0.text).redactedText, x: $0.x, y: $0.y, width: $0.width, height: $0.height)
            }
            let text = clean.map(\.text).joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return SmartClipboardFormatter.format(preset: preset, imageURL: imageURL, ocrText: text, blocks: clean)
        }
    }

    /// Writes BOTH image data (PNG/TIFF) AND file URL (`NSURL`) to the pasteboard.
    public static func writeImageCapture(
        url: URL,
        data: Data,
        fileExtension: String,
        to pasteboard: NSPasteboard = .general
    ) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        let lowerExt = fileExtension.lowercased()
        if lowerExt == "png" {
            item.setData(data, forType: .png)
            if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
        } else {
            if let img = NSImage(contentsOf: url) ?? NSImage(data: data),
               let tiff = img.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
                if let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    item.setData(png, forType: .png)
                }
            }
            if lowerExt == "gif" {
                item.setData(data, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
            }
        }
        item.setString(url.standardizedFileURL.absoluteString, forType: .fileURL)
        pasteboard.writeObjects([item])
    }

    /// Writes the saved video file URL (`NSURL`) to the pasteboard.
    public static func writeVideoFile(
        url: URL,
        to pasteboard: NSPasteboard = .general
    ) {
        pasteboard.clearContents()
        pasteboard.writeObjects([url.standardizedFileURL as NSURL])
    }
}

// MARK: - Webcam Bubble Corner Positioning

public enum WebcamCorner: String, Sendable, Equatable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft

    public static func from(layoutLabel: String) -> WebcamCorner {
        let lower = layoutLabel.lowercased()
        let isTop = lower.contains("top")
        let isLeft = lower.contains("left")
        switch (isTop, isLeft) {
        case (true, true): return .topLeft
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }
}

// MARK: - Cross-Process Rolling Replay Save IPC Contract

public enum ReplaySaveIpcContract {
    public static let notificationName = Notification.Name("\(BuildIdentity.bundleID).saveReplay")
}

public struct ReplaySaveIpcRequest: Codable, Sendable, Equatable {
    public let requestId: String
    public let responsePath: String
    public let outputPath: String?
    public let lastSeconds: Double?

    public init(
        requestId: String,
        responsePath: String,
        outputPath: String? = nil,
        lastSeconds: Double? = nil
    ) {
        self.requestId = requestId
        self.responsePath = responsePath
        self.outputPath = outputPath
        self.lastSeconds = lastSeconds
    }
}

public struct ReplaySaveIpcResponse: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let requestId: String
    public let ok: Bool
    public let filePath: String?
    public let byteCount: Int64?
    public let durationSec: Double?
    public let width: Int?
    public let height: Int?
    public let error: String?

    public init(
        schemaVersion: Int = 1,
        requestId: String,
        ok: Bool,
        filePath: String? = nil,
        byteCount: Int64? = nil,
        durationSec: Double? = nil,
        width: Int? = nil,
        height: Int? = nil,
        error: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.requestId = requestId
        self.ok = ok
        self.filePath = filePath
        self.byteCount = byteCount
        self.durationSec = durationSec
        self.width = width
        self.height = height
        self.error = error
    }
}

// MARK: - Studio Active Image Upload Resolver

public enum StudioUploadTarget: Equatable, Sendable {
    case existingVaultEntry(VaultEntry)
    case externalFile(URL)
    case none
}

public enum StudioUploadResolver {
    public static func resolve(
        activeStudioImagePath: String?,
        vaultEntries: [VaultEntry]
    ) -> StudioUploadTarget {
        guard let rawPath = activeStudioImagePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty,
              FileManager.default.fileExists(atPath: rawPath) else {
            return .none
        }
        let activeURL = URL(fileURLWithPath: rawPath).standardizedFileURL
        if let matched = vaultEntries.first(where: { entry in
            guard let ep = entry.filePath else { return false }
            return URL(fileURLWithPath: ep).standardizedFileURL == activeURL
        }) {
            return .existingVaultEntry(matched)
        }
        return .externalFile(activeURL)
    }
}
