import Foundation

// MARK: - Capture Modes & Media Types

public enum CaptureMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case region
    case window
    case display
    case scroll2d
    case video4k
    case gifWebp
    case replaySave
    case ocrDirect
    case rulerEyedropper

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .region: return "Region Capture"
        case .window: return "Smart Window"
        case .display: return "Fullscreen / Display"
        case .scroll2d: return "Scrolling 2D Capture"
        case .video4k: return "Video 4K 60fps"
        case .gifWebp: return "GIF / Animated WebP"
        case .replaySave: return "Rolling Replay Buffer"
        case .ocrDirect: return "Direct OCR & QR"
        case .rulerEyedropper: return "Ruler & Eyedropper"
        }
    }

    public var categoryTag: String {
        switch self {
        case .region, .window, .display: return "Still"
        case .scroll2d: return "Stitch"
        case .video4k: return "Video"
        case .gifWebp: return "Motion"
        case .replaySave: return "Buffer"
        case .ocrDirect: return "Offline"
        case .rulerEyedropper: return "Tool"
        }
    }

    public var detail: String {
        switch self {
        case .region: return "Free area selection with 8× pixel loupe, live coordinate HUD, and smart edge snapping."
        case .window: return "Auto-detect windows or UI controls with optional shadow preservation and alpha."
        case .display: return "Active monitor or all displays with optional desktop-icon auto-hide."
        case .scroll2d: return "Auto-scroll or manually stitch vertical, horizontal, and panoramic pages."
        case .video4k: return "Hardware VideoToolbox recording with separate system/mic tracks and cursor telemetry."
        case .gifWebp: return "Smart palette quantization with GitHub (10 MB), Discord, and Slack presets."
        case .replaySave: return "OBS-style ring buffer keeping the last 60s ready to save retroactively."
        case .ocrDirect: return "Extract text or decode QR/barcodes directly to clipboard using Apple Vision."
        case .rulerEyedropper: return "Measure pixel distances and copy HEX, RGB, HSL, or OKLCH color values."
        }
    }

    public var formatHint: String {
        switch self {
        case .region: return "PNG / WebP"
        case .window: return "Alpha OK"
        case .display: return "Retina 2×"
        case .scroll2d: return "Vertical / 2D"
        case .video4k: return "H.264 / HEVC"
        case .gifWebp: return "GIF / WebP"
        case .replaySave: return "60s active"
        case .ocrDirect: return "0 network"
        case .rulerEyedropper: return "OKLCH ready"
        }
    }

    public var hotkeyAction: HotkeyAction {
        switch self {
        case .region: return .captureRegion
        case .window: return .captureWindow
        case .display: return .captureDisplay
        case .scroll2d: return .captureScroll
        case .video4k: return .recordVideo
        case .gifWebp: return .recordGif
        case .replaySave: return .saveReplay
        case .ocrDirect: return .grabTextOcr
        case .rulerEyedropper: return .rulerColorPicker
        }
    }

    public var hubRoute: CaptureHubRoute {
        switch self {
        case .region: return .captureRegion
        case .window: return .captureWindow
        case .display: return .captureDisplay
        case .scroll2d: return .scrollStitch
        case .video4k: return .openVideoStudio
        case .gifWebp: return .captureGif
        case .replaySave: return .saveReplay
        case .ocrDirect: return .directOcrQr
        case .rulerEyedropper: return .pixelRuler
        }
    }
}

public enum CaptureHubRoute: Sendable, Equatable {
    case captureRegion
    case captureWindow
    case captureDisplay
    case scrollStitch
    case openVideoStudio
    case captureGif
    case saveReplay
    case directOcrQr
    case pixelRuler
}

public enum CountdownTickOutcome: Sendable, Equatable {
    case remaining(Int)
    case complete
    case cancelled
}

public struct CountdownState: Sendable, Equatable {
    public let totalSeconds: Int
    public private(set) var remainingSeconds: Int
    public private(set) var isCancelled: Bool = false

