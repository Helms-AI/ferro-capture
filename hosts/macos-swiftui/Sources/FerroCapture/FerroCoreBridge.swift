import AppKit
import AVFoundation
import CoreGraphics
import FerroCaptureAcp
import FerroCaptureKit
import Foundation
import Observation
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Isolated Streaming Draft (Prevents Full-Shell Re-Diffing at 40 Hz)

@Observable
@MainActor
final class AiStreamingDraft {
    var isActive: Bool = false
    var visibleText: String = ""
    var proposals: [FerroCaptureProposal] = []
    var traceLabel: String = "Offline deterministic engine ready"
}

// MARK: - Studio Tool Enum

enum StudioTool: String, CaseIterable, Identifiable {
    case select
    case arrow
    case step
    case rect
    case text
    case redact
    case spotlight
    case crop
    case pin

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .step: return "1.circle"
        case .rect: return "rectangle"
        case .text: return "textformat"
        case .redact: return "checkerboard.rectangle"
        case .spotlight: return "scope"
        case .crop: return "crop"
        case .pin: return "pin"
        }
    }

    var label: String {
        switch self {
        case .select: return "Select"
        case .arrow: return "Arrow"
        case .step: return "Step"
        case .rect: return "Rectangle"
        case .text: return "Text"
        case .redact: return "Redact"
        case .spotlight: return "Spotlight"
        case .crop: return "Crop"
        case .pin: return "Pin"
        }
    }
}

// MARK: - App State & Pure-Ferro MVU Core Bridge (`ferro-capture-core`)

@Observable
@MainActor
final class FerroCaptureAppModel {
    var activeScreen: String = "capture_hub"
    var theme: UiThemeStyle = UiThemeStyle(from: .resolve("ferro")) {
        didSet { persistSettingsIfReady() }
    }
    var statusNotice: String = ""

    // Settings Persistence Store (`<stateDir>/settings.json`)
    let settingsStore: AppSettingsStore
    private var isSettingsReady: Bool = false

    // Hardware & Capture Readiness
    var systemAudioOn: Bool = true { didSet { persistSettingsIfReady() } }
    var micOn: Bool = true { didSet { persistSettingsIfReady() } }
    var webcamMode: String = "Off" {
        didSet {
            guard webcamMode != oldValue else { return }
            syncWebcamBubble()
        }
    }
    var replaySeconds: Int = 60 { didSet { persistSettingsIfReady() } }
    var countdownSeconds: Int = 3 { didSet { persistSettingsIfReady() } }
    var hideDesktopIcons: Bool = true { didSet { persistSettingsIfReady() } }
    var isRecording: Bool = false
    var recordingElapsedSec: Double = 0
    private var recordingTimerTask: Task<Void, Never>?

    // Capture & Audio Defaults
    var defaultImageFormat: String = "PNG" { didSet { persistSettingsIfReady() } }
    var defaultRetinaScale: String = "2×" { didSet { persistSettingsIfReady() } }
    var includeWindowShadow: Bool = true { didSet { persistSettingsIfReady() } }
    var autoCopyToClipboard: Bool = true { didSet { persistSettingsIfReady() } }
    var filenameTemplate: String = "{date}_{time}_{app}.{ext}" { didSet { persistSettingsIfReady() } }
    var videoCodec: String = "H.264 Hardware" { didSet { persistSettingsIfReady() } }
    var videoFps: String = "60 fps" { didSet { persistSettingsIfReady() } }
    var separateAudioTracks: Bool = true { didSet { persistSettingsIfReady() } }

    // Hotkeys & Tray
    var launchAtLogin: Bool = true { didSet { persistSettingsIfReady() } }
    var keepInTray: Bool = true { didSet { persistSettingsIfReady() } }
    var showTrayShortcuts: Bool = true { didSet { persistSettingsIfReady() } }
    var hotkeys: HotkeyRegistry = HotkeyRegistry(preset: .ferro)
    var hotkeySearchQuery: String = ""
    var recordingHotkeyAction: HotkeyAction?

    // Vault, Storage & Pipelines
    var vault: LocalVaultStore?
    var vaultEntries: [VaultEntry] = []
    var vaultQuery: String = ""
    var vaultTypeFilter: String = "All types"
    var vaultProviderFilter: String = "All providers"
    var pendingUploadsCount: Int = 0
    var defaultProvider: StorageProviderId = .oneDrive { didSet { persistSettingsIfReady() } }
    var storageOverrideProvider: StorageProviderId = .googleDrive
    var connectedProviders: Set<StorageProviderId> = [.local, .icloud]
    var customClientIdOverride: String = ""
    var customClientSecretOverride: String = ""
    var hasStoredCustomClientSecret: Bool = false
    var pipelines: [PipelineDefinition] = PipelineDefinition.defaultPipelines
    let providers: [StorageProviderDescriptor] = StorageProviderCatalog.defaultProviders(isAppleOS: true)

    // Live Storage Orchestrator & Keychain
    let secretStore = KeychainSecretStore()
    let connectionStore: ProviderConnectionStore
    let oauthOrchestrator: OAuthPkceOrchestrator
    let uploadService: StorageUploadService
    var localVaultPath: String { didSet { persistSettingsIfReady() } }
    var configuringProviderId: StorageProviderId?
    var managingProviderId: StorageProviderId?
    var providerEndpointInput: String = ""
    var providerBucketOrFolderInput: String = ""
    var providerRegionInput: String = "us-east-1"
    var providerCdnInput: String = ""
    var providerIdentityInput: String = ""
    var providerSecretInput: String = ""
    var isTestingProvider: Bool = false
    var isSigningInProvider: StorageProviderId?

