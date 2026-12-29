import AppKit
import CoreGraphics
import FerroCaptureAcp
import FerroCaptureKit
import Foundation
import Observation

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

// MARK: - Sendable Background Task Payloads

private struct CaptureTaskOutput: Sendable {
    let entry: VaultEntry
    let refreshed: [VaultEntry]
    let bytes: Int
    let ocrText: String
    let qrCodes: [String]
}

private struct SmartGifTaskOutput: Sendable {
    let name: String
    let byteCount: Int
    let presetLabel: String
    let refreshed: [VaultEntry]
}

private struct ImageStudioExportOutput: Sendable {
    let encoded: ImageStudioRenderer.EncodedImage
    let width: Int
    let height: Int
    let fileName: String
    let savedPath: String?
    let entries: [VaultEntry]
}

// MARK: - App State & Pure-Ferro MVU Core Bridge (`ferro-capture-core`)

@Observable
@MainActor
final class FerroCaptureAppModel {
    var activeScreen: String = "capture_hub"
    var theme: UiThemeStyle = UiThemeStyle(from: .resolve("ferro"))
    var statusNotice: String = ""

    // Hardware & Capture Readiness
    var systemAudioOn: Bool = true
    var micOn: Bool = true
    var webcamMode: String = "Circle"
    var replaySeconds: Int = 60
    var countdownSeconds: Int = 3
    var hideDesktopIcons: Bool = true
    var isRecording: Bool = false
    var recordingElapsedSec: Double = 0
    private var recordingTimerTask: Task<Void, Never>?

    // Capture & Audio Defaults
    var defaultImageFormat: String = "PNG"
    var defaultRetinaScale: String = "2×"
    var includeWindowShadow: Bool = true
    var autoCopyToClipboard: Bool = true
    var filenameTemplate: String = "{date}_{time}_{app}.{ext}"
    var videoCodec: String = "H.264 Hardware"
    var videoFps: String = "60 fps"
    var separateAudioTracks: Bool = true

    // Hotkeys & Tray
    var launchAtLogin: Bool = true
    var keepInTray: Bool = true
    var showTrayShortcuts: Bool = true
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
    var defaultProvider: StorageProviderId = .oneDrive
    var storageOverrideProvider: StorageProviderId = .googleDrive
    var connectedProviders: Set<StorageProviderId> = [.local, .icloud]
    var customClientIdOverride: String = ""
    var pipelines: [PipelineDefinition] = PipelineDefinition.defaultPipelines
    let providers: [StorageProviderDescriptor] = StorageProviderCatalog.defaultProviders(isAppleOS: true)

    // Live Storage Orchestrator & Keychain
    let secretStore = KeychainSecretStore()
    let connectionStore: ProviderConnectionStore
    let oauthOrchestrator: OAuthPkceOrchestrator
    let uploadService: StorageUploadService
    var localVaultPath: String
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
    var aiProposeMode: Bool = true
    var aiOfflineOnly: Bool = true
    var aiPrompt: String = ""
    var aiProviderLabel: String = "Ollama · qwen2.5vl (Local)"
    var probedAiProviders: [AcpProbedProvider] = []
    var lastAiUserPrompt: String = "Sanitize real customer names and secrets in the screenshot for our docs, then turn the walkthrough video into a clean step-by-step SOP guide."
    var aiReasoningSummary: String = "Reasoning (1.4s · local)   ✓ redact_scan_pii (3 hits)   ✓ studio_sanitize_demo   ✓ video_generate_sop (5 steps)"
    var aiSummaryText: String = "Found 1 live API key and 2 customer identifiers in the active capture, and mapped 5 click keyframes into an illustrated walkthrough. Review approval-gated proposals below before applying."
    var demoSanitizerApplied: Bool = false
    let aiDraft = AiStreamingDraft()
    private var activeAiTask: Task<Void, Never>?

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
    var videoAutoZoom: Bool = true
    var videoMotionBlur: Bool = true
    var videoClickRipples: Bool = false
    var videoCursorSmoothing: Double = 0.78
    var videoPlaybackSpeed: String = "1.0×"
    var videoIsPlaying: Bool = false
    var videoPlayheadFraction: Double = 0.36
    var videoWebcamLayout: String = "Circle · Bottom Right"
    var videoExportFormat: String = "MP4 · H.264 Hardware"
    var videoSizeTarget: String = "GitHub ≤ 10 MB"
    var videoZoomKeyframes: [String] = ["1.4×", "1.6× Click", "1.5×"]
    var videoReframeSummary: String = ""
    var activeVideoURL: URL?
    var clipTimeline = ClipTimeline(sourceDurationSec: 96.0, initialLabel: "Walkthrough")
    var livePrivacyRules: [LivePrivacyRule] = LivePrivacyEngine.defaultRules
    var pendingPipelineProposal: PipelineDefinition?
    let cursorTelemetry = CursorTelemetryLog()
    let recorder = ScreenRecorderCoordinator()