    public init(seconds: Int) {
        let clamped = max(0, seconds)
        self.totalSeconds = clamped
        self.remainingSeconds = clamped
    }

    public var isFinished: Bool {
        !isCancelled && remainingSeconds <= 0
    }

    public var shouldShowOverlay: Bool {
        !isCancelled && remainingSeconds > 0
    }

    public var displayLabel: String {
        "\(max(0, remainingSeconds))"
    }

    public var progress: Double {
        guard totalSeconds > 0, !isCancelled else { return 0.0 }
        return min(1.0, max(0.0, Double(remainingSeconds) / Double(totalSeconds)))
    }

    public mutating func tick() -> CountdownTickOutcome {
        if isCancelled { return .cancelled }
        if remainingSeconds <= 1 {
            remainingSeconds = 0
            return .complete
        }
        remainingSeconds -= 1
        return .remaining(remainingSeconds)
    }

    public mutating func cancel() {
        isCancelled = true
    }

    public static func shouldDelayCapture(mode: String, countdownSeconds: Int) -> Bool {
        guard countdownSeconds > 0 else { return false }
        switch mode.lowercased() {
        case "window", "display", "recording":
            return true
        default:
            return false
        }
    }
}

public enum MediaType: String, Codable, Sendable, CaseIterable {
    case image
    case video
    case gif
    case ocr
}

// MARK: - Display & Window Discovery

public struct DisplayDescriptor: Codable, Sendable, Identifiable, Equatable {
    public let id: UInt32
    public let name: String
    public let width: Int
    public let height: Int
    public let scale: Double
    public let isPrimary: Bool

    public init(id: UInt32, name: String, width: Int, height: Int, scale: Double, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.scale = scale
        self.isPrimary = isPrimary
    }
}

public struct WindowDescriptor: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let ownerName: String
    public let title: String
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(id: Int, ownerName: String, title: String, x: Int, y: Int, width: Int, height: Int) {
        self.id = id
        self.ownerName = ownerName
        self.title = title
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

// MARK: - Storage Providers (@ferro/storage@1)

public enum StorageProviderId: String, Codable, Sendable, CaseIterable, Identifiable {
    case local = "local"
    case googleDrive = "google-drive"
    case googlePhotos = "google-photos"
    case oneDrive = "onedrive"
    case dropbox = "dropbox"
    case box = "box"
    case icloud = "icloud"
    case nextcloud = "nextcloud"
    case s3 = "s3"

    public var id: String { rawValue }
}

public enum AuthKind: String, Codable, Sendable {
    case none
    case oauthPkce = "oauth_pkce"
    case nativeOs = "native_os"
    case appPassword = "app_password"
    case accessKey = "access_key"
}

public struct StorageProviderDescriptor: Codable, Sendable, Identifiable, Equatable {
    public let id: StorageProviderId
    public let code: String
    public let displayName: String
    public let defaultDestination: String
    public let note: String
    public let authKind: AuthKind
    public let enabledByDefault: Bool
    public let supportsShareLink: Bool
    public let scopes: [String]
    public let authorizeEndpoint: String?
    public let defaultClientId: String?

    public init(
        id: StorageProviderId,
        code: String,
        displayName: String,
        defaultDestination: String,
        note: String,
        authKind: AuthKind,
        enabledByDefault: Bool = true,
        supportsShareLink: Bool,
        scopes: [String] = [],
        authorizeEndpoint: String? = nil,
        defaultClientId: String? = nil
    ) {
        self.id = id
        self.code = code
        self.displayName = displayName
        self.defaultDestination = defaultDestination
        self.note = note
        self.authKind = authKind
        self.enabledByDefault = enabledByDefault
        self.supportsShareLink = supportsShareLink
        self.scopes = scopes
        self.authorizeEndpoint = authorizeEndpoint
        self.defaultClientId = defaultClientId
    }
}

public struct UploadEnvelope: Codable, Sendable, Equatable {
    public let correlationId: String
    public let vaultEntryId: String
    public let providerId: StorageProviderId
    public let fileName: String
    public let sha256: String
    public let byteCount: Int

    public init(
        correlationId: String,
        vaultEntryId: String,
        providerId: StorageProviderId,
        fileName: String,
        sha256: String,
        byteCount: Int
    ) {
        self.correlationId = correlationId
        self.vaultEntryId = vaultEntryId
        self.providerId = providerId
        self.fileName = fileName
        self.sha256 = sha256
        self.byteCount = byteCount
    }
}

public enum UploadStatus: String, Codable, Sendable {
    case uploaded
    case deduplicated
    case queuedOffline = "queued_offline"
}

public struct UploadReceipt: Codable, Sendable, Equatable {
    public let correlationId: String
    public let providerId: StorageProviderId
    public let fileName: String
    public let sha256: String
    public let status: UploadStatus
    public let remotePath: String
    public let timestampISO: String

    public init(
        correlationId: String,
        providerId: StorageProviderId,
        fileName: String,
        sha256: String,
        status: UploadStatus,
        remotePath: String,
        timestampISO: String
    ) {
        self.correlationId = correlationId
        self.providerId = providerId
        self.fileName = fileName
        self.sha256 = sha256
        self.status = status
        self.remotePath = remotePath
        self.timestampISO = timestampISO
    }
}

// MARK: - Hotkeys & Full Tray Menu (@ferro/hotkeys@1)

public enum HotkeyCategory: String, Codable, Sendable, CaseIterable {
    case still = "Still Capture"
    case video = "Video & Replay"
    case tools = "Tools, OCR & Pins"
    case app = "App, Vault & Pipelines"
}

public enum HotkeyPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case ferro = "ferro"
    case macosNative = "macos"
    case cleanShot = "cleanshot"
    case shareX = "sharex"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ferro: return "Ferro Default"
        case .macosNative: return "macOS Native"
        case .cleanShot: return "CleanShot"
        case .shareX: return "ShareX"
        }
    }
}

