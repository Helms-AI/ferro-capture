import CoreGraphics
import Foundation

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
    public var autoCopyToClipboard: Bool
    public var filenameTemplate: String

    // Video & Audio Defaults
    public var videoCodec: String
    public var videoFps: String
    public var separateAudioTracks: Bool
    public var systemAudioOn: Bool
    public var micOn: Bool
    public var replaySeconds: Int
    public var countdownSeconds: Int
    public var hideDesktopIcons: Bool

    // Appearance & Storage
    public var themeId: String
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

    public static let `default` = AppSettings()

    public init(
        launchAtLogin: Bool = true,
        keepInTray: Bool = true,
        showTrayShortcuts: Bool = true,
        defaultImageFormat: String = "PNG",
        defaultRetinaScale: String = "2×",
        includeWindowShadow: Bool = true,
        autoCopyToClipboard: Bool = true,
        filenameTemplate: String = "{date}_{time}_{app}.{ext}",
        videoCodec: String = "H.264 Hardware",
        videoFps: String = "60 fps",
        separateAudioTracks: Bool = true,
        systemAudioOn: Bool = true,
        micOn: Bool = true,
        replaySeconds: Int = 60,
        countdownSeconds: Int = 3,
        hideDesktopIcons: Bool = true,
        themeId: String = "ferro",
        defaultProviderId: String = StorageProviderId.oneDrive.rawValue,
        localVaultPath: String? = nil,
        aiOfflineOnly: Bool = true,
        aiProposeMode: Bool = true,
        videoAutoZoom: Bool = true,
        videoMotionBlur: Bool = true,
        videoClickRipples: Bool = false,
        videoCursorSmoothing: Double = 0.78,
        videoWebcamLayout: String = "Circle · Bottom Right",
        videoExportFormat: String = "MP4 · H.264 Hardware",
        videoSizeTarget: String = "GitHub ≤ 10 MB"
    ) {
        self.launchAtLogin = launchAtLogin
        self.keepInTray = keepInTray
        self.showTrayShortcuts = showTrayShortcuts
        self.defaultImageFormat = defaultImageFormat
        self.defaultRetinaScale = defaultRetinaScale
        self.includeWindowShadow = includeWindowShadow
        self.autoCopyToClipboard = autoCopyToClipboard
        self.filenameTemplate = filenameTemplate
        self.videoCodec = videoCodec
        self.videoFps = videoFps
        self.separateAudioTracks = separateAudioTracks
        self.systemAudioOn = systemAudioOn
        self.micOn = micOn
        self.replaySeconds = replaySeconds
        self.countdownSeconds = countdownSeconds
        self.hideDesktopIcons = hideDesktopIcons
        self.themeId = themeId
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
        self.autoCopyToClipboard = try c.decodeIfPresent(Bool.self, forKey: .autoCopyToClipboard) ?? d.autoCopyToClipboard
        self.filenameTemplate = try c.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? d.filenameTemplate
        self.videoCodec = try c.decodeIfPresent(String.self, forKey: .videoCodec) ?? d.videoCodec
        self.videoFps = try c.decodeIfPresent(String.self, forKey: .videoFps) ?? d.videoFps
        self.separateAudioTracks = try c.decodeIfPresent(Bool.self, forKey: .separateAudioTracks) ?? d.separateAudioTracks
        self.systemAudioOn = try c.decodeIfPresent(Bool.self, forKey: .systemAudioOn) ?? d.systemAudioOn
        self.micOn = try c.decodeIfPresent(Bool.self, forKey: .micOn) ?? d.micOn
        self.replaySeconds = try c.decodeIfPresent(Int.self, forKey: .replaySeconds) ?? d.replaySeconds
        self.countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? d.countdownSeconds
        self.hideDesktopIcons = try c.decodeIfPresent(Bool.self, forKey: .hideDesktopIcons) ?? d.hideDesktopIcons
        self.themeId = try c.decodeIfPresent(String.self, forKey: .themeId) ?? d.themeId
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

        let workingCG: CGImage
        let didResize: Bool
        if ratio < 0.99 {
            let newW = max(1, Int((Double(sourceCG.width) * ratio).rounded()))
            let newH = max(1, Int((Double(sourceCG.height) * ratio).rounded()))
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(sourceCG, in: CGRect(x: 0, y: 0, width: newW, height: newH))
                if let scaled = ctx.makeImage() {
                    workingCG = scaled
                    didResize = true
                } else {
                    workingCG = sourceCG
                    didResize = false
                }
            } else {
                workingCG = sourceCG
                didResize = false
            }
        } else {
            workingCG = sourceCG
            didResize = false
        }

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
        let finalURL = targetDirectory.appendingPathComponent(fileName)
        try encodedData.write(to: finalURL, options: .atomic)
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
}