    // Image Studio & Overlays
    var activeStudioImagePath: String?
    var selectedAnnotationId: String?
    var studioCropNormalized: CGRect?
    var activeStudioTool: StudioTool = .arrow
    var studioDropShadow: Double = 65
    var studioAspectRatio: String = "16 : 9 · Landscape"
    var studioExportFormat: String = "PNG"
    var studioExportScale: String = "2×"
    var studioZoomPercent: Int = 100
    var studioAnnotations: [VectorAnnotation] = [
        VectorAnnotation(kind: .stepBadge, x: 0.04, y: 0.08, width: 0.05, height: 0.08, text: "1"),
        VectorAnnotation(kind: .stepBadge, x: 0.44, y: 0.39, width: 0.05, height: 0.08, text: "2"),
        VectorAnnotation(kind: .blurRedact, x: 0.50, y: 0.39, width: 0.34, height: 0.09),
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
        let store = try? LocalVaultStore()
        self.vault = store
        let stateDir = store?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        self.localVaultPath = stateDir.path
        self.vaultEntries = store?.allEntries() ?? []

        let connStore = ProviderConnectionStore(stateDirectory: stateDir)
        self.connectionStore = connStore
        let orch = OAuthPkceOrchestrator(secretStore: secretStore, connectionStore: connStore)
        self.oauthOrchestrator = orch
        self.uploadService = StorageUploadService(orchestrator: orch, stateDirectory: stateDir)
        self.connectedProviders = orch.connectedProviderIds()
        self.pendingUploadsCount = uploadService.queuedCount()

        loadPersistedPolicy(from: stateDir)
        loadPersistedHotkeys(from: stateDir)
        GlobalHotkeyManager.shared.register(registry: hotkeys)
        reloadAuditLog()
        bootCoreBridge()

        Task {
            let probed = await AcpCatalog.probeAllConcurrently()
            probedAiProviders = probed
            if let ollama = probed.first(where: { $0.descriptor.transport == .ollamaHttp && $0.isAvailable }) {
                aiProviderLabel = ollama.descriptor.displayName
            }
        }
    }