public enum HotkeyAction: String, Codable, Sendable, CaseIterable, Identifiable {
    // Still Capture (7)
    case captureRegion = "capture_region"
    case captureRegionImage = "capture_region_image"
    case captureWindow = "capture_window"
    case captureDisplay = "capture_display"
    case captureScroll = "capture_scroll"
    case repeatLastRegion = "repeat_last_region"
    case selfTimerCapture = "self_timer_capture"
    // Video & Replay (7)
    case recordVideo = "record_video"
    case recordRegionVideo = "record_region_video"
    case recordGif = "record_gif"
    case saveReplay = "save_replay"
    case pauseResumeRecord = "pause_resume_record"
    case presenterDraw = "presenter_draw"
    case toggleMic = "toggle_mic"
    // Tools, OCR & Pins (7)
    case askAiRegion = "ask_ai_region"
    case askAiReplay = "ask_ai_replay"
    case grabTextOcr = "grab_text_ocr"
    case decodeQr = "decode_qr"
    case pinClipboard = "pin_clipboard"
    case rulerColorPicker = "ruler_color_picker"
    case hideDesktopIcons = "hide_desktop_icons"
    // App, Vault & Pipelines (5)
    case openMainApp = "open_main_app"
    case openVault = "open_vault"
    case quickUploadLast = "quick_upload_last"
    case runPipelineSafeShare = "run_pipeline_safe_share"
    case openSettings = "open_settings"

    public var id: String { rawValue }

    public var category: HotkeyCategory {
        switch self {
        case .captureRegion, .captureRegionImage, .captureWindow, .captureDisplay, .captureScroll, .repeatLastRegion, .selfTimerCapture:
            return .still
        case .recordVideo, .recordRegionVideo, .recordGif, .saveReplay, .pauseResumeRecord, .presenterDraw, .toggleMic:
            return .video
        case .askAiRegion, .askAiReplay, .grabTextOcr, .decodeQr, .pinClipboard, .rulerColorPicker, .hideDesktopIcons:
            return .tools
        case .openMainApp, .openVault, .quickUploadLast, .runPipelineSafeShare, .openSettings:
            return .app
        }
    }