    var localVaultPathDisplay: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if localVaultPath.hasPrefix(home) {
            return "~" + localVaultPath.dropFirst(home.count)
        }
        return localVaultPath
    }

    // AI Studio (`FerroCaptureAcp`)
    var aiProposeMode: Bool = true { didSet { persistSettingsIfReady() } }
    var aiOfflineOnly: Bool = true { didSet { persistSettingsIfReady() } }
    var aiPrompt: String = ""
    var aiProviderLabel: String = "Offline Vision & Regex"
    var probedAiProviders: [AcpProbedProvider] = []
    var lastAiUserPrompt: String = ""
    var aiReasoningSummary: String = "Reasoning (local)   ✓ redact_scan_pii   ✓ studio_sanitize_demo   ✓ video_generate_sop"
    var aiSummaryText: String = "Select a starter action below or ask a question about the active capture. Review approval-gated proposals before applying."
    var demoSanitizerApplied: Bool = false
    let aiDraft = AiStreamingDraft()
    private var activeAiTask: Task<Void, Never>?
    private var activeAiRunId: UUID?

    var selectedAiProvider: AcpProbedProvider? {
        if let exact = probedAiProviders.first(where: { $0.effectiveDisplayName == aiProviderLabel }) {
            return exact
        }
        return probedAiProviders.first(where: { $0.isAvailable && $0.descriptor.transport == .localDeterministic })
    }

    var aiComposerFooterNote: String {
        AiComposerPolicy.footerNote(offlineOnly: aiOfflineOnly, provider: selectedAiProvider)
    }

    var availableAiProviderLabels: [String] {
        if probedAiProviders.isEmpty {
            return ["Offline Vision & Regex"]
        }
        let available = probedAiProviders.filter(\.isAvailable).map(\.effectiveDisplayName)
        return available.isEmpty ? ["Offline Vision & Regex"] : available
    }

    var attachedAiContextLabels: [String] {
        var labels: [String] = []
        if let path = activeStudioImagePath {
            labels.append((path as NSString).lastPathComponent)
        }
        if let vurl = activeVideoURL {
            labels.append(vurl.lastPathComponent)
        }
        if labels.isEmpty, let latest = vaultEntries.first {
            labels.append(latest.fileName)
        }
        let ocrLen = vaultEntries.first?.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
        if ocrLen > 0 {
            labels.append("OCR (\(ocrLen) chars)")
        }
        if !sampledColorSummary.isEmpty {
            labels.append(sampledColorSummary)
        }
        if labels.isEmpty {
            labels.append("No capture attached")
        }
        return Array(labels.prefix(3))
    }

    // Dynamic MCP Tool Count (resolved from `ferro-capture help --json`)
    var mcpToolCount: Int = 35

    // Process-Level MCP Safety Gates & Persisted JSONL Audit Log
    var selectedPluginHarness: String = "Antigravity"
    var mcpPolicy: McpPolicyConfig = McpPolicyConfig()
    var auditLog: [AuditLogEntry] = FerroCaptureAppModel.seedAuditEntries

    private static let seedAuditEntries: [AuditLogEntry] = [
        AuditLogEntry(timeLabel: "12:14:08", harness: "Antigravity", tool: "capture_region", target: "x:276,y:90 · 920×540 (2 PII masked)", status: "Allowed"),
        AuditLogEntry(timeLabel: "12:12:41", harness: "Claude Code", tool: "ocr_extract", target: "xcode_build_error.png", status: "Allowed"),
        AuditLogEntry(timeLabel: "12:09:15", harness: "Codex", tool: "storage_upload", target: "demo_clip.mp4 → OneDrive", status: "Blocked (policy)", isWarning: true),
        AuditLogEntry(timeLabel: "12:04:53", harness: "CLI", tool: "help --llms", target: "1.4 KB cheat sheet", status: "OK"),
    ]

    // Video Studio & Live Privacy
    var videoAutoZoom: Bool = true { didSet { persistSettingsIfReady() } }
    var videoMotionBlur: Bool = true { didSet { persistSettingsIfReady() } }
    var videoClickRipples: Bool = false { didSet { persistSettingsIfReady() } }
    var videoCursorSmoothing: Double = 0.78 { didSet { persistSettingsIfReady() } }
    var videoPlaybackSpeed: String = "1.0×"
    var videoIsPlaying: Bool = false
    var videoPlayheadFraction: Double = 0.36
    var videoWebcamLayout: String = "Circle · Bottom Right" {
        didSet {
            persistSettingsIfReady()
            guard isSettingsReady, videoWebcamLayout != oldValue else { return }
            syncWebcamLayoutIfActive()
        }
    }
    var videoExportFormat: String = "MP4 · H.264 Hardware" { didSet { persistSettingsIfReady() } }
    var videoSizeTarget: String = "GitHub ≤ 10 MB" { didSet { persistSettingsIfReady() } }
    var videoZoomKeyframes: [String] = ["1.4×", "1.6× Click", "1.5×"]
    var videoReframeSummary: String = ""
    var videoReframeCropNormalized: CGRect?
    var activeVideoURL: URL?
    var videoWaveformPeaks: [Float] = []
    var clipTimeline = ClipTimeline(sourceDurationSec: 96.0, initialLabel: "Walkthrough")
    var livePrivacyRules: [LivePrivacyRule] = LivePrivacyEngine.defaultRules
    var pendingPipelineProposal: PipelineDefinition?
    let cursorTelemetry = CursorTelemetryLog()
    let recorder = ScreenRecorderCoordinator()
    private var scrollSession: ScrollStitchSession?
    private var scrollTargetRect: CGRect?
    private var scrollAutoTask: Task<Void, Never>?
    private var isScrollAutoRunning: Bool = false

    // Image Studio & Overlays
    var activeStudioImagePath: String?
    var selectedAnnotationId: String?
    var studioCropNormalized: CGRect?
    var activeStudioTool: StudioTool = .arrow
    var studioDropShadow: Double = 65 {
        didSet {
            beautifier.dropShadow = min(1.0, max(0.0, studioDropShadow / 100.0))
        }
    }
    var studioAspectRatio: String = "16 : 9 · Landscape" {
        didSet {
            beautifier.aspectRatio = StudioAspectRatio.from(displayLabel: studioAspectRatio)
        }
    }
    var studioExportFormat: String = "PNG"
    var studioExportScale: String = "2×"
    var studioZoomPercent: Int = 100
    var studioAnnotations: [VectorAnnotation] = [
        VectorAnnotation(kind: .stepBadge, x: 0.04, y: 0.08, width: 0.05, height: 0.08, text: "1"),
        VectorAnnotation(kind: .stepBadge, x: 0.44, y: 0.39, width: 0.05, height: 0.08, text: "2"),
        VectorAnnotation(kind: .blurRedact, x: 0.50, y: 0.39, width: 0.38, height: 0.09),
        VectorAnnotation(kind: .stepBadge, x: 0.89, y: 0.72, width: 0.05, height: 0.08, text: "3"),
    ]
    private var undoStack: [[VectorAnnotation]] = []
    private var redoStack: [[VectorAnnotation]] = []
    var beautifier = BeautifierConfig()
    var lastExportSummary: String = ""
    var oauthStatusMessage: String = ""
    var sampledColorSummary: String = ""
    let overlays = OverlayWindowManager()

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // Pure-Ferro stdio NDJSON subprocess (`ferro-capture-core`)
    private var coreProcess: Process?
    private var coreStdin: FileHandle?
    private var coreStdout: FileHandle?

    var onTrayStateChanged: (@MainActor () -> Void)?

    var activePillar: String {
        switch activeScreen {
        case "capture_hub": return "capture"
        case "studio_image", "studio_video": return "studio"
        case "vault": return "vault"
        case "pipelines": return "pipelines"
        case "ai_studio": return "ai"
        default: return "settings"
        }
    }

    init() {
        let defaultStateDir = StorageProviderCatalog.defaultStateDirectory()
        let appSettingsStore = AppSettingsStore(stateDirectory: defaultStateDir)
        self.settingsStore = appSettingsStore
        let saved = appSettingsStore.load()

        let store: LocalVaultStore?
        if let customPath = saved.localVaultPath, !customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store = (try? LocalVaultStore(rootDirectory: URL(fileURLWithPath: customPath))) ?? (try? LocalVaultStore())
        } else {
            store = try? LocalVaultStore()
        }
        self.vault = store
        let stateDir = store?.rootDirectory ?? defaultStateDir
        self.localVaultPath = stateDir.path
        self.vaultEntries = store?.allEntries() ?? []

        let connStore = ProviderConnectionStore(stateDirectory: stateDir)
        self.connectionStore = connStore
        let orch = OAuthPkceOrchestrator(secretStore: secretStore, connectionStore: connStore)
        self.oauthOrchestrator = orch
        self.uploadService = StorageUploadService(orchestrator: orch, stateDirectory: stateDir)
        self.connectedProviders = orch.connectedProviderIds()
        self.pendingUploadsCount = uploadService.queuedCount()
        self.customClientIdOverride = orch.readCustomOAuthClientId(for: self.storageOverrideProvider) ?? ""
        self.hasStoredCustomClientSecret = orch.readCustomOAuthClientSecret(for: self.storageOverrideProvider) != nil

        self.launchAtLogin = saved.launchAtLogin
        self.keepInTray = saved.keepInTray
        self.showTrayShortcuts = saved.showTrayShortcuts
        self.defaultImageFormat = saved.defaultImageFormat
        self.defaultRetinaScale = saved.defaultRetinaScale
        self.includeWindowShadow = saved.includeWindowShadow
        self.autoCopyToClipboard = saved.autoCopyToClipboard
        self.filenameTemplate = saved.filenameTemplate
        self.videoCodec = saved.videoCodec
        self.videoFps = saved.videoFps
        self.separateAudioTracks = saved.separateAudioTracks
        self.systemAudioOn = saved.systemAudioOn
        self.micOn = saved.micOn
        self.replaySeconds = saved.replaySeconds
        self.countdownSeconds = saved.countdownSeconds
        self.hideDesktopIcons = saved.hideDesktopIcons
        self.theme = UiThemeStyle(from: .resolve(saved.themeId))
        if let pid = StorageProviderId(rawValue: saved.defaultProviderId) {
            self.defaultProvider = pid
        }
        self.aiOfflineOnly = saved.aiOfflineOnly
        self.aiProposeMode = saved.aiProposeMode
        self.videoAutoZoom = saved.videoAutoZoom
        self.videoMotionBlur = saved.videoMotionBlur
        self.videoClickRipples = saved.videoClickRipples
        self.videoCursorSmoothing = saved.videoCursorSmoothing
        self.videoWebcamLayout = saved.videoWebcamLayout
        self.videoExportFormat = saved.videoExportFormat
        self.videoSizeTarget = saved.videoSizeTarget
        self.beautifier.dropShadow = min(1.0, max(0.0, self.studioDropShadow / 100.0))
        self.beautifier.aspectRatio = StudioAspectRatio.from(displayLabel: self.studioAspectRatio)
        self.isSettingsReady = true

        loadPersistedPolicy(from: stateDir)
        loadPersistedHotkeys(from: stateDir)
        loadPersistedPipelines(from: stateDir)
        GlobalHotkeyManager.shared.register(registry: hotkeys)
        reloadAuditLog()
        bootCoreBridge()

        Task {
            let probed = await AcpCatalog.probeAllConcurrently()
            probedAiProviders = probed
            if let ollama = probed.first(where: { $0.descriptor.transport == .ollamaHttp && $0.isAvailable }) {
                aiProviderLabel = ollama.effectiveDisplayName
            } else if let firstAvail = probed.first(where: { $0.isAvailable }) {
                aiProviderLabel = firstAvail.effectiveDisplayName
            }
        }
        Task { @MainActor [weak self] in
            let count = await Task.detached(priority: .utility) {
                FerroCaptureAppModel.resolveCliMcpToolCount()
            }.value
            if let count {
                self?.mcpToolCount = count
            }
        }
    }

    func syncWebcamBubble() {
        if webcamMode == "Off" || webcamMode.isEmpty {
            overlays.dismissWebcamBubble()
        } else {
            overlays.showWebcamBubble(shape: webcamMode, theme: theme)
        }
    }

    private func syncWebcamLayoutIfActive() {
        guard webcamMode != "Off", !webcamMode.isEmpty else { return }
        let lower = videoWebcamLayout.lowercased()
        if lower.contains("hidden") {
            webcamMode = "Off"
        } else if lower.contains("rounded"), webcamMode != "Rounded" {
            webcamMode = "Rounded"
        } else if lower.contains("circle"), webcamMode != "Circle" {
            webcamMode = "Circle"
        }
    }

    func openPresenterOverlay() {
        overlays.showPresenterOverlay(theme: theme) { [weak self] in
            self?.statusNotice = "Presenter overlay closed"
        }
        statusNotice = "Presenter draw & laser active (C clear · Esc exit)"
    }

    func openPixelRulerOverlay() {
        overlays.showPixelRulerOverlay(
            theme: theme,
            onCopyColor: { [weak self] formats in
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(formats.hex, forType: .string)
                self?.sampledColorSummary = "\(formats.hex) · \(formats.oklch)"
                self?.statusNotice = "Copied \(formats.hex) (\(formats.oklch))"
            },
            onDismiss: { [weak self] in
                self?.statusNotice = "Pixel ruler closed"
            }
        )
    }

    private func loadWaveformPeaks(for url: URL) {
        Task { [weak self] in
            let peaks = await AudioWaveformExtractor.extractPeaks(from: url, bucketCount: 96)
            await MainActor.run {
                guard let self, self.activeVideoURL == url else { return }
                self.videoWaveformPeaks = peaks
            }
        }
    }

    private nonisolated static func resolveCliMcpToolCount() -> Int? {
        var candidates: [String] = []
        if let res = Bundle.main.resourceURL?.appendingPathComponent("ferro-capture").path {
            candidates.append(res)
        }
        let cwd = FileManager.default.currentDirectoryPath
        candidates.append(cwd + "/plugin/runtime/ferro-capture-macos-arm64")
        candidates.append(cwd + "/plugin/runtime/ferro-capture")
        candidates.append("/opt/homebrew/bin/ferro-capture")
        candidates.append("/usr/local/bin/ferro-capture")
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let proc = Process()
        let out = Pipe()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["help", "--json"]
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            struct HelpCountDTO: Decodable {
                struct Cmd: Decodable { let command: String }
                let commands: [Cmd]
            }
            return (try? JSONDecoder().decode(HelpCountDTO.self, from: data))?.commands.count
        } catch {
            return nil
        }
    }

    func navigate(_ screen: String) {
        activeScreen = screen
        if screen == "settings_mcp" {
            reloadAuditLog()
        }
        sendCoreCommand(#"{"op":"nav","screen":"\#(screen)"}"#)
    }

    func currentAppSettings() -> AppSettings {
        AppSettings(
            launchAtLogin: launchAtLogin,
            keepInTray: keepInTray,
            showTrayShortcuts: showTrayShortcuts,
            defaultImageFormat: defaultImageFormat,
            defaultRetinaScale: defaultRetinaScale,
            includeWindowShadow: includeWindowShadow,
            autoCopyToClipboard: autoCopyToClipboard,
            filenameTemplate: filenameTemplate,
            videoCodec: videoCodec,
            videoFps: videoFps,
            separateAudioTracks: separateAudioTracks,
            systemAudioOn: systemAudioOn,
            micOn: micOn,
            replaySeconds: replaySeconds,
            countdownSeconds: countdownSeconds,
            hideDesktopIcons: hideDesktopIcons,
            themeId: theme.id,
            defaultProviderId: defaultProvider.rawValue,
            localVaultPath: localVaultPath,
            aiOfflineOnly: aiOfflineOnly,
            aiProposeMode: aiProposeMode,
            videoAutoZoom: videoAutoZoom,
            videoMotionBlur: videoMotionBlur,
            videoClickRipples: videoClickRipples,
            videoCursorSmoothing: videoCursorSmoothing,
            videoWebcamLayout: videoWebcamLayout,
            videoExportFormat: videoExportFormat,
            videoSizeTarget: videoSizeTarget
        )
    }

    private func persistSettingsIfReady() {
        guard isSettingsReady else { return }
        try? settingsStore.save(currentAppSettings())
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
                launchAtLogin = true
                statusNotice = "Launch at login enabled"
            } else {
                try service.unregister()
                launchAtLogin = false
                statusNotice = "Launch at login disabled"
            }
        } catch {
            let isDevBundle = !Bundle.main.bundleURL.path.hasPrefix("/Applications/")
            let hint = isDevBundle ? " (move FerroCapture.app to /Applications to enable login items)" : ""
            launchAtLogin = service.status == .enabled
            statusNotice = "Launch at login unavailable: \(error.localizedDescription)\(hint)"
        }
        persistSettingsIfReady()
    }

    private func copyCaptureToClipboard(url: URL, data: Data, fileExtension: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if fileExtension == "png" {
            pb.setData(data, forType: .png)
        } else if let img = NSImage(contentsOf: url) {
            pb.writeObjects([img])
        } else {
            pb.setData(data, forType: .png)
        }
    }

    func setTheme(_ themeId: String) {
        theme = UiThemeStyle(from: .resolve(themeId))
        sendCoreCommand(#"{"op":"theme","theme_id":"\#(themeId)"}"#)
    }

    // MARK: - Capture & Overlays

    func runWithCountdown(
        seconds: Int? = nil,
        label: String = "Capture",
        action: @escaping @MainActor () -> Void
    ) {
        let delay = seconds ?? countdownSeconds
        guard delay > 0 else {
            overlays.dismissCountdownOverlay()
            action()
            return
        }
        statusNotice = "\(label) in \(delay)s (Esc to cancel)"
        overlays.showCountdownOverlay(
            seconds: delay,
            theme: theme,
            onComplete: { [weak self] in
                guard self != nil else { return }
                action()
            },
            onCancel: { [weak self] in
                self?.statusNotice = "\(label) cancelled"
            }
        )
    }

    func triggerCapture(mode: String, skipCountdown: Bool = false) {
        if mode == "region" {
            openInteractiveRegionCapture()
            return
        }
        if !skipCountdown && CountdownState.shouldDelayCapture(mode: mode, countdownSeconds: countdownSeconds) {
            let label = mode == "window" ? "Window capture" : "Display capture"
            runWithCountdown(seconds: countdownSeconds, label: label) { [weak self] in
                self?.performCapture(mode: mode)
            }
            return
        }
        performCapture(mode: mode)
    }

    private func performCapture(mode: String) {
        guard let vault else { return }
        statusNotice = "Capturing \(mode)…"
        let template = filenameTemplate
        let formatLabel = defaultImageFormat
        let scaleLabel = defaultRetinaScale
        let includeShadow = includeWindowShadow
        let autoCopy = autoCopyToClipboard
        let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0
        let tempURL = vault.rootDirectory.appendingPathComponent(".ferro-capture-\(UUID().uuidString).png")
        Task { @MainActor [weak self] in
            struct CaptureResult: Sendable {
                let entry: VaultEntry
                let refreshed: [VaultEntry]
                let finalized: FinalizedCapture
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) { () throws -> CaptureResult in
                    try CaptureEngine.runScreenCapture(
                        outputURL: tempURL,
                        mode: mode,
                        includeWindowShadow: includeShadow
                    )
                    let finalized = try CaptureDefaultsProcessor.finalizeCapture(
                        tempPNGURL: tempURL,
                        targetDirectory: vault.rootDirectory,
                        filenameTemplate: template,
                        appSlug: mode,
                        formatLabel: formatLabel,
                        retinaScaleLabel: scaleLabel,
                        sourceBackingScale: backingScale
                    )
                    let ocr = (try? CaptureEngine.extractText(fromImageURL: finalized.finalURL)) ?? ""
                    let clean = PiiScanner.scan(text: ocr).redactedText
                    let entry = try vault.recordEntry(
                        fileName: finalized.finalURL.lastPathComponent,
                        filePath: finalized.finalURL.path,
                        mediaType: .image,
                        width: finalized.width,
                        height: finalized.height,
                        byteCount: finalized.data.count,
                        appName: "FerroCapture",
                        ocrText: clean,
                        providerId: .local
                    )
                    let refreshed = vault.allEntries()
                    return CaptureResult(entry: entry, refreshed: refreshed, finalized: finalized)
                }.value
                guard let self else { return }
                self.vaultEntries = result.refreshed
                self.activeStudioImagePath = result.entry.filePath
                if autoCopy {
                    self.copyCaptureToClipboard(
                        url: result.finalized.finalURL,
                        data: result.finalized.data,
                        fileExtension: result.finalized.fileExtension
                    )
                }
                let fallbackNote = result.finalized.isFallback ? " (encoded as .\(result.finalized.fileExtension))" : ""
                self.statusNotice = "Saved \(result.finalized.finalURL.lastPathComponent) (\(CaptureEngine.formatByteCount(result.finalized.data.count)))\(fallbackNote)"
                self.presentQuickShelf(for: result.entry)
                self.onTrayStateChanged?()
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                self?.statusNotice = error.localizedDescription
            }
        }
    }

    func openInteractiveRegionCapture() {
        Task { [weak self] in
            let snapshot = try? await CaptureEngine.captureDisplaySnapshot()
            await MainActor.run {
                guard let self else { return }
                self.overlays.showRegionCaptureOverlay(theme: self.theme, screenSnapshot: snapshot) { [weak self] action in
                    self?.handleRegionOverlayAction(action)
                }
            }
        }
    }

    func triggerDirectOcrCapture() {
        Task { [weak self] in
            let snapshot = try? await CaptureEngine.captureDisplaySnapshot()
            await MainActor.run {
                guard let self else { return }
                self.overlays.showRegionCaptureOverlay(theme: self.theme, screenSnapshot: snapshot) { [weak self] action in
                    switch action {
                    case .ocr(let rect), .capture(let rect):
                        self?.captureRegionRect(rect, runOcr: true, pinResult: false)
                    case .cancel:
                        self?.statusNotice = "OCR capture cancelled"
                    default:
                        self?.handleRegionOverlayAction(action)
                    }
                }
            }
        }
    }

    private func handleRegionOverlayAction(_ action: RegionOverlayAction) {
        switch action {
        case .cancel:
            statusNotice = "Region capture cancelled"
        case .colorCopied(let formatted, let formats):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(formatted, forType: .string)
            sampledColorSummary = "\(formats.hex) · \(formats.oklch)"
            statusNotice = "Copied \(formatted)"
        case .capture(let rect):
            captureRegionRect(rect, runOcr: false, pinResult: false)
        case .ocr(let rect):
            captureRegionRect(rect, runOcr: true, pinResult: false)
        case .pin(let rect):
            captureRegionRect(rect, runOcr: true, pinResult: true)
        case .record(let rect):
            startRecordingTarget(.region(rect, displayID: nil))
        case .gif(let rect):
            captureRegionGif(rect: rect)
        case .scrolling(let rect):
            startScrollingCapture(rect: rect)
        }
    }

    private func captureRegionRect(_ rect: CGRect, runOcr: Bool, pinResult: Bool) {
        guard let vault else { return }
        let template = filenameTemplate
        let formatLabel = defaultImageFormat
        let scaleLabel = defaultRetinaScale
        let includeShadow = includeWindowShadow
        let autoCopy = autoCopyToClipboard
        let backingScale = NSScreen.main?.backingScaleFactor ?? 2.0
        let tempURL = vault.rootDirectory.appendingPathComponent(".ferro-region-\(UUID().uuidString).png")
        Task { @MainActor [weak self] in
            struct RegionCaptureResult: Sendable {
                let entry: VaultEntry
                let refreshed: [VaultEntry]
                let finalized: FinalizedCapture
                let qr: [String]
                let clean: String
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) { () throws -> RegionCaptureResult in
                    try CaptureEngine.captureRegionToFile(
                        rect: rect,
                        outputURL: tempURL,
                        includeWindowShadow: includeShadow
                    )
                    let finalized = try CaptureDefaultsProcessor.finalizeCapture(
                        tempPNGURL: tempURL,
                        targetDirectory: vault.rootDirectory,
                        filenameTemplate: template,
                        appSlug: "region",
                        formatLabel: formatLabel,
                        retinaScaleLabel: scaleLabel,
                        sourceBackingScale: backingScale
                    )
                    let ocr = (try? CaptureEngine.extractText(fromImageURL: finalized.finalURL)) ?? ""
                    let qr = (try? CaptureEngine.decodeQrCodes(fromImageURL: finalized.finalURL)) ?? []
                    let combinedText = qr.isEmpty ? ocr : (ocr + "\nQR: " + qr.joined(separator: " | "))
                    let clean = PiiScanner.scan(text: combinedText).redactedText
                    let entry = try vault.recordEntry(
                        fileName: finalized.finalURL.lastPathComponent,
                        filePath: finalized.finalURL.path,
                        mediaType: runOcr && !pinResult ? .ocr : .image,
                        width: finalized.width,
                        height: finalized.height,
                        byteCount: finalized.data.count,
                        appName: "FerroCapture",
                        ocrText: clean,
                        providerId: .local
                    )
                    let refreshed = vault.allEntries()
                    return RegionCaptureResult(entry: entry, refreshed: refreshed, finalized: finalized, qr: qr, clean: clean)
                }.value
                guard let self else { return }
                self.vaultEntries = result.refreshed
                self.activeStudioImagePath = result.entry.filePath
                let outURL = result.finalized.finalURL
                if runOcr && !result.clean.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(result.clean, forType: .string)
                    self.statusNotice = result.qr.isEmpty
                        ? "Copied OCR text from \(outURL.lastPathComponent)"
                        : "Decoded QR & copied text from \(outURL.lastPathComponent)"
                } else if runOcr && !pinResult {
                    self.statusNotice = "No text or QR code detected in \(outURL.lastPathComponent)"
                } else {
                    if autoCopy {
                        self.copyCaptureToClipboard(
                            url: outURL,
                            data: result.finalized.data,
                            fileExtension: result.finalized.fileExtension
                        )
                    }
                    let fallbackNote = result.finalized.isFallback ? " (encoded as .\(result.finalized.fileExtension))" : ""
                    self.statusNotice = "Saved \(outURL.lastPathComponent) (\(CaptureEngine.formatByteCount(result.finalized.data.count)))\(fallbackNote)"
                }
                if pinResult {
                    self.overlays.showPinWindow(
                        title: result.entry.fileName,
                        ocrText: result.clean.isEmpty ? "Pinned capture \(result.entry.fileName)" : result.clean,
                        theme: self.theme,
                        image: NSImage(contentsOf: outURL)
                    )
                } else {
                    self.presentQuickShelf(for: result.entry)
                }
                self.onTrayStateChanged?()
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                self?.statusNotice = error.localizedDescription
            }
        }
    }

    private func presentQuickShelf(for entry: VaultEntry) {
        let fileURL = entry.filePath.map { URL(fileURLWithPath: $0) }
        overlays.showQuickShelf(
            fileURL: fileURL,
            thumbnail: fileURL.flatMap { NSImage(contentsOf: $0) },
            fileName: entry.fileName,
            mediaTag: entry.mediaType.rawValue.uppercased(),
            byteCount: entry.byteCount,
            summary: entry.ocrText.isEmpty ? nil : String(entry.ocrText.prefix(80)),
            providers: providers,
            theme: theme,
            onCopy: { [weak self] in self?.copyVaultEntryLink(entry) },
            onPin: { [weak self] in self?.pinVaultEntry(entry) },
            onAnnotate: { [weak self] in self?.openEntryInStudio(entry) },
            onUpload: { [weak self] pid in self?.uploadVaultEntry(entry, to: pid) }
        )
    }

    func triggerScrollStitch() {
        Task { [weak self] in
            let snapshot = try? await CaptureEngine.captureDisplaySnapshot()
            await MainActor.run {
                guard let self else { return }
                self.overlays.showRegionCaptureOverlay(theme: self.theme, screenSnapshot: snapshot) { [weak self] action in
                    switch action {
                    case .scrolling(let rect), .capture(let rect):
                        self?.startScrollingCapture(rect: rect)
                    case .cancel:
                        self?.statusNotice = "Scrolling capture cancelled"
                    default:
                        self?.handleRegionOverlayAction(action)
                    }
                }
            }
        }
    }

    func startScrollingCapture(rect: CGRect) {
        scrollAutoTask?.cancel()
        scrollAutoTask = nil
        isScrollAutoRunning = false
        let session = ScrollStitchSession(options: StitchOptions(direction: .vertical))
        scrollSession = session
        scrollTargetRect = rect
        overlays.showScrollingCaptureHud(rect: rect, theme: theme) { [weak self] action in
            self?.handleScrollingHudAction(action)
        }
        overlays.updateScrollingCaptureHud(
            frameCount: 0,
            statusText: "Scroll & click Capture Frame (or toggle Auto-Scroll)",
            isAutoScrolling: false
        )
        captureNextScrollFrame()
    }

    private func handleScrollingHudAction(_ action: ScrollingHudAction) {
        switch action {
        case .captureFrame:
            captureNextScrollFrame()
        case .toggleAutoScroll(let enabled):
            isScrollAutoRunning = enabled
            scrollAutoTask?.cancel()
            scrollAutoTask = nil
            if enabled {
                overlays.updateScrollingCaptureHud(
                    frameCount: scrollSession?.frameCount ?? 0,
                    statusText: "Auto-capturing scroll frames every 0.7s…",
                    isAutoScrolling: true
                )
                scrollAutoTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(700))
                        guard let self, self.isScrollAutoRunning else { break }
                        self.captureNextScrollFrame()
                    }
                }
            } else {
                overlays.updateScrollingCaptureHud(
                    frameCount: scrollSession?.frameCount ?? 0,
                    statusText: "Auto-scroll paused — click Finish & Stitch when ready",
                    isAutoScrolling: false
                )
            }
        case .finishAndStitch:
            finishScrollingCapture()
        case .cancel:
            scrollAutoTask?.cancel()
            scrollAutoTask = nil
            isScrollAutoRunning = false
            scrollSession = nil
            scrollTargetRect = nil
            overlays.dismissScrollingCaptureHud()
            statusNotice = "Scrolling capture cancelled"
        }
    }

    private func captureNextScrollFrame() {
        guard let rect = scrollTargetRect, let session = scrollSession else { return }
        Task { [weak self] in
            do {
                let frame = try await CaptureEngine.captureRegionImage(rect: rect)
                let added = session.appendFrame(frame)
                await MainActor.run {
                    guard let self else { return }
                    let count = session.frameCount
                    self.overlays.updateScrollingCaptureHud(
                        frameCount: count,
                        statusText: added ? "Captured frame #\(count) — scroll down for more" : "Skipped duplicate frame",
                        isAutoScrolling: self.isScrollAutoRunning
                    )
                }
            } catch {
                await MainActor.run {
                    self?.overlays.updateScrollingCaptureHud(
                        frameCount: session.frameCount,
                        statusText: "Frame capture failed: \(error.localizedDescription)",
                        isAutoScrolling: false
                    )
                    self?.isScrollAutoRunning = false
                }
            }
        }
    }

    private func finishScrollingCapture() {
        scrollAutoTask?.cancel()
        scrollAutoTask = nil
        isScrollAutoRunning = false
        guard let session = scrollSession, let vault else {
            overlays.dismissScrollingCaptureHud()
            return
        }
        overlays.updateScrollingCaptureHud(
            frameCount: session.frameCount,
            statusText: "Stitching \(session.frameCount) frame(s) with FNV-1a dedup…",
            isAutoScrolling: false,
            isBusy: true
        )
        scrollSession = nil
        scrollTargetRect = nil
        Task { @MainActor [weak self] in
            struct StitchResult: Sendable {
                let entry: VaultEntry
                let refreshed: [VaultEntry]
                let width: Int
                let height: Int
                let removedRows: Int
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) { () throws -> StitchResult? in
                    guard let stitched = session.finish(),
                          let encoded = ImageStudioRenderer.encodeWithMetadata(stitched.image, format: .png) else {
                        return nil
                    }
                    let name = LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "scroll-stitch", ext: "png")
                    let url = vault.rootDirectory.appendingPathComponent(name)
                    try encoded.data.write(to: url, options: .atomic)
                    let ocr = (try? CaptureEngine.extractText(fromImageURL: url)) ?? ""
                    let clean = PiiScanner.scan(text: ocr).redactedText
                    let entry = try vault.recordEntry(
                        fileName: name,
                        filePath: url.path,
                        mediaType: .image,
                        width: stitched.image.width,
                        height: stitched.image.height,
                        byteCount: encoded.data.count,
                        appName: "FerroCapture Scroll",
                        ocrText: clean,
                        providerId: .local
                    )
                    let refreshed = vault.allEntries()
                    return StitchResult(
                        entry: entry,
                        refreshed: refreshed,
                        width: stitched.image.width,
                        height: stitched.image.height,
                        removedRows: stitched.stickyHeaderRowsRemoved
                    )
                }.value
                guard let self else { return }
                self.overlays.dismissScrollingCaptureHud()
                guard let result else {
                    self.statusNotice = "No frames captured to stitch"
                    return
                }
                self.vaultEntries = result.refreshed
                self.activeStudioImagePath = result.entry.filePath
                self.statusNotice = "Stitched \(result.width)×\(result.height) PNG (stripped \(result.removedRows) sticky rows)"
                self.presentQuickShelf(for: result.entry)
                self.onTrayStateChanged?()
            } catch {
                self?.overlays.dismissScrollingCaptureHud()
                self?.statusNotice = error.localizedDescription
            }
        }
    }

    func setReplaySeconds(_ seconds: Int) {
        replaySeconds = seconds
        if seconds <= 0 {
            let rec = recorder
            Task { [weak self] in
                await rec.stopReplayMonitoring()
                await MainActor.run {
                    self?.statusNotice = "Rolling replay buffer disabled"
                    self?.onTrayStateChanged?()
                }
            }
            return
        }
        let window: RollingReplayWindow = seconds <= 30 ? .sec30 : (seconds >= 120 ? .sec120 : .sec60)
        recorder.setReplayWindow(window)
        guard CaptureEngine.hasScreenRecordingPermission() else {
            statusNotice = "Replay window set to \(window.displayName) (grant Screen Recording to buffer live)"
            onTrayStateChanged?()
            return
        }
        let rec = recorder
        Task { [weak self] in
            do {
                try await rec.startReplayMonitoring(
                    config: RecorderConfig(fps: 10, captureSystemAudio: false, captureMic: false, replayWindow: window)
                )
                await MainActor.run {
                    self?.statusNotice = "Rolling replay monitoring active (\(window.displayName))"
                    self?.onTrayStateChanged?()
                }
            } catch {
                await MainActor.run {
                    self?.statusNotice = error.localizedDescription
                    self?.onTrayStateChanged?()
                }
            }
        }
    }

    func captureRegionGifOrExport() {
        if activeVideoURL != nil {
            exportVideoStudio(forcedFormat: .smartGif)
            return
        }
        Task { [weak self] in
            let snapshot = try? await CaptureEngine.captureDisplaySnapshot()
            await MainActor.run {
                guard let self else { return }
                self.overlays.showRegionCaptureOverlay(theme: self.theme, screenSnapshot: snapshot) { [weak self] action in
                    switch action {
                    case .gif(let rect), .capture(let rect):
                        self?.captureRegionGif(rect: rect)
                    case .cancel:
                        self?.statusNotice = "GIF capture cancelled"
                    default:
                        self?.handleRegionOverlayAction(action)
                    }
                }
            }
        }
    }

    func captureRegionGif(rect: CGRect) {
        guard let vault else { return }
        let preset: GifPreset = {
            if videoSizeTarget.contains("Slack") { return .slack }
            if videoSizeTarget.contains("Discord") { return .discord }
            return .github
        }()
        let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "region-gif", ext: "gif")
        let outURL = vault.rootDirectory.appendingPathComponent(name)
        let rec = recorder
        statusNotice = "Recording 3s GIF (\(Int(rect.width))×\(Int(rect.height)) · \(preset.label))…"
        Task { [weak self] in
            do {
                let gif = try await rec.captureRegionGif(rect: rect, durationSec: 3.0, fps: 10, preset: preset, to: outURL)
                let entry = try vault.recordEntry(
                    fileName: name,
                    filePath: outURL.path,
                    mediaType: .gif,
                    width: gif.width,
                    height: gif.height,
                    byteCount: gif.byteCount,
                    appName: "FerroCapture GIF",
                    ocrText: "Captured \(gif.frameCount)-frame GIF (\(preset.label))"
                )
                let refreshed = vault.allEntries()
                await MainActor.run {
                    guard let self else { return }
                    self.vaultEntries = refreshed
                    self.statusNotice = "Saved \(name) (\(CaptureEngine.formatByteCount(gif.byteCount)) · \(preset.label))"
                    self.presentQuickShelf(for: entry)
                    self.onTrayStateChanged?()
                }
            } catch {
                await MainActor.run {
                    self?.statusNotice = error.localizedDescription
                }
            }
        }
    }

    func saveRollingReplay() {
        let window: RollingReplayWindow = replaySeconds <= 30 ? .sec30 : (replaySeconds >= 120 ? .sec120 : .sec60)
        recorder.setReplayWindow(window)
        let frames = recorder.replayBuffer.snapshotFrames()
        if frames.isEmpty {
            statusNotice = "Rolling replay buffer (\(window.displayName) window) armed — 0 frames buffered yet"
            return
        }
        guard let vault else { return }
        let codec = VideoCodec.from(raw: videoCodec)
        let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "replay", ext: codec.fileExtension)
        let outURL = vault.rootDirectory.appendingPathComponent(name)
        let rec = recorder
        Task { [weak self] in
            do {
                let result = try await rec.saveRetroactiveReplay(lastSeconds: window.seconds, to: outURL, codec: codec)
                let entry = try vault.recordEntry(
                    fileName: result.fileURL.lastPathComponent,
                    filePath: result.fileURL.path,
                    mediaType: .video,
                    width: result.width,
                    height: result.height,
                    byteCount: Int(result.byteCount),
                    appName: "FerroCapture Replay",
                    ocrText: "Retroactive \(window.displayName) replay"
                )
                let refreshed = vault.allEntries()
                await MainActor.run {
                    self?.vaultEntries = refreshed
                    self?.activeVideoURL = entry.filePath.map { URL(fileURLWithPath: $0) }
                    self?.statusNotice = "Saved \(result.fileURL.lastPathComponent) (\(CaptureEngine.formatByteCount(Int(result.byteCount))))"
                    self?.onTrayStateChanged?()
                }
            } catch {
                await MainActor.run {
                    self?.statusNotice = error.localizedDescription
                }
            }
        }
    }

    func sampleEyedropperColor() {
        overlays.sampleScreenColor { [weak self] formats in
            guard let self else { return }
            guard let formats else {
                self.statusNotice = "Color sample cancelled"
                return
            }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(formats.hex, forType: .string)
            self.sampledColorSummary = "\(formats.hex) · \(formats.oklch)"
            self.statusNotice = "Copied \(formats.hex) (\(formats.oklch))"
        }
    }

    func resetCaptureDefaults() {
        defaultImageFormat = "PNG"
        defaultRetinaScale = "2×"
        includeWindowShadow = true
        autoCopyToClipboard = true
        filenameTemplate = "{date}_{time}_{app}.{ext}"
        videoCodec = "H.264 Hardware"
        videoFps = "60 fps"
        separateAudioTracks = true
        replaySeconds = 60
        countdownSeconds = 3
        hideDesktopIcons = true
        persistSettingsIfReady()
        statusNotice = "Reset Capture & Audio defaults"
    }

    func toggleRecordingState() {
        if isRecording {
            isRecording = false
            recordingTimerTask?.cancel()
            recordingTimerTask = nil
            recorder.setCursorEventHandler(nil)
            overlays.dismissRecordingHuds()
            sendCoreCommand(#"{"op":"toggle","id":"recording_active"}"#)
            let vaultRef = vault
            Task { [weak self] in
                guard let self else { return }
                do {
                    let result = try await self.recorder.stopRecording()
                    let entry = try vaultRef?.recordEntry(
                        fileName: result.fileURL.lastPathComponent,
                        filePath: result.fileURL.path,
                        mediaType: .video,
                        width: result.width,
                        height: result.height,
                        byteCount: Int(result.byteCount),
                        appName: "FerroCapture Video",
                        ocrText: "Recorded \(Int(result.durationSec))s clip"
                    )
                    let refreshed = vaultRef?.allEntries() ?? self.vaultEntries
                    let kfs = self.recorder.cursorTelemetry.generateAutoZoomKeyframes()
                    await MainActor.run {
                        self.vaultEntries = refreshed
                        self.activeVideoURL = result.fileURL
                        self.clipTimeline = ClipTimeline(sourceDurationSec: max(1, result.durationSec), initialLabel: result.fileURL.lastPathComponent)
                        self.videoZoomKeyframes = kfs.map { String(format: "%.1f× Click", $0.zoomFactor) }
                        self.loadWaveformPeaks(for: result.fileURL)
                        self.statusNotice = "Saved \(entry?.fileName ?? result.fileURL.lastPathComponent) (\(CaptureEngine.formatByteCount(Int(result.byteCount))))"
                        self.onTrayStateChanged?()
                    }
                } catch {
                    let st = await self.recorder.stop()
                    await MainActor.run {
                        if let path = st.outputPath {
                            let url = URL(fileURLWithPath: path)
                            self.activeVideoURL = url
                            self.loadWaveformPeaks(for: url)
                        }
                        self.statusNotice = "Recording stopped"
                        self.onTrayStateChanged?()
                    }
                }
            }
        } else {
            startRecordingTarget(nil)
        }
    }

    private func startRecordingTarget(_ target: CaptureTarget?, skipCountdown: Bool = false) {
        if !skipCountdown && CountdownState.shouldDelayCapture(mode: "recording", countdownSeconds: countdownSeconds) {
            runWithCountdown(seconds: countdownSeconds, label: "Recording") { [weak self] in
                self?.beginRecordingTarget(target)
            }
            return
        }
        beginRecordingTarget(target)
    }

    private func beginRecordingTarget(_ target: CaptureTarget?) {
        isRecording = true
        recordingElapsedSec = 0
        if videoClickRipples {
            recorder.setCursorEventHandler { [weak self] event in
                Task { @MainActor in
                    guard let self, self.isRecording, self.videoClickRipples else { return }
                    switch event.kind {
                    case .click:
                        if let pt = event.cocoaScreenPoint {
                            self.overlays.showClickRipple(at: pt, theme: self.theme)
                        }
                    case .keystroke:
                        if let key = event.keyLabel, !key.isEmpty {
                            let combo = (event.modifiers + [key]).joined(separator: "")
                            self.overlays.showKeystrokeHud(keys: combo, theme: self.theme)
                        }
                    case .move:
                        break
                    }
                }
            }
        } else {
            recorder.setCursorEventHandler(nil)
        }
        sendCoreCommand(#"{"op":"toggle","id":"recording_active"}"#)
        if let vault {
            let resolvedCodec = VideoCodec.from(raw: videoCodec)
            let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "recording", ext: resolvedCodec.fileExtension)
            let outURL = vault.rootDirectory.appendingPathComponent(name)
            let window: RollingReplayWindow = replaySeconds <= 30 ? .sec30 : (replaySeconds >= 120 ? .sec120 : .sec60)
            let singleAudioNote = (systemAudioOn && micOn && !separateAudioTracks)
                ? " (single audio track — separate mic track off)"
                : ""
            let cfg = RecorderConfig(
                width: 1920,
                height: 1080,
                fps: videoFps.contains("30") ? 30 : (videoFps.contains("24") ? 24 : 60),
                codec: resolvedCodec.rawValue,
                captureSystemAudio: systemAudioOn,
                captureMic: micOn,
                separateAudioTracks: separateAudioTracks,
                target: target ?? .display(displayID: nil),
                replayWindow: window
            )
            Task { [weak self] in
                do {
                    _ = try await self?.recorder.startRecording(config: cfg, outputURL: outURL)
                    await MainActor.run {
                        self?.statusNotice = "Recording \(name)\(singleAudioNote)"
                    }
                } catch {
                    await MainActor.run {
                        self?.isRecording = false
                        self?.recordingTimerTask?.cancel()
                        self?.recordingTimerTask = nil
                        self?.recorder.setCursorEventHandler(nil)
                        self?.overlays.dismissRecordingHuds()
                        self?.statusNotice = error.localizedDescription
                        self?.onTrayStateChanged?()
                    }
                }
            }
        }
        recordingTimerTask?.cancel()
        recordingTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.isRecording else { break }
                self.recordingElapsedSec = self.recorder.elapsedSeconds()
            }
        }
        onTrayStateChanged?()
    }

    func toggleHideDesktopIcons() {
        hideDesktopIcons = CaptureEngine.toggleDesktopIcons()
        sendCoreCommand(#"{"op":"toggle","id":"hide_desktop_icons"}"#)
        statusNotice = hideDesktopIcons ? "Desktop icons hidden" : "Desktop icons visible"
        onTrayStateChanged?()
    }

    // MARK: - Hotkeys & Persistence

    private func hotkeysURL(in stateDir: URL) -> URL {
        stateDir.appendingPathComponent("hotkeys.json")
    }

    private func loadPersistedHotkeys(from stateDir: URL) {
        let url = hotkeysURL(in: stateDir)
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(PersistedHotkeyProfile.self, from: data) else {
            return
        }
        hotkeys.applyPreset(saved.preset)
        for b in saved.bindings {
            hotkeys.updateBinding(action: b.action, shortcut: b.displayString)
        }
    }

    private func persistHotkeys() {
        let dir = vault?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        let profile = PersistedHotkeyProfile(preset: hotkeys.preset, bindings: hotkeys.bindings)
        if let data = try? JSONEncoder().encode(profile) {
            try? data.write(to: hotkeysURL(in: dir), options: .atomic)
        }
    }

    func beginHotkeyCapture(for action: HotkeyAction) {
        recordingHotkeyAction = action
        statusNotice = "Press keys for \(action.title) · Esc cancels"
        GlobalHotkeyManager.shared.beginKeyCapture(
            onCapture: { [weak self] shortcut in
                self?.updateHotkey(action, to: shortcut)
            },
            onCancel: { [weak self] in
                self?.cancelHotkeyCapture()
            }
        )
    }

    func cancelHotkeyCapture() {
        GlobalHotkeyManager.shared.cancelKeyCapture()
        recordingHotkeyAction = nil
        statusNotice = "Hotkey rebind cancelled"
    }

    func applyHotkeyPreset(_ preset: HotkeyPreset) {
        hotkeys.applyPreset(preset)
        recordingHotkeyAction = nil
        GlobalHotkeyManager.shared.register(registry: hotkeys)
        persistHotkeys()
        sendCoreCommand(#"{"op":"select","id":"pk_hotkey_preset","value":"\#(preset.rawValue)"}"#)
        onTrayStateChanged?()
    }

    func updateHotkey(_ action: HotkeyAction, to shortcut: String) {
        let conflicts = hotkeys.conflicts(ifSetting: action, to: shortcut)
        hotkeys.updateBinding(action: action, shortcut: shortcut)
        recordingHotkeyAction = nil
        GlobalHotkeyManager.shared.register(registry: hotkeys)
        persistHotkeys()
        statusNotice = conflicts.isEmpty
            ? "Rebound \(action.title) to \(shortcut)"
            : "Rebound \(action.title) to \(shortcut) (\(conflicts.count) conflict(s))"
        onTrayStateChanged?()
    }

    func resetHotkeysToDefault() {
        applyHotkeyPreset(.ferro)
        hotkeySearchQuery = ""
        statusNotice = "Restored Ferro Default hotkeys"
    }

    func saveHotkeyProfile() {
        persistHotkeys()
        statusNotice = "Saved hotkey profile (\(hotkeys.preset.displayName), \(hotkeys.detectConflicts().count) conflicts)"
    }

    // MARK: - AI Studio (`FerroCaptureAcp` + Ollama Streaming + Proposals)

    func runOfflineAiHelper(mode: String) {
        let sample = vaultEntries.first?.ocrText ?? "fatal error: token=sk-live-1234567890abcdef at main.swift:42"
        switch mode {
        case "bug":
            lastAiUserPrompt = "Generate a structured bug report with secrets redacted from the latest capture."
            aiDraft.visibleText = AiAssistService.buildBugReport(title: "Captured Issue", observedText: sample, appName: "FerroCapture")
            aiDraft.traceLabel = "Offline Bug Report · Secrets redacted"
            aiSummaryText = aiDraft.visibleText
        case "xray":
            lastAiUserPrompt = "Run Design & Accessibility X-Ray on the active capture."
            let activeEntry = activeStudioImagePath.flatMap { path in
                vaultEntries.first(where: { $0.filePath == path })
            } ?? vaultEntries.first
            let dims = activeStudioImagePath.flatMap { CaptureEngine.imageDimensions(at: URL(fileURLWithPath: $0)) }
            let w = dims?.width ?? activeEntry?.width ?? 0
            let h = dims?.height ?? activeEntry?.height ?? 0
            let hex = sampledColorSummary.split(separator: " ").first.map(String.init) ?? ""
            aiDraft.visibleText = AiAssistService.buildDesignXRay(width: w, height: h, hexSample: hex)
            aiDraft.traceLabel = "Design & Accessibility X-Ray"
            aiSummaryText = aiDraft.visibleText
        case "sop":
            lastAiUserPrompt = "Turn the latest walkthrough capture into a step-by-step SOP guide."
            let kfs = recorder.cursorTelemetry.generateAutoZoomKeyframes()
            let title = activeVideoURL?.deletingPathExtension().lastPathComponent ?? "Workflow SOP Guide"
            if !kfs.isEmpty {
                let md = SopGuideGenerator.buildMarkdown(title: title, keyframes: kfs, appName: "FerroCapture")
                aiDraft.visibleText = md
                aiDraft.traceLabel = "Generated \(kfs.count)-step SOP from click telemetry"
                aiSummaryText = md
            } else {
                let steps = [
                    "Capture or open a recording with click telemetry.",
                    "Record interactive actions to generate focus keyframes.",
                    "Review PII redaction overlays before exporting.",
                    "Copy or save Markdown SOP guide.",
                ]
                aiDraft.visibleText = AiAssistService.buildSopMarkdown(title: title, steps: steps)
                aiDraft.traceLabel = "Generated SOP Guide template"
                aiSummaryText = aiDraft.visibleText
            }
        case "before_after":
            lastAiUserPrompt = "Compare the active capture against the previous vault snapshot."
            if vaultEntries.count >= 2 {
                let right = vaultEntries[0]
                let left = vaultEntries[1]
                let diff = VaultAnalyticsEngine.diff(left: left, right: right)
                let sizeSign = diff.sizeDeltaBytes >= 0 ? "+" : ""
                var lines: [String] = [
                    "# Before / After Vault Diff",
                    "- Left (previous): `\(left.fileName)`",
                    "- Right (latest): `\(right.fileName)`",
                    "- Size delta: \(sizeSign)\(diff.sizeDeltaBytes) bytes",
                ]
                if diff.addedLines.isEmpty && diff.removedLines.isEmpty {
                    lines.append("- OCR text: identical")
                } else {
                    if !diff.addedLines.isEmpty {
                        lines.append("- Added (\(diff.addedLines.count)):")
                        for line in diff.addedLines.prefix(8) { lines.append("  + \(line)") }
                    }
                    if !diff.removedLines.isEmpty {
                        lines.append("- Removed (\(diff.removedLines.count)):")
                        for line in diff.removedLines.prefix(8) { lines.append("  - \(line)") }
                    }
                }
                let report = lines.joined(separator: "\n")
                aiDraft.visibleText = report
                aiDraft.traceLabel = "VaultAnalyticsEngine diff (\(left.fileName) vs \(right.fileName))"
                aiSummaryText = report
            } else {
                let msg = "Capture at least 2 Local Vault items to compute a real before/after OCR & metadata diff."
                aiDraft.visibleText = msg
                aiDraft.traceLabel = "Waiting for 2 vault captures"
                aiSummaryText = msg
            }
        default:
            lastAiUserPrompt = "Extract a redacted stacktrace context pack for agent debugging."
            aiDraft.visibleText = AiAssistService.buildStacktracePack(rawText: sample, appName: "Xcode")
            aiDraft.traceLabel = "Redacted Agent Context Pack"
            aiSummaryText = aiDraft.visibleText
        }
    }

    func approveDemoSanitizer() {
        runDemoSanitizeStudio()
    }

    func dismissProposal(_ id: String) {
        let removed = aiDraft.proposals.first(where: { $0.id == id })
        aiDraft.proposals = AiProposalState.dismiss(id: id, from: aiDraft.proposals)
        if removed?.kind == .pipeline {
            pendingPipelineProposal = nil
        }
        statusNotice = "Dismissed proposal"
    }

    func stopAiStream() {
        activeAiRunId = nil
        activeAiTask?.cancel()
        activeAiTask = nil
        aiDraft.isActive = false
        aiDraft.traceLabel = "Generation stopped"
        if aiDraft.visibleText.isEmpty {
            aiDraft.visibleText = aiSummaryText
        }
    }

    func clearAiThread() {
        activeAiRunId = nil
        activeAiTask?.cancel()
        activeAiTask = nil
        aiDraft.isActive = false
        aiDraft.visibleText = ""
        aiDraft.proposals = []
        aiDraft.traceLabel = aiOfflineOnly ? "Offline deterministic engine ready" : "Live Local / CLI ready"
        aiSummaryText = "Select a starter action below or ask a question about the active capture. Review approval-gated proposals before applying."
        aiPrompt = ""
        lastAiUserPrompt = ""
        pendingPipelineProposal = nil
        demoSanitizerApplied = false
    }

    func triggerProposalStarter(kind: FerroProposalKind) {
        switch kind {
        case .demoSanitize:
            let sourcePath = activeStudioImagePath
            let fallbackCG = sourcePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
                ?? ImageStudioRenderer.makePreviewCardImage(width: 960, height: 540)
            let ocrFallback = vaultEntries.first?.ocrText ?? ""
            lastAiUserPrompt = "Scan the active capture for emails, secrets, and IP addresses to sanitize for docs."
            aiDraft.isActive = true
            aiDraft.traceLabel = "Scanning capture locally with Vision + PiiScanner…"
            activeAiTask?.cancel()
            activeAiTask = Task { @MainActor [weak self] in
                let regions: [DetectedPiiRegion] = await Task.detached(priority: .userInitiated) {
                    guard let cg = fallbackCG else { return [] }
                    return (try? CaptureEngine.detectPiiRegions(inCGImage: cg)) ?? []
                }.value
                guard !Task.isCancelled, let self else { return }
                self.aiDraft.isActive = false
                if let proposal = DemoSanitizer.buildProposal(from: ocrFallback, regions: regions) {
                    self.aiDraft.proposals.removeAll { $0.kind == .demoSanitize }
                    self.aiDraft.proposals.append(proposal)
                    let msg = "Found \(proposal.changes.count) secret/PII hit(s). Review the proposal below before applying."
                    self.aiDraft.visibleText = msg
                    self.aiSummaryText = msg
                    self.aiDraft.traceLabel = "Demo Data Sanitizer proposal ready · Approval required"
                } else {
                    let msg = "No secrets or PII detected to sanitize in the active capture."
                    self.aiDraft.visibleText = msg
                    self.aiSummaryText = msg
                    self.aiDraft.traceLabel = "Vision + PiiScanner · 0 findings"
                    self.statusNotice = msg
                }
            }

        case .sopGuide:
            let kfs = recorder.cursorTelemetry.generateAutoZoomKeyframes() + cursorTelemetry.generateAutoZoomKeyframes()
            let steps: [String]
            if !kfs.isEmpty {
                steps = SopGuideGenerator.steps(from: kfs, appName: "FerroCapture").map(\.instruction)
            } else {
                steps = [
                    "Capture the starting screen or window.",
                    "Record each interactive action keyframe.",
                    "Review PII redaction overlays before sharing.",
                    "Export Markdown SOP guide or upload to your target provider.",
                ]
            }
            let title = activeVideoURL?.deletingPathExtension().lastPathComponent ?? "Workflow SOP Guide"
            let proposal = FerroCaptureProposal(
                id: "prop-sop-guide",
                kind: .sopGuide,
                title: "\(steps.count)-Step SOP Guide",
                summary: kfs.isEmpty
                    ? "Structured walkthrough template ready to copy as Markdown"
                    : "Generated from \(kfs.count) recorded click telemetry keyframe(s)",
                changes: steps
            )
            lastAiUserPrompt = "Turn the latest walkthrough capture into a step-by-step SOP guide."
            aiDraft.proposals.removeAll { $0.kind == .sopGuide }
            aiDraft.proposals.append(proposal)
            let msg = "Prepared \(proposal.title) for '\(title)'. Review and approve below to copy Markdown."
            aiDraft.visibleText = msg
            aiSummaryText = msg
            aiDraft.traceLabel = "SOP Guide proposal ready · Approval required"

        case .pipeline:
            buildSamplePipelineProposal()

        case .annotate:
            runAiAnnotateStudio()
        }
    }

    func approveProposal(_ proposal: FerroCaptureProposal) {
        if proposal.kind == .demoSanitize {
            aiDraft.proposals = AiProposalState.dismiss(id: proposal.id, from: aiDraft.proposals)
            runDemoSanitizeStudio()
            return
        }
        let ocr = vaultEntries.first?.ocrText ?? ""
        let outcome = AiProposalState.approve(
            id: proposal.id,
            in: aiDraft.proposals,
            sourceText: ocr,
            existingShortcuts: Set(hotkeys.bindings.map(\.displayString))
        )
        aiDraft.proposals = outcome.remaining
        guard let result = outcome.result else {
            let direct = ProposalExecutor.execute(
                proposal,
                sourceText: ocr,
                existingShortcuts: Set(hotkeys.bindings.map(\.displayString))
            )
            applyProposalResult(direct)
            return
        }
        applyProposalResult(result)
    }

    private func applyProposalResult(_ result: ProposalExecutionResult) {
        switch result.kind {
        case .demoSanitize:
            if result.suggestedAnnotations.isEmpty {
                statusNotice = "No secrets or PII detected to sanitize"
            } else {
                pushUndoSnapshot()
                studioAnnotations.append(contentsOf: result.suggestedAnnotations)
                demoSanitizerApplied = true
                statusNotice = result.statusMessage
            }
        case .annotate:
            pushUndoSnapshot()
            studioAnnotations.append(contentsOf: result.suggestedAnnotations)
            statusNotice = result.statusMessage
        case .sopGuide:
            if let md = result.generatedMarkdown {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(md, forType: .string)
            }
            statusNotice = result.statusMessage
        case .pipeline:
            if let pipe = result.generatedPipeline {
                pipelines.insert(pipe, at: 0)
                persistPipelines()
                pendingPipelineProposal = nil
                statusNotice = result.statusMessage
                navigate("pipelines")
            }
        }
    }

    func exportSopMarkdown() {
        let kfs = recorder.cursorTelemetry.generateAutoZoomKeyframes()
        let title = activeVideoURL?.deletingPathExtension().lastPathComponent ?? "Workflow SOP Guide"
        let md: String
        if !kfs.isEmpty {
            md = SopGuideGenerator.buildMarkdown(title: title, keyframes: kfs, appName: "FerroCapture")
        } else {
            let steps = SopGuideGenerator.steps(from: cursorTelemetry.generateAutoZoomKeyframes(), appName: "FerroCapture")
                .map(\.instruction)
            md = AiAssistService.buildSopMarkdown(
                title: title,
                steps: steps.isEmpty ? ["Record or open a walkthrough clip to generate timestamped SOP steps."] : steps
            )
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(md, forType: .string)
        statusNotice = "Copied SOP Markdown to clipboard"
    }

    func submitAiPrompt() {
        let q = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        aiPrompt = ""
        lastAiUserPrompt = q
        aiDraft.isActive = true
        aiDraft.visibleText = ""
        aiDraft.proposals = []

        let selectedProvider = selectedAiProvider
        let providerLabel = selectedProvider?.effectiveDisplayName ?? "Offline Vision & Regex"
        let isAllowed = selectedProvider.map { AiComposerPolicy.isProviderAllowed(provider: $0, offlineOnly: aiOfflineOnly) } ?? false
        aiDraft.traceLabel = (!isAllowed || aiOfflineOnly && selectedProvider?.descriptor.transport != .ollamaHttp)
            ? "Offline deterministic engine…"
            : "Running via \(providerLabel)…"

        let ocrContext = vaultEntries.first?.ocrText ?? ""
        let imageURL = activeStudioImagePath.map { URL(fileURLWithPath: $0) }
        let dims = imageURL.flatMap { CaptureEngine.imageDimensions(at: $0) }
        let sampledHex = sampledColorSummary.split(separator: " ").first.map(String.init) ?? ""
        let sopSteps = recorder.cursorTelemetry.generateAutoZoomKeyframes().enumerated().map { idx, kf in
            "Step \(idx + 1) at \(Int(kf.startSec))s — click (\(Int((kf.focusX * 100).rounded()))%, \(Int((kf.focusY * 100).rounded()))%)"
        }
        let allowProposals = aiProposeMode
        let offlineOnly = aiOfflineOnly

        let runId = UUID()
        activeAiRunId = runId
        activeAiTask?.cancel()
        let onPartial: @Sendable (String) -> Void = { [weak self] partial in
            Task { @MainActor in
                guard let self, self.activeAiRunId == runId else { return }
                self.aiDraft.visibleText = partial
            }
        }
        activeAiTask = Task { @MainActor [weak self] in
            let response = await AiAssistService.runWithProvider(
                provider: selectedProvider,
                prompt: q,
                imageURL: imageURL,
                ocrContext: ocrContext,
                appName: "FerroCapture",
                imageWidth: dims?.width ?? 0,
                imageHeight: dims?.height ?? 0,
                sampledHex: sampledHex,
                sopSteps: sopSteps,
                allowProposals: allowProposals,
                offlineOnly: offlineOnly,
                onPartialVisibleText: onPartial
            )
            guard !Task.isCancelled, let self, self.activeAiRunId == runId else { return }
            self.activeAiRunId = nil
            self.aiDraft.isActive = false
            self.aiDraft.visibleText = response.visibleText
            self.aiDraft.proposals = response.proposals
            self.aiSummaryText = response.visibleText
            self.aiDraft.traceLabel = response.usedOfflineFallback
                ? "Offline fallback · 0 bytes sent to cloud"
                : "Streamed via \(response.modelLabel) (\(response.transportUsed.displayTag))"
            if let pipeProposal = response.proposals.first(where: { $0.kind == .pipeline }) {
                let executed = ProposalExecutor.execute(
                    pipeProposal,
                    sourceText: q,
                    existingShortcuts: Set(self.hotkeys.bindings.map(\.displayString))
                )
                self.pendingPipelineProposal = executed.generatedPipeline
            }
        }
    }

    func buildSamplePipelineProposal() {
        let built = PipelineBuilder.build(
            from: "Capture window, redact secrets, apply dark frame, upload to OneDrive and copy link",
            existingShortcuts: Set(hotkeys.bindings.map(\.displayString))
        )
        pendingPipelineProposal = built
        let proposal = FerroCaptureProposal(
            id: "prop-\(built.id)",
            kind: .pipeline,
            title: "Build Pipeline: \(built.name)",
            summary: "Create \(built.steps.count)-step pipeline bound to \(built.shortcut)",
            changes: built.steps
        )
        aiDraft.proposals.removeAll { $0.kind == .pipeline }
        aiDraft.proposals.append(proposal)
        lastAiUserPrompt = "Build a pipeline that captures a window, redacts secrets, applies a dark frame, and uploads to OneDrive."
        let msg = "Generated conflict-free pipeline proposal '\(built.name)' bound to \(built.shortcut). Review and approve below."
        aiDraft.visibleText = msg
        aiSummaryText = msg
        aiDraft.traceLabel = "Pipeline proposal ready · Approval required"
    }

    func approvePendingPipeline() {
        guard let pipe = pendingPipelineProposal else { return }
        pipelines.insert(pipe, at: 0)
        persistPipelines()
        pendingPipelineProposal = nil
        statusNotice = "Activated pipeline: \(pipe.name) (\(pipe.shortcut))"
        navigate("pipelines")
    }

    // MARK: - Local Vault Actions

    func filteredVaultEntries() -> [VaultEntry] {
        guard let vault else { return [] }
        let mediaType: MediaType? = {
            switch vaultTypeFilter {
            case "PNG": return .image
            case "MP4": return .video
            case "GIF": return .gif
            case "OCR": return .ocr
            default: return nil
            }
        }()
        let providerId: StorageProviderId? = {
            if vaultProviderFilter == "All providers" { return nil }
            return providers.first { $0.displayName == vaultProviderFilter }?.id
        }()
        return vault.search(query: vaultQuery, mediaType: mediaType, providerId: providerId)
    }

    func openEntryInStudio(_ entry: VaultEntry) {
        switch entry.mediaType {
        case .video:
            if let path = entry.filePath {
                let url = URL(fileURLWithPath: path)
                activeVideoURL = url
                videoWaveformPeaks = []
                loadWaveformPeaks(for: url)
            } else {
                activeVideoURL = nil
                videoWaveformPeaks = []
            }
            navigate("studio_video")
        case .image, .gif, .ocr:
            activeStudioImagePath = entry.filePath
            selectedAnnotationId = nil
            studioCropNormalized = nil
            navigate("studio_image")
        }
        statusNotice = "Opened \(entry.fileName) in Studio"
    }

    func copyVaultEntryLink(_ entry: VaultEntry) {
        let text = entry.filePath ?? entry.fileName
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusNotice = "Copied \(entry.fileName) path to clipboard"
    }

    func copyVaultEntryText(_ entry: VaultEntry) {
        let trimmed = entry.ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.isEmpty ? entry.fileName : trimmed
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusNotice = trimmed.isEmpty ? "Copied \(entry.fileName)" : "Copied OCR text from \(entry.fileName)"
    }

    func pinVaultEntry(_ entry: VaultEntry) {
        overlays.showPinWindow(
            title: entry.fileName,
            ocrText: entry.ocrText.isEmpty ? "Pinned local vault item: \(entry.fileName)" : entry.ocrText,
            theme: theme
        )
        statusNotice = "Pinned \(entry.fileName)"
    }

    func uploadVaultEntry(_ entry: VaultEntry, to providerId: StorageProviderId) {
        let fileURL = entry.filePath.map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: localVaultPath).appendingPathComponent(entry.fileName)
        let fileData = try? Data(contentsOf: fileURL)
        let sha = CaptureEngine.sha256Hex(of: fileData ?? Data("\(providerId.rawValue):\(entry.fileName)".utf8))
        let env = UploadEnvelope(
            correlationId: UUID().uuidString,
            vaultEntryId: entry.id,
            providerId: providerId,
            fileName: entry.fileName,
            sha256: sha,
            byteCount: entry.byteCount
        )
        let service = uploadService
        Task { [weak self] in
            let outcome = await service.upload(envelope: env, fileURL: fileURL, isOnline: true)
            await MainActor.run {
                guard let self else { return }
                self.pendingUploadsCount = service.queuedCount()
                if let link = outcome.shareLink {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(link, forType: .string)
                    self.statusNotice = "Uploaded \(entry.fileName) → \(providerId.rawValue) (link copied)"
                } else if let err = outcome.errorMessage {
                    self.statusNotice = "Queued \(entry.fileName) for retry: \(err)"
                } else {
                    self.statusNotice = "\(outcome.receipt.status.rawValue.capitalized) \(entry.fileName) → \(providerId.rawValue)"
                }
            }
        }
    }

    // MARK: - Pipelines

    private func pipelinesURL(in stateDir: URL) -> URL {
        stateDir.appendingPathComponent("pipelines.json")
    }

    private func loadPersistedPipelines(from stateDir: URL) {
        let url = pipelinesURL(in: stateDir)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([PipelineDefinition].self, from: data),
              !decoded.isEmpty else {
            return
        }
        pipelines = decoded
    }

    private func persistPipelines() {
        let dir = vault?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        if let data = try? JSONEncoder().encode(pipelines) {
            try? data.write(to: pipelinesURL(in: dir), options: .atomic)
        }
    }

    func togglePipelineEnabled(_ id: String) {
        guard let idx = pipelines.firstIndex(where: { $0.id == id }) else { return }
        let old = pipelines[idx]
        pipelines[idx] = PipelineDefinition(
            id: old.id,
            name: old.name,
            enabled: !old.enabled,
            steps: old.steps,
            shortcut: old.shortcut
        )
        persistPipelines()
    }

    func runPipeline(_ pipe: PipelineDefinition) {
        let lowerSteps = pipe.steps.map { $0.lowercased() }
        var notes: [String] = []
        if lowerSteps.contains(where: { $0.contains("capture") }) {
            let mode = lowerSteps.contains(where: { $0.contains("window") }) ? "window" : "region"
            triggerCapture(mode: mode, skipCountdown: true)
            notes.append("capture(\(mode))")
        }
        if lowerSteps.contains(where: { $0.contains("redact") }) {
            autoRedactStudioSecrets()
            notes.append("redact")
        }
        if lowerSteps.contains(where: { $0.contains("ocr") }) {
            notes.append("ocr")
        }
        if lowerSteps.contains(where: { $0.contains("upload") }), let latest = vaultEntries.first {
            let target: StorageProviderId = lowerSteps.contains(where: { $0.contains("onedrive") }) ? .oneDrive
                : (lowerSteps.contains(where: { $0.contains("drive") }) ? .googleDrive : defaultProvider)
            uploadVaultEntry(latest, to: target)
            notes.append("upload(\(target.rawValue))")
        }
        statusNotice = "Ran pipeline '\(pipe.name)' [\(notes.joined(separator: " → "))]"
    }

    func addCustomPipeline() {
        let num = pipelines.count + 1
        let pipe = PipelineDefinition(
            id: "custom-\(num)",
            name: "Docs Safe Capture \(num)",
            enabled: true,
            steps: ["Capture Window", "Auto-Redact Secrets", "Dark Frame 40px", "Save Local Vault"],
            shortcut: "⇧⌘\(min(9, num))"
        )
        pipelines.append(pipe)
        persistPipelines()
        statusNotice = "Added pipeline \(pipe.name)"
    }

    // MARK: - Image Studio Actions & Undo/Redo

    private func pushUndoSnapshot() {
        undoStack.append(studioAnnotations)
        if undoStack.count > 40 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    func beginAnnotationEdit() {
        pushUndoSnapshot()
    }

    func undoAnnotation() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(studioAnnotations)
        studioAnnotations = prev
        if let sel = selectedAnnotationId, !studioAnnotations.contains(where: { $0.id == sel }) {
            selectedAnnotationId = nil
        }
        statusNotice = "Undid layer change (\(studioAnnotations.count) layers)"
    }

    func redoAnnotation() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(studioAnnotations)
        studioAnnotations = next
        statusNotice = "Redid layer change (\(studioAnnotations.count) layers)"
    }

    func deleteSelectedAnnotation() {
        guard let id = selectedAnnotationId,
              let idx = studioAnnotations.firstIndex(where: { $0.id == id }) else {
            return
        }
        pushUndoSnapshot()
        let removed = studioAnnotations.remove(at: idx)
        selectedAnnotationId = nil
        statusNotice = "Deleted \(removed.kind.rawValue) layer (\(studioAnnotations.count) remaining)"
    }

    func placeStudioAnnotation(kind: AnnotationKind, x: Double, y: Double, width: Double, height: Double, text: String = "") {
        pushUndoSnapshot()
        if kind == .crop {
            studioAnnotations.removeAll { $0.kind == .crop }
        }
        let ann = VectorAnnotation(
            kind: kind,
            x: max(0, min(1, x)),
            y: max(0, min(1, y)),
            width: max(0.02, min(1, width)),
            height: max(0.02, min(1, height)),
            text: text
        )
        studioAnnotations.append(ann)
        selectedAnnotationId = ann.id
        statusNotice = "Placed \(kind.rawValue) layer (\(studioAnnotations.count) total)"
    }

    func selectStudioTool(_ tool: StudioTool) {
        activeStudioTool = tool
        switch tool {
        case .arrow:
            addStudioAnnotation(.arrow)
        case .step:
            addStudioAnnotation(.stepBadge)
        case .redact:
            addStudioAnnotation(.blurRedact)
        case .crop:
            statusNotice = "Drag on canvas to define crop region"
        case .pin:
            showPinPreview()
        default:
            statusNotice = "\(tool.label) tool active"
        }
    }

    func updateAnnotationText(id: String, text: String) {
        guard let idx = studioAnnotations.firstIndex(where: { $0.id == id }) else { return }
        let current = studioAnnotations[idx]
        guard current.text != text else { return }
        pushUndoSnapshot()
        studioAnnotations[idx] = VectorAnnotation(
            id: current.id,
            kind: current.kind,
            x: current.x,
            y: current.y,
            width: current.width,
            height: current.height,
            text: text,
            hexColor: current.hexColor
        )
        statusNotice = "Updated \(current.kind.rawValue) text"
    }

    func applyStudioCrop(from rect: CGRect) {
        let nx = max(0.0, min(0.95, Double(rect.origin.x)))
        let ny = max(0.0, min(0.95, Double(rect.origin.y)))
        let nw = max(0.05, min(1.0 - nx, Double(rect.size.width)))
        let nh = max(0.05, min(1.0 - ny, Double(rect.size.height)))
        studioCropNormalized = CGRect(x: nx, y: ny, width: nw, height: nh)
        if studioAnnotations.contains(where: { $0.kind == .crop }) {
            pushUndoSnapshot()
            studioAnnotations.removeAll { $0.kind == .crop }
            if let sel = selectedAnnotationId, !studioAnnotations.contains(where: { $0.id == sel }) {
                selectedAnnotationId = nil
            }
        }
        statusNotice = "Applied non-destructive crop (\(Int((nw * 100).rounded()))% × \(Int((nh * 100).rounded()))%)"
    }

    func applyActiveCropAnnotation() {
        guard let cropAnn = studioAnnotations.last(where: { $0.kind == .crop }) else { return }
        let rect = CGRect(
            x: min(cropAnn.x, cropAnn.x + cropAnn.width),
            y: min(cropAnn.y, cropAnn.y + cropAnn.height),
            width: abs(cropAnn.width),
            height: abs(cropAnn.height)
        )
        applyStudioCrop(from: rect)
    }

    func resetStudioCrop() {
        studioCropNormalized = nil
        if studioAnnotations.contains(where: { $0.kind == .crop }) {
            pushUndoSnapshot()
            studioAnnotations.removeAll { $0.kind == .crop }
            if let sel = selectedAnnotationId, !studioAnnotations.contains(where: { $0.id == sel }) {
                selectedAnnotationId = nil
            }
        }
        statusNotice = "Reset crop to full frame"
    }

    func chooseStudioImage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic, .tiff]
        panel.prompt = "Open Image"
        if panel.runModal() == .OK, let url = panel.url {
            activeStudioImagePath = url.path
            selectedAnnotationId = nil
            studioCropNormalized = nil
            if let dims = CaptureEngine.imageDimensions(at: url) {
                statusNotice = "Opened \(url.lastPathComponent) (\(dims.width)×\(dims.height))"
            } else {
                statusNotice = "Opened \(url.lastPathComponent)"
            }
        }
    }

    func setStudioZoom(_ percent: Int) {
        studioZoomPercent = max(25, min(200, percent))
    }

    func adjustStudioZoom(by delta: Int) {
        setStudioZoom(studioZoomPercent + delta)
    }

    func addStudioAnnotation(_ kind: AnnotationKind) {
        pushUndoSnapshot()
        let count = studioAnnotations.filter { $0.kind == .stepBadge }.count + 1
        let idx = studioAnnotations.count % 4
        let yBase = kind == .demoSanitize ? 0.56 : 0.64
        let ann = VectorAnnotation(
            kind: kind,
            x: 0.04 + Double(idx) * 0.20,
            y: yBase + Double(idx % 2) * 0.10,
            width: kind == .stepBadge ? 0.05 : 0.22,
            height: kind == .stepBadge ? 0.08 : 0.10,
            text: kind == .stepBadge ? "\(count)" : ""
        )
        studioAnnotations.append(ann)
        selectedAnnotationId = ann.id
        statusNotice = "Added \(kind.rawValue) layer (\(studioAnnotations.count) total)"
    }

    func runDemoSanitizeStudio() {
        let sourcePath = activeStudioImagePath
        let fallbackCG = sourcePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
            ?? ImageStudioRenderer.makePreviewCardImage(width: 960, height: 540)
        guard let cg = fallbackCG else {
            statusNotice = "No image available to sanitize"
            return
        }
        statusNotice = "Scanning capture locally for demo sanitization…"
        Task { @MainActor [weak self] in
            let regions = await Task.detached(priority: .userInitiated) {
                (try? CaptureEngine.detectPiiRegions(inCGImage: cg)) ?? []
            }.value
            guard let self else { return }
            if regions.isEmpty {
                self.statusNotice = "No secrets or PII detected to sanitize"
                return
            }
            let replacements = DemoSanitizer.buildAnnotations(from: regions)
            self.pushUndoSnapshot()
            self.studioAnnotations.append(contentsOf: replacements)
            if let lastId = replacements.last?.id {
                self.selectedAnnotationId = lastId
            }
            self.demoSanitizerApplied = true
            self.statusNotice = "Sanitized \(replacements.count) detected PII/secret region(s) locally"
        }
    }

    func autoRedactStudioSecrets() {
        let sourcePath = activeStudioImagePath
        let fallbackCG = sourcePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
            ?? ImageStudioRenderer.makePreviewCardImage(width: 960, height: 540)
        guard let cg = fallbackCG else {
            statusNotice = "No image available to scan for secrets"
            return
        }
        statusNotice = "Scanning capture locally with Vision + PiiScanner…"
        Task { @MainActor [weak self] in
            let regions = await Task.detached(priority: .userInitiated) {
                (try? CaptureEngine.detectPiiRegions(inCGImage: cg)) ?? []
            }.value
            guard let self else { return }
            if regions.isEmpty {
                self.statusNotice = "No secrets or PII detected in active capture"
                return
            }
            self.pushUndoSnapshot()
            for r in regions {
                let ann = VectorAnnotation(
                    kind: .blurRedact,
                    x: max(0, r.x - 0.01),
                    y: max(0, r.y - 0.01),
                    width: min(1, r.width + 0.02),
                    height: min(1, r.height + 0.02),
                    text: r.maskedPreview
                )
                self.studioAnnotations.append(ann)
                self.selectedAnnotationId = ann.id
            }
            self.statusNotice = "Auto-redacted \(regions.count) detected secret/PII region(s) locally"
        }
    }

    func runAiAnnotateStudio() {
        let sourcePath = activeStudioImagePath
        let existing = studioAnnotations
        let fallbackCG = sourcePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
            ?? ImageStudioRenderer.makePreviewCardImage(width: 960, height: 540)
        guard let cg = fallbackCG else {
            statusNotice = "No image available to analyze for callouts"
            return
        }
        statusNotice = "Detecting UI layout regions locally with Vision…"
        Task { @MainActor [weak self] in
            let anchors = await Task.detached(priority: .userInitiated) {
                (try? CaptureEngine.detectCalloutAnchorPoints(inCGImage: cg, existing: existing, maxCount: 2)) ?? []
            }.value
            guard let self else { return }
            guard let first = anchors.first else {
                self.statusNotice = "No new non-overlapping UI regions found for callouts"
                return
            }
            self.pushUndoSnapshot()
            let nextStep = self.studioAnnotations.filter { $0.kind == .stepBadge }.count + 1
            let ann = VectorAnnotation(
                kind: .stepBadge,
                x: first.x,
                y: first.y,
                width: 0.05,
                height: 0.08,
                text: "\(nextStep)"
            )
            self.studioAnnotations.append(ann)
            self.selectedAnnotationId = ann.id
            self.statusNotice = "Placed step callout \(nextStep) on detected region (\(first.label))"
        }
    }

    func uploadStudioToProvider(_ provider: StorageProviderId) {
        if let latest = vaultEntries.first {
            uploadVaultEntry(latest, to: provider)
        } else {
            statusNotice = "Export a capture first to upload to \(provider.rawValue)"
        }
    }

    // MARK: - Video Studio Actions

    func chooseStudioVideo() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.prompt = "Open Video"
        if panel.runModal() == .OK, let url = panel.url {
            openVideoFile(url: url)
        }
    }

    private struct VideoTrackMetadata: Sendable {
        let durationSec: Double
        let width: Int?
        let height: Int?
    }

    private nonisolated static func loadVideoMetadata(url: URL) async -> VideoTrackMetadata {
        let asset = AVURLAsset(url: url)
        let cmDuration = try? await asset.load(.duration)
        let seconds = (cmDuration.map { CMTimeGetSeconds($0) }) ?? 0
        let safeDur = seconds.isFinite && seconds > 0 ? seconds : 1.0
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            return VideoTrackMetadata(durationSec: safeDur, width: nil, height: nil)
        }
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        return VideoTrackMetadata(
            durationSec: safeDur,
            width: max(2, Int(abs(oriented.width).rounded())),
            height: max(2, Int(abs(oriented.height).rounded()))
        )
    }

    func openVideoFile(url: URL) {
        videoIsPlaying = false
        videoPlayheadFraction = 0
        videoReframeSummary = ""
        videoReframeCropNormalized = nil
        activeVideoURL = url
        videoWaveformPeaks = []
        loadWaveformPeaks(for: url)
        statusNotice = "Opened \(url.lastPathComponent)"
        Task { @MainActor [weak self] in
            let meta = await FerroCaptureAppModel.loadVideoMetadata(url: url)
            guard let self, self.activeVideoURL == url else { return }
            let dimsLabel = (meta.width != nil && meta.height != nil)
                ? " (\(meta.width!)×\(meta.height!))"
                : ""
            self.clipTimeline = ClipTimeline(sourceDurationSec: meta.durationSec, initialLabel: url.lastPathComponent)
            self.statusNotice = "Opened \(url.lastPathComponent)\(dimsLabel)"
        }
    }

    func toggleTimelineSegmentMute(id: String) {
        let updated = clipTimeline.toggleMute(segmentId: id)
        clipTimeline = updated
        if let seg = updated.segments.first(where: { $0.id == id }) {
            statusNotice = seg.isMuted ? "Muted \(seg.label)" : "Unmuted \(seg.label)"
        }
    }

    func removeTimelineSegment(id: String) {
        let before = clipTimeline.segments.count
        let updated = clipTimeline.removeSegment(id: id)
        clipTimeline = updated
        statusNotice = updated.segments.count < before
            ? "Removed segment (\(updated.segments.count) remaining)"
            : "Cannot remove the last remaining segment"
    }

    func reframeVideoVertical() {
        guard let url = activeVideoURL else {
            videoReframeCropNormalized = nil
            videoReframeSummary = ""
            statusNotice = "Record or open a video clip first to reframe 9:16"
            return
        }
        let kfs = recorder.cursorTelemetry.generateAutoZoomKeyframes() + cursorTelemetry.generateAutoZoomKeyframes()
        let focusX = kfs.last?.focusX ?? 0.5
        let focusY = kfs.last?.focusY ?? 0.5
        Task { @MainActor [weak self] in
            let meta = await FerroCaptureAppModel.loadVideoMetadata(url: url)
            guard let self, self.activeVideoURL == url else { return }
            guard let srcW = meta.width, let srcH = meta.height else {
                self.statusNotice = "Could not read video track dimensions for 9:16 reframe"
                return
            }
            let crop = DynamicReframer.vertical9x16(
                sourceWidth: srcW,
                sourceHeight: srcH,
                focusX: focusX,
                focusY: focusY
            )
            let normalized = DynamicReframer.normalizedCrop(
                sourceWidth: srcW,
                sourceHeight: srcH,
                targetAspect: 9.0 / 16.0,
                focusX: focusX,
                focusY: focusY
            )
            self.videoReframeCropNormalized = normalized
            self.videoReframeSummary = "9:16 crop: \(crop.width)×\(crop.height) @ (\(crop.x), \(crop.y)) from \(srcW)×\(srcH)"
            self.statusNotice = self.videoReframeSummary
        }
    }

    func generateCaptions() {
        guard let url = activeVideoURL else {
            let events = recorder.recordedCursorEvents()
            let cues = OnDeviceCaptionRecognizer.buildFallbackCues(from: events)
            statusNotice = cues.isEmpty
                ? "Record or open a video clip first to generate captions"
                : "Generated \(cues.count) caption cue(s) from click telemetry"
            return
        }
        let events = recorder.recordedCursorEvents()
        statusNotice = "Transcribing captions on-device…"
        Task { [weak self] in
            let cues = await OnDeviceCaptionRecognizer.transcribe(sourceURL: url, telemetryFallback: events)
            await MainActor.run {
                guard let self else { return }
                if cues.isEmpty {
                    self.statusNotice = "No speech or click telemetry cues detected"
                } else {
                    let srt = SrtCaptionGenerator.formatSrt(cues: cues)
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(srt, forType: .string)
                    self.statusNotice = "Generated \(cues.count) on-device caption cue(s) (copied .srt)"
                }
            }
        }
    }

    func removeSilence() {
        guard let url = activeVideoURL else {
            statusNotice = "Record or open a video clip first to detect silence"
            return
        }
        let currentTimeline = clipTimeline
        statusNotice = "Analyzing audio track for silent pauses…"
        Task { [weak self] in
            do {
                let result = try await SilenceDetector.detectAndTrim(
                    sourceURL: url,
                    initialTimeline: currentTimeline
                )
                await MainActor.run {
                    guard let self else { return }
                    self.clipTimeline = result.timeline
                    if result.intervalCount == 0 {
                        self.statusNotice = "No silent pauses detected above threshold"
                    } else {
                        let secs = String(format: "%.1f", result.removedSeconds)
                        self.statusNotice = "Trimmed \(result.intervalCount) silent pause(s) (\(secs)s removed non-destructively)"
                    }
                }
            } catch {
                await MainActor.run {
                    self?.statusNotice = error.localizedDescription
                }
            }
        }
    }

    func addVideoZoomKeyframe() {
        let t = videoPlayheadFraction * clipTimeline.sourceDurationSec
        cursorTelemetry.recordClick(timestampSec: t, normX: 0.52, normY: 0.48)
        videoZoomKeyframes.append("1.6×")
        statusNotice = "Added Auto-Zoom keyframe at \(Int(t))s (\(videoZoomKeyframes.count) total)"
    }

    func splitTimelineClip() {
        let t = videoPlayheadFraction * clipTimeline.sourceDurationSec
        let before = clipTimeline.segments.count
        let updated = clipTimeline.split(at: t)
        clipTimeline = updated
        statusNotice = updated.segments.count > before
            ? "Split video clip at \(Int(t))s (\(updated.segments.count) segments)"
            : "Move playhead away from clip edges to split"
    }

    func exportCaptionsSrt() {
        guard let url = activeVideoURL else {
            let events = recorder.recordedCursorEvents()
            let cues = OnDeviceCaptionRecognizer.buildFallbackCues(from: events)
            guard !cues.isEmpty else {
                statusNotice = "Record or open a video clip first to export .srt captions"
                return
            }
            let srt = SrtCaptionGenerator.formatSrt(cues: cues)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(srt, forType: .string)
            statusNotice = "Copied \(cues.count) .srt caption cue(s) to clipboard"
            return
        }
        let events = recorder.recordedCursorEvents()
        Task { [weak self] in
            let cues = await OnDeviceCaptionRecognizer.transcribe(sourceURL: url, telemetryFallback: events)
            await MainActor.run {
                guard let self else { return }
                guard !cues.isEmpty else {
                    self.statusNotice = "No captions available to export"
                    return
                }
                let srt = SrtCaptionGenerator.formatSrt(cues: cues)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(srt, forType: .string)
                self.statusNotice = "Copied \(cues.count) .srt caption cue(s) to clipboard"
            }
        }
    }

    func exportVideoStudio(forcedFormat: VideoExportFormat? = nil) {
        guard let sourceURL = activeVideoURL else {
            statusNotice = "Record or open a video clip first"
            return
        }
        guard let vault else { return }
        let format: VideoExportFormat = forcedFormat ?? {
            let lower = videoExportFormat.lowercased()
            if lower.contains("gif") { return .smartGif }
            if lower.contains("hevc") || lower.contains("mov") { return .movHevc }
            return .mp4H264
        }()
        let gifPreset: GifPreset? = {
            if videoSizeTarget.contains("Slack") { return .slack }
            if videoSizeTarget.contains("Discord") { return .discord }
            if videoSizeTarget.contains("GitHub") { return .github }
            return format == .smartGif ? .github : nil
        }()
        let targetMaxBytes = VideoExporter.maxBytes(forSizeTargetLabel: videoSizeTarget)
        let ext = format.fileExtension
        let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "video-export", ext: ext)
        let outURL = vault.rootDirectory.appendingPathComponent(name)
        let timeline = clipTimeline
        let crop: CGRect? = videoReframeCropNormalized
        let zoomKfs: [AutoZoomKeyframe] = videoAutoZoom
            ? (recorder.cursorTelemetry.generateAutoZoomKeyframes() + cursorTelemetry.generateAutoZoomKeyframes())
            : []
        let smoothing = videoCursorSmoothing
        let motionBlur = videoMotionBlur
        statusNotice = "Exporting \(name)…"
        Task { [weak self] in
            do {
                let res = try await VideoExporter.export(
                    sourceURL: sourceURL,
                    to: outURL,
                    timeline: timeline,
                    format: format,
                    sizeTarget: gifPreset,
                    reframeCrop: crop,
                    autoZoomKeyframes: zoomKfs,
                    cursorSmoothing: smoothing,
                    motionBlur: motionBlur,
                    targetMaxBytes: targetMaxBytes
                )
                let entry = try vault.recordEntry(
                    fileName: name,
                    filePath: outURL.path,
                    mediaType: format == .smartGif ? .gif : .video,
                    width: res.width,
                    height: res.height,
                    byteCount: Int(res.byteCount),
                    appName: "FerroCapture Studio",
                    ocrText: "Exported \(format.rawValue.uppercased()) (\(String(format: "%.1f", res.durationSec))s)"
                )
                let refreshed = vault.allEntries()
                await MainActor.run {
                    guard let self else { return }
                    self.vaultEntries = refreshed
                    self.statusNotice = "Exported \(name) (\(CaptureEngine.formatByteCount(Int(res.byteCount))))"
                    self.presentQuickShelf(for: entry)
                    self.onTrayStateChanged?()
                }
            } catch {
                await MainActor.run {
                    self?.statusNotice = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Settings Actions (Storage, OAuth PKCE, Keychain & MCP Policy)

    func chooseLocalVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Vault Folder"
        if panel.runModal() == .OK, let url = panel.url {
            localVaultPath = url.path
            if let newVault = try? LocalVaultStore(rootDirectory: url) {
                vault = newVault
                vaultEntries = newVault.allEntries()
            }
            oauthStatusMessage = "Local Vault path set: \(localVaultPathDisplay)"
        }
    }

    func openICloudFolder() {
        let dir = StorageProviderCatalog.icloudDriveDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
        oauthStatusMessage = "Opened iCloud Drive folder: \(dir.lastPathComponent)"
    }

    func toggleConfigureProvider(_ id: StorageProviderId) {
        if configuringProviderId == id {
            configuringProviderId = nil
            return
        }
        managingProviderId = nil
        configuringProviderId = id
        let existing = connectionStore.connection(for: id)
        providerEndpointInput = existing?.endpointURL ?? ""
        providerBucketOrFolderInput = existing?.bucketName ?? existing?.destinationPath ?? (id == .s3 ? "" : "/FerroCapture")
        providerRegionInput = existing?.region ?? "us-east-1"
        providerCdnInput = existing?.cdnBaseURL ?? ""
        providerIdentityInput = existing?.accountLabel ?? ""
        providerSecretInput = ""
    }

    func toggleManageProvider(_ id: StorageProviderId) {
        configuringProviderId = nil
        managingProviderId = (managingProviderId == id) ? nil : id
    }

    func saveProviderConfiguration(for providerId: StorageProviderId) {
        do {
            _ = try oauthOrchestrator.saveCustomCredentials(
                providerId: providerId,
                endpointURL: providerEndpointInput,
                destinationOrBucket: providerBucketOrFolderInput,
                region: providerId == .s3 ? providerRegionInput : nil,
                cdnBaseURL: providerId == .s3 ? providerCdnInput : nil,
                identity: providerIdentityInput,
                secret: providerSecretInput
            )
            providerSecretInput = ""
            connectedProviders = oauthOrchestrator.connectedProviderIds()
            oauthStatusMessage = "Saved \(providerId.rawValue) credentials securely in macOS Keychain."
            testProvider(providerId)
        } catch {
            oauthStatusMessage = error.localizedDescription
        }
    }

    func disconnectProvider(_ providerId: StorageProviderId) {
        oauthOrchestrator.disconnect(providerId: providerId)
        connectedProviders = oauthOrchestrator.connectedProviderIds()
        managingProviderId = nil
        configuringProviderId = nil
        oauthStatusMessage = "Disconnected \(providerId.rawValue) and cleared Keychain entry."
    }

    func testProvider(_ providerId: StorageProviderId) {
        isTestingProvider = true
        let orch = oauthOrchestrator
        let vaultDir = URL(fileURLWithPath: localVaultPath)
        let count = vaultEntries.count
        Task { [weak self] in
            let health = await orch.testProviderHealth(
                providerId: providerId,
                localVaultDirectory: vaultDir,
                vaultItemCount: count
            )
            await MainActor.run {
                self?.isTestingProvider = false
                self?.oauthStatusMessage = "\(health.statusLabel) — \(health.detail)"
            }
        }
    }

    func testDefaultStorageProvider() {
        let target: StorageProviderId = connectedProviders.contains(defaultProvider) ? defaultProvider : .local
        testProvider(target)
    }

    func retryPendingUploads() {
        let retried = uploadService.retryPendingQueue(isOnline: true)
        pendingUploadsCount = uploadService.queuedCount()
        oauthStatusMessage = retried.isEmpty
            ? "Offline upload queue is empty."
            : "Retried \(retried.count) queued upload(s)."
    }

    func setDefaultProvider(_ providerId: StorageProviderId) {
        defaultProvider = providerId
        let name = providers.first { $0.id == providerId }?.displayName ?? providerId.rawValue
        oauthStatusMessage = "Default storage provider set to \(name)."
        onTrayStateChanged?()
    }

    func loadCustomOAuthOverrideInputs(for providerId: StorageProviderId) {
        customClientIdOverride = oauthOrchestrator.readCustomOAuthClientId(for: providerId) ?? ""
        customClientSecretOverride = ""
        hasStoredCustomClientSecret = oauthOrchestrator.readCustomOAuthClientSecret(for: providerId) != nil
    }

    func saveCustomOAuthOverride() {
        let providerId = storageOverrideProvider
        let name = providers.first { $0.id == providerId }?.displayName ?? providerId.rawValue
        let trimmedId = customClientIdOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = customClientSecretOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretToSave: String? = trimmedSecret.isEmpty
            ? oauthOrchestrator.readCustomOAuthClientSecret(for: providerId)
            : trimmedSecret
        do {
            try oauthOrchestrator.saveCustomOAuthOverride(
                for: providerId,
                clientId: trimmedId,
                clientSecret: secretToSave
            )
            customClientSecretOverride = ""
            hasStoredCustomClientSecret = oauthOrchestrator.readCustomOAuthClientSecret(for: providerId) != nil
            oauthStatusMessage = trimmedId.isEmpty
                ? "Cleared custom Client ID override for \(name)."
                : "Saved custom OAuth override for \(name) (secret stored in macOS Keychain)."
        } catch {
            oauthStatusMessage = error.localizedDescription
        }
    }

    func clearCustomOAuthOverride() {
        let providerId = storageOverrideProvider
        let name = providers.first { $0.id == providerId }?.displayName ?? providerId.rawValue
        oauthOrchestrator.clearCustomOAuthOverride(for: providerId)
        customClientIdOverride = ""
        customClientSecretOverride = ""
        hasStoredCustomClientSecret = false
        oauthStatusMessage = "Cleared custom OAuth override for \(name)."
    }

    func oauthConfigStatus(for providerId: StorageProviderId) -> (label: String, isConfigured: Bool) {
        if let creds = oauthOrchestrator.resolvedCredentials(for: providerId) {
            return ("\(creds.source.rawValue) configured", true)
        }
        return ("Not configured", false)
    }

    func beginOAuthSignIn(for provider: StorageProviderDescriptor) {
        guard provider.authKind == .oauthPkce else {
            oauthStatusMessage = "\(provider.displayName): use Configure to enter server credentials."
            return
        }
        let orch = oauthOrchestrator
        let typedId = (storageOverrideProvider == provider.id)
            ? customClientIdOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let typedSecret = (storageOverrideProvider == provider.id)
            ? customClientSecretOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let effectiveId: String? = typedId.isEmpty ? nil : typedId
        let effectiveSecret: String? = typedSecret.isEmpty ? nil : typedSecret
        isSigningInProvider = provider.id
        oauthStatusMessage = "Starting OAuth 2.0 PKCE (S256) sign-in for \(provider.displayName)…"
        let onSession: @Sendable (OAuthSignInSessionInfo) -> Void = { [weak self] session in
            Task { @MainActor [weak self] in
                self?.oauthStatusMessage = "Opened browser for \(provider.displayName) (loopback 127.0.0.1:\(session.redirectPort))"
            }
        }
        Task { [weak self] in
            do {
                let conn = try await orch.signIn(
                    provider: provider,
                    customClientId: effectiveId,
                    customClientSecret: effectiveSecret,
                    onSessionReady: onSession
                )
                await MainActor.run {
                    guard let self else { return }
                    self.isSigningInProvider = nil
                    if self.storageOverrideProvider == provider.id {
                        self.customClientSecretOverride = ""
                        self.hasStoredCustomClientSecret = orch.readCustomOAuthClientSecret(for: provider.id) != nil
                    }
                    self.connectedProviders = orch.connectedProviderIds()
                    self.oauthStatusMessage = "Connected \(provider.displayName) as \(conn.accountLabel) — token stored securely in macOS Keychain."
                }
            } catch {
                await MainActor.run {
                    self?.isSigningInProvider = nil
                    self?.oauthStatusMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelOAuthSignIn(for providerId: StorageProviderId) {
        oauthOrchestrator.cancelSignIn(for: providerId)
        isSigningInProvider = nil
        oauthStatusMessage = "Cancelled OAuth sign-in for \(providerId.rawValue)."
    }

    // MARK: - MCP Policy & JSONL Audit Log

    private func policyURL(in stateDir: URL) -> URL {
        stateDir.appendingPathComponent("mcp-policy.json")
    }

    private func loadPersistedPolicy(from stateDir: URL) {
        guard let data = try? Data(contentsOf: policyURL(in: stateDir)),
              let decoded = try? JSONDecoder().decode(McpPolicyConfig.self, from: data) else {
            return
        }
        mcpPolicy = decoded
    }

    private func persistMcpPolicy() {
        let dir = vault?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        if let data = try? JSONEncoder().encode(mcpPolicy) {
            try? data.write(to: policyURL(in: dir), options: .atomic)
        }
    }

    func toggleMcpAutoRedactPii() {
        mcpPolicy.autoRedactPii.toggle()
        persistMcpPolicy()
    }

    func toggleMcpPulseTray() {
        mcpPolicy.pulseTrayOnActivity.toggle()
        persistMcpPolicy()
    }

    func toggleMcpAllowUpload() {
        mcpPolicy.allowUpload.toggle()
        persistMcpPolicy()
    }

    func toggleMcpAllowAv() {
        mcpPolicy.allowAv.toggle()
        persistMcpPolicy()
    }

    func reloadAuditLog() {
        let dir = vault?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        let url = dir.appendingPathComponent("audit.jsonl")
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            auditLog = Self.seedAuditEntries
            return
        }
        let decoder = JSONDecoder()
        let lines = data.split(separator: 0x0A)
        var parsed: [AuditLogEntry] = []
        parsed.reserveCapacity(min(50, lines.count))
        for rawLine in lines.reversed() {
            if parsed.count >= 50 { break }
            if let entry = try? decoder.decode(AuditLogEntry.self, from: Data(rawLine)) {
                parsed.append(entry)
            }
        }
        auditLog = parsed.isEmpty ? Self.seedAuditEntries : parsed
    }

    func copyMcpConfig() {
        let snippet = """
        {
          "mcpServers": {
            "ferro-capture": {
              "command": "ferro-capture",
              "args": ["mcp"]
            }
          }
        }
        """
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snippet, forType: .string)
        oauthStatusMessage = "Copied ferro-capture stdio MCP config JSON to clipboard."
    }

    // MARK: - Studio Export & Pin

    func exportImageStudio() {
        let anns = studioAnnotations
        var mutableCfg = beautifier
        mutableCfg.dropShadow = min(1.0, max(0.0, studioDropShadow / 100.0))
        mutableCfg.aspectRatio = StudioAspectRatio.from(displayLabel: studioAspectRatio)
        let cfg = mutableCfg
        let vaultRef = vault
        let sourcePath = activeStudioImagePath
        let cropNorm = studioCropNormalized
        let scale = studioExportScale.contains("1") ? 1.0 : 2.0
        let fmt = ImageStudioRenderer.ExportFormat.from(displayLabel: studioExportFormat)
        Task { @MainActor [weak self] in
            struct StudioExportOutput: Sendable {
                let data: Data
                let ext: String
                let width: Int
                let height: Int
                let isFallback: Bool
                let fileName: String
                let savedPath: String?
                let entries: [VaultEntry]
            }
            let output = await Task.detached(priority: .userInitiated) { () -> StudioExportOutput? in
                let loadedSource = sourcePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
                guard let src = loadedSource ?? ImageStudioRenderer.makePreviewCardImage(width: 960, height: 540),
                      let rendered = ImageStudioRenderer.render(
                          source: src,
                          annotations: anns,
                          config: cfg,
                          cropNormalized: cropNorm,
                          scale: scale
                      ),
                      let encoded = ImageStudioRenderer.encodeWithMetadata(rendered, format: fmt) else {
                    return nil
                }
                let ext = encoded.fileExtension
                let fileName = LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "studio-export", ext: ext)
                var savedPath: String?
                if let v = vaultRef {
                    let url = v.rootDirectory.appendingPathComponent(fileName)
                    try? encoded.data.write(to: url, options: .atomic)
                    savedPath = url.path
                    _ = try? v.recordEntry(
                        fileName: fileName,
                        filePath: url.path,
                        mediaType: .image,
                        width: rendered.width,
                        height: rendered.height,
                        byteCount: encoded.data.count,
                        appName: "FerroCapture Studio",
                        ocrText: "Exported with \(anns.count) vector layers"
                    )
                }
                let entries = vaultRef?.allEntries() ?? []
                return StudioExportOutput(
                    data: encoded.data,
                    ext: ext,
                    width: rendered.width,
                    height: rendered.height,
                    isFallback: encoded.isFallback,
                    fileName: fileName,
                    savedPath: savedPath,
                    entries: entries
                )
            }.value
            guard let output else { return }
            if fmt == .png {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setData(output.data, forType: .png)
            }
            self?.vaultEntries = output.entries
            let fallbackNote = output.isFallback ? " (fallback \(output.ext.uppercased()))" : ""
            self?.lastExportSummary = "Exported \(output.width)×\(output.height) \(output.ext.uppercased())\(fallbackNote) (\(output.data.count / 1024) KB)"
            self?.statusNotice = output.savedPath != nil ? "Saved \(output.fileName)" : (self?.lastExportSummary ?? "")
            self?.onTrayStateChanged?()
        }
    }

    func showPinPreview() {
        let pb = NSPasteboard.general
        if let activePath = activeStudioImagePath, let img = NSImage(contentsOfFile: activePath) {
            let name = (activePath as NSString).lastPathComponent
            let ocr = vaultEntries.first(where: { $0.filePath == activePath })?.ocrText ?? ""
            overlays.showPinWindow(title: name, ocrText: ocr, theme: theme, image: img)
            statusNotice = "Pinned \(name) (\(overlays.activePinCount) active)"
            return
        }
        if let latest = vaultEntries.first(where: { $0.mediaType == .image && $0.filePath != nil }),
           let path = latest.filePath,
           let img = NSImage(contentsOfFile: path) {
            overlays.showPinWindow(title: latest.fileName, ocrText: latest.ocrText, theme: theme, image: img)
            statusNotice = "Pinned \(latest.fileName) (\(overlays.activePinCount) active)"
            return
        }
        if let clipImg = NSImage(pasteboard: pb) {
            let clipText = pb.string(forType: .string) ?? ""
            overlays.showPinWindow(title: "Clipboard", ocrText: clipText, theme: theme, image: clipImg)
            statusNotice = "Pinned clipboard image (\(overlays.activePinCount) active)"
            return
        }
        let clipText = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !clipText.isEmpty {
            overlays.showPinWindow(title: "Clipboard Text", ocrText: clipText, theme: theme)
            statusNotice = "Pinned clipboard text (\(overlays.activePinCount) active)"
            return
        }
        statusNotice = "No active image, vault capture, or clipboard content to pin"
    }

    func shutdown() {
        activeAiTask?.cancel()
        recordingTimerTask?.cancel()
        scrollAutoTask?.cancel()
        recorder.setCursorEventHandler(nil)
        overlays.dismissRecordingHuds()
        overlays.dismissCountdownOverlay()
        overlays.dismissWebcamBubble()
        overlays.dismissPresenterOverlay()
        overlays.dismissPixelRulerOverlay()
        let rec = recorder
        Task.detached {
            await rec.stopReplayMonitoring()
        }
        sendCoreCommand(#"{"op":"quit"}"#)
        coreProcess?.terminate()
    }

    // MARK: - Pure-Ferro Subprocess Wiring (`ferro-capture-core`)

    private func resolveCoreBinaryURL() -> URL? {
        if let env = ProcessInfo.processInfo.environment["FERRO_CAPTURE_CORE_BIN"],
           FileManager.default.isExecutableFile(atPath: env) {
            return URL(fileURLWithPath: env)
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("ferro-capture-core"),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/ferro-capture-core")
        if FileManager.default.isExecutableFile(atPath: dev.path) {
            return dev
        }
        return nil
    }

    private func bootCoreBridge() {
        guard let url = resolveCoreBinaryURL() else { return }
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = url
        proc.arguments = ["--stdio", "--screen", activeScreen, "--theme", theme.id]
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            coreProcess = proc
            coreStdin = inPipe.fileHandleForWriting
            coreStdout = outPipe.fileHandleForReading
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                _ = handle.availableData
            }
        } catch {
            coreProcess = nil
        }
    }

    private func sendCoreCommand(_ jsonLine: String) {
        guard let fh = coreStdin, let data = (jsonLine + "\n").data(using: .utf8) else { return }
        try? fh.write(contentsOf: data)
    }
}

private struct PersistedHotkeyProfile: Codable {
    let preset: HotkeyPreset
    let bindings: [HotkeyBinding]
}