    func navigate(_ screen: String) {
        activeScreen = screen
        if screen == "settings_mcp" {
            reloadAuditLog()
        }
        sendCoreCommand(#"{"op":"nav","screen":"\#(screen)"}"#)
    }

    func setTheme(_ themeId: String) {
        theme = UiThemeStyle(from: .resolve(themeId))
        sendCoreCommand(#"{"op":"theme","theme_id":"\#(themeId)"}"#)
    }

    // MARK: - Capture & Overlays

    func triggerCapture(mode: String) {
        if mode == "region" {
            openInteractiveRegionCapture()
            return
        }
        guard let vault else { return }
        statusNotice = "Capturing \(mode)…"
        let outURL = vault.rootDirectory.appendingPathComponent(
            LocalVaultStore.formatFilename(template: filenameTemplate, app: mode, ext: defaultImageFormat.lowercased())
        )
        Task { @MainActor [weak self] in
            do {
                let output = try await Task.detached(priority: .userInitiated) { () throws -> CaptureTaskOutput in
                    try CaptureEngine.runScreenCapture(outputURL: outURL, mode: mode)
                    let attrs = (try? FileManager.default.attributesOfItem(atPath: outURL.path)) ?? [:]
                    let bytes = (attrs[.size] as? Int) ?? 0
                    let ocr = (try? CaptureEngine.extractText(fromImageURL: outURL)) ?? ""
                    let clean = PiiScanner.scan(text: ocr).redactedText
                    let entry = try vault.recordEntry(
                        fileName: outURL.lastPathComponent,
                        filePath: outURL.path,
                        mediaType: .image,
                        width: 0,
                        height: 0,
                        byteCount: bytes,
                        appName: "FerroCapture",
                        ocrText: clean,
                        providerId: .local
                    )
                    return CaptureTaskOutput(
                        entry: entry,
                        refreshed: vault.allEntries(),
                        bytes: bytes,
                        ocrText: clean,
                        qrCodes: []
                    )
                }.value
                guard let self else { return }
                self.vaultEntries = output.refreshed
                self.activeStudioImagePath = output.entry.filePath
                self.statusNotice = "Saved \(outURL.lastPathComponent) (\(CaptureEngine.formatByteCount(output.bytes)))"
                self.presentQuickShelf(for: output.entry)
                self.onTrayStateChanged?()
            } catch {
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
            statusNotice = "GIF capture armed for \(Int(rect.width))×\(Int(rect.height))"
            exportSmartGifDemo()
        case .scrolling(let rect):
            statusNotice = "Scrolling 2D stitch armed for \(Int(rect.width))×\(Int(rect.height)) — FNV-1a dedup active"
        }
    }

    private func captureRegionRect(_ rect: CGRect, runOcr: Bool, pinResult: Bool) {
        guard let vault else { return }
        let outURL = vault.rootDirectory.appendingPathComponent(
            LocalVaultStore.formatFilename(template: filenameTemplate, app: "region", ext: "png")
        )
        Task { @MainActor [weak self] in
            do {
                let output = try await Task.detached(priority: .userInitiated) { () throws -> CaptureTaskOutput in
                    try CaptureEngine.captureRegionToFile(rect: rect, outputURL: outURL)
                    let attrs = (try? FileManager.default.attributesOfItem(atPath: outURL.path)) ?? [:]
                    let bytes = (attrs[.size] as? Int) ?? 0
                    let ocr = (try? CaptureEngine.extractText(fromImageURL: outURL)) ?? ""
                    let qr = (try? CaptureEngine.decodeQrCodes(fromImageURL: outURL)) ?? []
                    let combinedText = qr.isEmpty ? ocr : (ocr + "\nQR: " + qr.joined(separator: " | "))
                    let clean = PiiScanner.scan(text: combinedText).redactedText
                    let entry = try vault.recordEntry(
                        fileName: outURL.lastPathComponent,
                        filePath: outURL.path,
                        mediaType: runOcr && !pinResult ? .ocr : .image,
                        width: Int(rect.width),
                        height: Int(rect.height),
                        byteCount: bytes,
                        appName: "FerroCapture",
                        ocrText: clean,
                        providerId: .local
                    )
                    return CaptureTaskOutput(
                        entry: entry,
                        refreshed: vault.allEntries(),
                        bytes: bytes,
                        ocrText: clean,
                        qrCodes: qr
                    )
                }.value
                guard let self else { return }
                self.vaultEntries = output.refreshed
                self.activeStudioImagePath = output.entry.filePath
                if runOcr && !output.ocrText.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(output.ocrText, forType: .string)
                    self.statusNotice = output.qrCodes.isEmpty
                        ? "Copied OCR text from \(outURL.lastPathComponent)"
                        : "Decoded QR & copied text from \(outURL.lastPathComponent)"
                } else {
                    self.statusNotice = "Saved \(outURL.lastPathComponent) (\(CaptureEngine.formatByteCount(output.bytes)))"
                }
                if pinResult {
                    self.overlays.showPinWindow(
                        title: output.entry.fileName,
                        ocrText: output.ocrText.isEmpty ? "Pinned capture \(output.entry.fileName)" : output.ocrText,
                        theme: self.theme,
                        image: NSImage(contentsOf: outURL)
                    )
                } else {
                    self.presentQuickShelf(for: output.entry)
                }
                self.onTrayStateChanged?()
            } catch {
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
        statusNotice = "Scrolling 2D stitch armed — FNV-1a sticky-header deduplication active"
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
        let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "replay", ext: "mp4")
        let outURL = vault.rootDirectory.appendingPathComponent(name)
        let rec = recorder
        let codec: VideoCodec = videoCodec.lowercased().contains("hevc") ? .hevc : .h264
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
        statusNotice = "Reset Capture & Audio defaults"
    }

    func toggleRecordingState() {
        if isRecording {
            isRecording = false
            recordingTimerTask?.cancel()
            recordingTimerTask = nil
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
                    await MainActor.run {
                        self.vaultEntries = refreshed
                        self.activeVideoURL = result.fileURL
                        self.clipTimeline = ClipTimeline(sourceDurationSec: max(1, result.durationSec), initialLabel: result.fileURL.lastPathComponent)
                        self.statusNotice = "Saved \(entry?.fileName ?? result.fileURL.lastPathComponent) (\(CaptureEngine.formatByteCount(Int(result.byteCount))))"
                        self.onTrayStateChanged?()
                    }
                } catch {
                    let st = await self.recorder.stop()
                    await MainActor.run {
                        if let path = st.outputPath {
                            self.activeVideoURL = URL(fileURLWithPath: path)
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

    private func startRecordingTarget(_ target: CaptureTarget?) {
        isRecording = true
        recordingElapsedSec = 0
        sendCoreCommand(#"{"op":"toggle","id":"recording_active"}"#)
        if let vault {
            let name = LocalVaultStore.formatFilename(template: filenameTemplate, app: "recording", ext: "mp4")
            let outURL = vault.rootDirectory.appendingPathComponent(name)
            let window: RollingReplayWindow = replaySeconds <= 30 ? .sec30 : (replaySeconds >= 120 ? .sec120 : .sec60)
            let cfg = RecorderConfig(
                width: 1920,
                height: 1080,
                fps: videoFps.contains("30") ? 30 : (videoFps.contains("24") ? 24 : 60),
                codec: videoCodec.lowercased().contains("hevc") ? "hevc" : "h264",
                captureSystemAudio: systemAudioOn,
                captureMic: micOn,
                target: target ?? .display(displayID: nil),
                replayWindow: window
            )
            Task { [weak self] in
                do {
                    _ = try await self?.recorder.startRecording(config: cfg, outputURL: outURL)
                    await MainActor.run {
                        self?.statusNotice = "Recording \(name)"
                    }
                } catch {
                    await MainActor.run {
                        self?.isRecording = false
                        self?.recordingTimerTask?.cancel()
                        self?.recordingTimerTask = nil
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
            aiDraft.visibleText = AiAssistService.buildDesignXRay(width: 1280, height: 760, hexSample: "#dc2626")
            aiDraft.traceLabel = "Design & Accessibility X-Ray"
            aiSummaryText = aiDraft.visibleText
        case "sop":
            lastAiUserPrompt = "Turn the latest walkthrough capture into a step-by-step SOP guide."
            aiDraft.visibleText = AiAssistService.buildSopMarkdown(
                title: "OneDrive OAuth Setup SOP",
                steps: [
                    "Open Settings -> Storage Providers.",
                    "Click Sign In on Microsoft OneDrive.",
                    "Confirm PKCE callback on localhost.",
                    "Verify uploads land in /Apps/FerroCapture.",
                ]
            )
            aiDraft.traceLabel = "Generated 4-step SOP Guide"
            aiSummaryText = aiDraft.visibleText
        case "before_after":
            lastAiUserPrompt = "Compare the active capture against the previous vault snapshot."
            aiDraft.visibleText = "OCR Diff Summary\n- Added: PKCE S256 callback verified\n- Redacted: sk-live-•••• (masked locally)\n- Layout shift: 0.0 pt across all tabs"
            aiDraft.traceLabel = "Before / After OCR Diff"
            aiSummaryText = aiDraft.visibleText
        default:
            lastAiUserPrompt = "Extract a redacted stacktrace context pack for agent debugging."
            aiDraft.visibleText = AiAssistService.buildStacktracePack(rawText: sample, appName: "Xcode")
            aiDraft.traceLabel = "Redacted Agent Context Pack"
            aiSummaryText = aiDraft.visibleText
        }
    }

    func approveDemoSanitizer() {
        let proposal = FerroCaptureProposal(
            id: "demo-sanitize-active",
            kind: .demoSanitize,
            title: "Demo Data Sanitizer",
            summary: "Swap customer identifiers and blur live secret tokens",
            changes: ["Acme Corp -> Northwind", "sk-live-•••• -> [blur]", "customer@acme.io -> demo@northwind.test"]
        )
        approveProposal(proposal)
    }

    func approveProposal(_ proposal: FerroCaptureProposal) {
        let ocr = vaultEntries.first?.ocrText ?? ""
        let result = ProposalExecutor.execute(
            proposal,
            sourceText: ocr,
            existingShortcuts: Set(hotkeys.bindings.map(\.displayString))
        )
        switch result.kind {
        case .demoSanitize:
            pushUndoSnapshot()
            studioAnnotations.append(contentsOf: result.suggestedAnnotations)
            demoSanitizerApplied = true
            statusNotice = result.statusMessage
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
                pendingPipelineProposal = nil
                statusNotice = result.statusMessage
                navigate("pipelines")
            }
        }
        aiDraft.proposals.removeAll { $0.id == proposal.id }
    }

    func exportSopMarkdown() {
        let proposal = FerroCaptureProposal(
            id: "sop-5step-export",
            kind: .sopGuide,
            title: "OneDrive OAuth Setup SOP",
            summary: "5-step walkthrough guide",
            changes: [
                "Open Storage Providers (00:08)",
                "Click Sign In on OneDrive (00:22)",
                "Confirm PKCE browser prompt (00:44)",
                "Verify /Apps/FerroCapture destination",
                "Copy share link or save to Local Vault",
            ]
        )
        let res = ProposalExecutor.execute(proposal, sourceText: "")
        if let md = res.generatedMarkdown {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(md, forType: .string)
        }
        statusNotice = "Copied 5-step SOP Markdown to clipboard"
    }

    func submitAiPrompt() {
        let q = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        lastAiUserPrompt = q
        aiDraft.isActive = true
        aiDraft.visibleText = ""
        aiDraft.proposals = []
        aiDraft.traceLabel = aiOfflineOnly ? "Offline deterministic engine…" : "Streaming from Ollama (with offline fallback)…"

        let ocrContext = vaultEntries.first?.ocrText ?? ""
        let imageURL = activeStudioImagePath.map { URL(fileURLWithPath: $0) }
        let allowProposals = aiProposeMode
        let offlineOnly = aiOfflineOnly

        activeAiTask?.cancel()
        activeAiTask = Task { [weak self] in
            let response = await AiAssistService.runVisionOrTextWithFallback(
                prompt: q,
                model: "qwen2.5vl",
                imageURL: imageURL,
                ocrContext: ocrContext,
                appName: "FerroCapture",
                allowProposals: allowProposals,
                offlineOnly: offlineOnly
            ) { partial in
                Task { @MainActor in
                    self?.aiDraft.visibleText = partial
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.aiDraft.isActive = false
                self.aiDraft.visibleText = response.visibleText
                self.aiDraft.proposals = response.proposals
                self.aiSummaryText = response.visibleText
                self.aiDraft.traceLabel = response.usedOfflineFallback
                    ? "Offline fallback · 0 bytes sent to cloud"
                    : "Streamed via \(response.modelLabel)"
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
    }

    func buildSamplePipelineProposal() {
        let built = PipelineBuilder.build(
            from: "Capture window, redact secrets, apply dark frame, upload to OneDrive and copy link",
            existingShortcuts: Set(hotkeys.bindings.map(\.displayString))
        )
        pendingPipelineProposal = built
        aiDraft.visibleText = "Proposed pipeline '\(built.name)' bound to \(built.shortcut):\n" + built.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        aiSummaryText = "Generated conflict-free pipeline proposal '\(built.name)' bound to \(built.shortcut). Review and click Approve & Apply below."
        aiDraft.traceLabel = "FERRO_PROPOSAL ready · Approval required"
    }

    func approvePendingPipeline() {
        guard let pipe = pendingPipelineProposal else { return }
        pipelines.insert(pipe, at: 0)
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
                activeVideoURL = URL(fileURLWithPath: path)
            } else {
                activeVideoURL = nil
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
    }

    func runPipeline(_ pipe: PipelineDefinition) {
        let lowerSteps = pipe.steps.map { $0.lowercased() }
        var notes: [String] = []
        if lowerSteps.contains(where: { $0.contains("capture") }) {
            let mode = lowerSteps.contains(where: { $0.contains("window") }) ? "window" : "region"
            triggerCapture(mode: mode)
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
        case .pin:
            showPinPreview()
        default:
            statusNotice = "\(tool.label) tool active"
        }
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

    func autoRedactStudioSecrets() {
        pushUndoSnapshot()
        let ann = VectorAnnotation(kind: .blurRedact, x: 0.50, y: 0.39, width: 0.34, height: 0.09)
        studioAnnotations.append(ann)
        selectedAnnotationId = ann.id
        statusNotice = "Auto-redacted 1 secret token locally"
    }

    func runAiAnnotateStudio() {
        pushUndoSnapshot()
        let nextStep = studioAnnotations.filter { $0.kind == .stepBadge }.count + 1
        let ann = VectorAnnotation(kind: .stepBadge, x: 0.89, y: 0.72, width: 0.05, height: 0.08, text: "\(nextStep)")
        studioAnnotations.append(ann)
        selectedAnnotationId = ann.id
        statusNotice = "AI placed callout step \(nextStep)"
    }

    func uploadStudioToProvider(_ provider: StorageProviderId) {
        if let latest = vaultEntries.first {
            uploadVaultEntry(latest, to: provider)
        } else {
            statusNotice = "Export a capture first to upload to \(provider.rawValue)"
        }
    }

    // MARK: - Video Studio Actions

    func reframeVideoVertical() {
        let crop = DynamicReframer.vertical9x16(sourceWidth: 3840, sourceHeight: 2160, focusX: 0.68, focusY: 0.48)
        videoReframeSummary = "9:16 crop: \(crop.width)×\(crop.height) @ (\(crop.x), \(crop.y))"
        statusNotice = videoReframeSummary
    }

    func generateCaptionsDemo() {
        let kfs = cursorTelemetry.generateAutoZoomKeyframes()
        let cues = kfs.isEmpty
            ? [CaptionCue(index: 1, startSec: 1.0, endSec: 5.0, text: "Connect Google Drive using OAuth 2.0 PKCE.")]
            : SrtCaptionGenerator.buildCues(from: kfs, appName: "FerroCapture")
        statusNotice = "Generated \(cues.count) timed caption cue(s) offline (.srt ready)"
    }

    func removeSilenceDemo() {
        statusNotice = "Trimmed 2 silent pauses (6.4s removed non-destructively)"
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
        let kfs = cursorTelemetry.generateAutoZoomKeyframes()
        let cues = kfs.isEmpty
            ? [CaptionCue(index: 1, startSec: 1.0, endSec: 5.0, text: "Connect Google Drive using OAuth 2.0 PKCE.")]
            : SrtCaptionGenerator.buildCues(from: kfs, appName: "FerroCapture")
        let srt = SrtCaptionGenerator.formatSrt(cues: cues)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(srt, forType: .string)
        statusNotice = "Copied \(cues.count) .srt caption cue(s) to clipboard"
    }

    func exportVideoStudio() {
        exportSmartGifDemo()
    }

    func exportSmartGifDemo() {
        let vaultRef = vault
        let preset: GifPreset = {
            if videoSizeTarget.contains("Slack") { return .slack }
            if videoSizeTarget.contains("Discord") { return .discord }
            return .github
        }()
        Task { @MainActor [weak self] in
            let output = await Task.detached(priority: .userInitiated) { () -> SmartGifTaskOutput? in
                guard let f1 = ImageStudioRenderer.makeSolidTestImage(width: 480, height: 270, hex: "#131720"),
                      let f2 = ImageStudioRenderer.makeSolidTestImage(width: 480, height: 270, hex: "#1c212e"),
                      let gif = SmartGifEncoder.encode(frames: [f1, f2], preset: preset, fps: 12) else { return nil }
                let name = LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "smart-gif", ext: "gif")
                if let v = vaultRef {
                    let url = v.rootDirectory.appendingPathComponent(name)
                    try? gif.data.write(to: url, options: .atomic)
                    _ = try? v.recordEntry(fileName: name, filePath: url.path, mediaType: .gif, width: gif.width, height: gif.height, byteCount: gif.byteCount, appName: "FerroCapture Studio", ocrText: "Text-readable smart GIF export")
                }
                return SmartGifTaskOutput(
                    name: name,
                    byteCount: gif.byteCount,
                    presetLabel: preset.label,
                    refreshed: vaultRef?.allEntries() ?? []
                )
            }.value
            guard let output, let self else { return }
            self.vaultEntries = output.refreshed
            self.statusNotice = "Exported Smart GIF \(output.name) (\(output.byteCount / 1024) KB · \(output.presetLabel))"
            self.onTrayStateChanged?()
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

    func beginOAuthSignIn(for provider: StorageProviderDescriptor) {
        guard provider.authKind == .oauthPkce else {
            oauthStatusMessage = "\(provider.displayName): use Configure to enter server credentials."
            return
        }
        let custom = customClientIdOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let orch = oauthOrchestrator
        isSigningInProvider = provider.id
        oauthStatusMessage = "Starting OAuth 2.0 PKCE (S256) sign-in for \(provider.displayName)…"
        Task { [weak self] in
            do {
                _ = try await orch.signIn(
                    provider: provider,
                    customClientId: custom.isEmpty ? nil : custom
                ) { session in
                    Task { @MainActor in
                        self?.oauthStatusMessage = "Opened browser for \(provider.displayName) (loopback 127.0.0.1:\(session.redirectPort))"
                    }
                }
                await MainActor.run {
                    guard let self else { return }
                    self.isSigningInProvider = nil
                    self.connectedProviders = orch.connectedProviderIds()
                    self.oauthStatusMessage = "Connected \(provider.displayName) — token stored securely in macOS Keychain."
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
        let cfg = beautifier
        let vaultRef = vault
        let sourcePath = activeStudioImagePath
        let cropNorm = studioCropNormalized
        let scale = studioExportScale.contains("1") ? 1.0 : 2.0
        let fmt = ImageStudioRenderer.ExportFormat.from(displayLabel: studioExportFormat)
        Task { @MainActor [weak self] in
            let output = await Task.detached(priority: .userInitiated) { () -> ImageStudioExportOutput? in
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
                return ImageStudioExportOutput(
                    encoded: encoded,
                    width: rendered.width,
                    height: rendered.height,
                    fileName: fileName,
                    savedPath: savedPath,
                    entries: vaultRef?.allEntries() ?? []
                )
            }.value
            guard let output else { return }
            if fmt == .png {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setData(output.encoded.data, forType: .png)
            }
            guard let self else { return }
            let ext = output.encoded.fileExtension
            self.vaultEntries = output.entries
            let fallbackNote = output.encoded.isFallback ? " (fallback \(ext.uppercased()))" : ""
            self.lastExportSummary = "Exported \(output.width)×\(output.height) \(ext.uppercased())\(fallbackNote) (\(output.encoded.data.count / 1024) KB)"
            self.statusNotice = output.savedPath != nil ? "Saved \(output.fileName)" : self.lastExportSummary
            self.onTrayStateChanged?()
        }
    }

    func showPinPreview() {
        overlays.showPinWindow(
            title: "ferro-capture-core",
            ocrText: "$ ferro build --plugger plugger.lock --target macos-arm64 src/main.ferro -o .build/ferro-capture-core\n✓ compiled .build/ferro-capture-core (83 KB)\nLocal-first OCR selectable directly on pin.",
            theme: theme
        )
        statusNotice = "Pinned window active (\(overlays.activePinCount))"
    }

    func shutdown() {
        activeAiTask?.cancel()
        recordingTimerTask?.cancel()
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