    public var title: String {
        switch self {
        case .captureRegion: return "Capture Region"
        case .captureRegionImage: return "Capture Region Image"
        case .captureWindow: return "Smart Window"
        case .captureDisplay: return "Fullscreen / Display"
        case .captureScroll: return "Scrolling 2D Capture"
        case .repeatLastRegion: return "Repeat Last Region"
        case .selfTimerCapture: return "Self-Timer Capture"
        case .recordVideo: return "Record Video 4K"
        case .recordRegionVideo: return "Record Region Video"
        case .recordGif: return "Record GIF / WebP"
        case .saveReplay: return "Save Rolling Replay"
        case .pauseResumeRecord: return "Pause / Resume Recording"
        case .presenterDraw: return "Presenter Draw & Laser"
        case .toggleMic: return "Toggle Microphone"
        case .askAiRegion: return "Ask AI About Region"
        case .askAiReplay: return "Ask AI About Last 30s"
        case .grabTextOcr: return "Grab Text (Offline OCR)"
        case .decodeQr: return "Decode QR / Barcode"
        case .pinClipboard: return "Pin Clipboard to Screen"
        case .rulerColorPicker: return "Ruler & Color Picker"
        case .hideDesktopIcons: return "Hide Desktop Icons"
        case .openMainApp: return "Open FerroCapture"
        case .openVault: return "Open Local Vault"
        case .quickUploadLast: return "Quick-Upload Last Capture"
        case .runPipelineSafeShare: return "Pipeline: Share Safe Capture"
        case .openSettings: return "Open Preferences"
        }
    }
}

public struct HotkeyBinding: Codable, Sendable, Identifiable, Equatable {
    public var id: String { action.rawValue }
    public let action: HotkeyAction
    public var displayString: String

    public init(action: HotkeyAction, displayString: String) {
        self.action = action
        self.displayString = displayString
    }
}

public struct PersistedHotkeyProfile: Codable, Sendable, Equatable {
    public let preset: HotkeyPreset
    public let bindings: [HotkeyBinding]

    public init(preset: HotkeyPreset, bindings: [HotkeyBinding]) {
        self.preset = preset
        self.bindings = bindings
    }
}

public struct HotkeyConflict: Codable, Sendable, Equatable {
    public let shortcut: String
    public let actions: [HotkeyAction]

    public init(shortcut: String, actions: [HotkeyAction]) {
        self.shortcut = shortcut
        self.actions = actions
    }
}

public enum HotkeyRegistrationState: Codable, Sendable, Equatable {
    case registered
    case appLocal
    case unbound
    case duplicateConflict
    case osConflict(Int32)
    case unsupportedPlatform

    public var isRegistered: Bool {
        if case .registered = self { return true }
        return false
    }

    public var isConflict: Bool {
        switch self {
        case .duplicateConflict, .osConflict: return true
        default: return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .registered: return "Active"
        case .appLocal: return "App-only"
        case .unbound: return "Not set"
        case .duplicateConflict: return "Duplicate"
        case .osConflict: return "OS conflict"
        case .unsupportedPlatform: return "Non-macOS"
        }
    }
}

public struct PipelineHotkeyConflict: Codable, Sendable, Equatable {
    public let shortcut: String
    public let pipelineIds: [String]
    public let actions: [HotkeyAction]

    public init(shortcut: String, pipelineIds: [String], actions: [HotkeyAction]) {
        self.shortcut = shortcut
        self.pipelineIds = pipelineIds
        self.actions = actions
    }
}

public struct TrayMenuItem: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let shortcut: String?
    public let statusSuffix: String?
    public let isSeparator: Bool

    public init(
        id: String,
        title: String,
        shortcut: String? = nil,
        statusSuffix: String? = nil,
        isSeparator: Bool = false
    ) {
        self.id = id
        self.title = title
        self.shortcut = shortcut
        self.statusSuffix = statusSuffix
        self.isSeparator = isSeparator
    }
}

public struct TrayMenuSection: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let heading: String
    public let items: [TrayMenuItem]

    public init(id: String, heading: String, items: [TrayMenuItem]) {
        self.id = id
        self.heading = heading
        self.items = items
    }
}

// MARK: - PII / Redaction Contracts

public enum PiiKind: String, Codable, Sendable {
    case apiKey = "api_key"
    case awsKey = "aws_key"
    case githubToken = "github_token"
    case bearerToken = "bearer_token"
    case email = "email"
    case ipv4 = "ipv4"
}

public struct PiiFinding: Codable, Sendable, Equatable {
    public let kind: PiiKind
    public let maskedPreview: String
    public let location: Int
    public let length: Int

    public init(kind: PiiKind, maskedPreview: String, location: Int, length: Int) {
        self.kind = kind
        self.maskedPreview = maskedPreview
        self.location = location
        self.length = length
    }
}

public struct PiiRedactionResult: Codable, Sendable, Equatable {
    public let findings: [PiiFinding]
    public let redactedText: String

    public init(findings: [PiiFinding], redactedText: String) {
        self.findings = findings
        self.redactedText = redactedText
    }
}

// MARK: - Local Vault & Pipelines

public struct VaultTranscriptCue: Codable, Sendable, Equatable {
    public let startSec: Double
    public let endSec: Double
    public let text: String

    public init(startSec: Double, endSec: Double, text: String) {
        self.startSec = startSec
        self.endSec = endSec
        self.text = text
    }
}

public struct VaultEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let fileName: String
    public let filePath: String?
    public let mediaType: MediaType
    public let width: Int
    public let height: Int
    public let byteCount: Int
    public let appName: String
    public var ocrText: String
    public var providerId: StorageProviderId
    public var uploadStatus: String
    public var tags: [String]
    public let createdAtISO: String
    public var displayTitle: String?
    public var notes: String
    public var isKept: Bool
    public var sessionName: String?
    public var revision: Int
    public var transcript: [VaultTranscriptCue]
    public var durationSec: Double?
    public var shareLink: String?
    public var isLinked: Bool
    public var windowTitle: String

    public var title: String { displayTitle ?? fileName }

    public var hasVerifiedUpload: Bool {
        providerId != .local && uploadStatus.caseInsensitiveCompare("Uploaded") == .orderedSame
    }

    var searchableText: String {
        ([displayTitle ?? "", notes, sessionName ?? "", ocrText] + transcript.map(\.text)).joined(separator: "\n")
    }

    public init(
        id: String,
        fileName: String,
        filePath: String? = nil,
        mediaType: MediaType,
        width: Int,
        height: Int,
        byteCount: Int,
        appName: String,
        ocrText: String,
        providerId: StorageProviderId,
        uploadStatus: String = "Local Only",
        tags: [String] = [],
        createdAtISO: String,
        displayTitle: String? = nil,
        notes: String = "",
        isKept: Bool = false,
        sessionName: String? = nil,
        revision: Int = 1,
        transcript: [VaultTranscriptCue] = [],
        durationSec: Double? = nil,
        shareLink: String? = nil,
        isLinked: Bool = false,
        windowTitle: String = ""
    ) {
        self.id = id
        self.fileName = fileName
        self.filePath = filePath
        self.mediaType = mediaType
        self.width = width
        self.height = height
        self.byteCount = byteCount
        self.appName = appName
        self.ocrText = ocrText
        self.providerId = providerId
        self.uploadStatus = uploadStatus
        self.tags = tags
        self.createdAtISO = createdAtISO
        self.displayTitle = displayTitle
        self.notes = notes
        self.isKept = isKept
        self.sessionName = sessionName
        self.revision = revision
        self.transcript = transcript
        self.durationSec = durationSec
        self.shareLink = shareLink
        self.isLinked = isLinked
        self.windowTitle = windowTitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            fileName: try c.decode(String.self, forKey: .fileName),
            filePath: try c.decodeIfPresent(String.self, forKey: .filePath),
            mediaType: try c.decode(MediaType.self, forKey: .mediaType),
            width: try c.decode(Int.self, forKey: .width),
            height: try c.decode(Int.self, forKey: .height),
            byteCount: try c.decode(Int.self, forKey: .byteCount),
            appName: try c.decode(String.self, forKey: .appName),
            ocrText: try c.decode(String.self, forKey: .ocrText),
            providerId: try c.decode(StorageProviderId.self, forKey: .providerId),
            uploadStatus: try c.decode(String.self, forKey: .uploadStatus),
            tags: try c.decode([String].self, forKey: .tags),
            createdAtISO: try c.decode(String.self, forKey: .createdAtISO),
            displayTitle: try c.decodeIfPresent(String.self, forKey: .displayTitle),
            notes: try c.decodeIfPresent(String.self, forKey: .notes) ?? "",
            isKept: try c.decodeIfPresent(Bool.self, forKey: .isKept) ?? false,
            sessionName: try c.decodeIfPresent(String.self, forKey: .sessionName),
            revision: try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1,
            transcript: try c.decodeIfPresent([VaultTranscriptCue].self, forKey: .transcript) ?? [],
            durationSec: try c.decodeIfPresent(Double.self, forKey: .durationSec),
            shareLink: try c.decodeIfPresent(String.self, forKey: .shareLink),
            isLinked: try c.decodeIfPresent(Bool.self, forKey: .isLinked) ?? false,
            windowTitle: try c.decodeIfPresent(String.self, forKey: .windowTitle) ?? ""
        )
    }
}

public struct PipelineDefinition: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let enabled: Bool
    public let steps: [String]
    public let shortcut: String
    public let destinationProviderId: String?

    public init(
        id: String,
        name: String,
        enabled: Bool,
        steps: [String],
        shortcut: String,
        destinationProviderId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.steps = steps
        self.shortcut = shortcut
        self.destinationProviderId = destinationProviderId
    }

    public static let defaultPipelines: [PipelineDefinition] = [
        PipelineDefinition(
            id: "share-safe-capture",
            name: "Share Safe Capture",
            enabled: true,
            steps: ["Capture Region", "Auto-Redact Secrets", "Save Local Vault", "Upload to OneDrive", "Copy Share Link"],
            shortcut: "⇧⌘1",
            destinationProviderId: StorageProviderId.oneDrive.rawValue
        ),
        PipelineDefinition(
            id: "quick-ocr-clipboard",
            name: "Quick OCR to Clipboard",
            enabled: true,
            steps: ["Capture Region", "Offline Vision OCR", "Copy Text"],
            shortcut: "⇧⌘2",
            destinationProviderId: nil
        ),
    ]
}

// MARK: - Process-Level Harness Safety Policy & Audit Log

public struct McpPolicyConfig: Codable, Sendable, Equatable {
    public var autoRedactPii: Bool
    public var pulseTrayOnActivity: Bool
    public var allowUpload: Bool
    public var allowAv: Bool

    public init(
        autoRedactPii: Bool = true,
        pulseTrayOnActivity: Bool = true,
        allowUpload: Bool = false,
        allowAv: Bool = false
    ) {
        self.autoRedactPii = autoRedactPii
        self.pulseTrayOnActivity = pulseTrayOnActivity
        self.allowUpload = allowUpload
        self.allowAv = allowAv
    }
}

public struct AuditLogEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let timeLabel: String
    public let harness: String
    public let tool: String
    public let target: String
    public let status: String
    public let isWarning: Bool

    public init(
        id: String = UUID().uuidString,
        timeLabel: String,
        harness: String,
        tool: String,
        target: String,
        status: String,
        isWarning: Bool = false
    ) {
        self.id = id
        self.timeLabel = timeLabel
        self.harness = harness
        self.tool = tool
        self.target = target
        self.status = status
        self.isWarning = isWarning
    }
}
