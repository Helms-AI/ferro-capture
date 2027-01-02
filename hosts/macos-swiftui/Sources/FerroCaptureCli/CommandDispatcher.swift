import AppKit
import AVFoundation
import CoreGraphics
import FerroCaptureAcp
import FerroCaptureKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

// MARK: - Internal Async Bridge (CLI/MCP Non-MainActor Dispatch -> Swift Concurrency)

private enum AsyncBridge {
    private final class ResultBox<T: Sendable>: @unchecked Sendable {
        var result: Result<T, any Error>?
    }

    static func run<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) throws -> T {
        let sem = DispatchSemaphore(value: 0)
        let box = ResultBox<T>()
        Task.detached(priority: .userInitiated) {
            do {
                let value = try await operation()
                box.result = .success(value)
            } catch {
                box.result = .failure(error)
            }
            sem.signal()
        }
        sem.wait()
        guard let result = box.result else {
            throw NSError(
                domain: "FerroCaptureCli.AsyncBridge",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Async operation terminated without producing a result."]
            )
        }
        return try result.get()
    }
}

// MARK: - Shared Persisted File Models (Byte-Compatible with GUI)

private struct PersistedUploadQueueState: Codable, Sendable {
    var completedDigests: [String]
    var receipts: [UploadReceipt]
    var dlq: [UploadEnvelope]
}

struct RecordingSessionControl: Codable, Sendable {
    let pid: Int32
    let outputPath: String
    let startedAtISO: String
    let startedAtEpochSec: Double
    let codec: String
    let width: Int
    let height: Int
    let fps: Int
    let hasSystemAudio: Bool
    let hasMicrophone: Bool
    let mode: String
    var status: String
    var errorMessage: String?
}

// MARK: - Single Typed 1:1 Dispatcher (GUI == CLI == MCP)

public final class CommandDispatcher: @unchecked Sendable {
    public let vault: LocalVaultStore
    public let settingsStore: AppSettingsStore
    public let policyGuard: McpPolicyGuard
    public let recorder: ScreenRecorderCoordinator
    public let uploadService: StorageUploadService

    private let lock = OSAllocatedUnfairLock()
    private var hotkeys: HotkeyRegistry
    private let hotkeysURL: URL
    private let pipelinesURL: URL
    private let uploadQueueURL: URL
    private let sessionURL: URL
    private let lastResultURL: URL
    private let permissionProbe: @Sendable () -> [MacPermissionStatus]

    public init(
        vaultRoot: URL? = nil,
        policy: McpPolicyConfig = McpPolicyConfig(),
        uploadService: StorageUploadService? = nil,
        permissionProbe: @escaping @Sendable () -> [MacPermissionStatus] = { MacPermissionsService.allStatuses() }
    ) throws {
        let store = try LocalVaultStore(rootDirectory: vaultRoot)
        self.vault = store
        self.settingsStore = AppSettingsStore(stateDirectory: store.rootDirectory)
        self.policyGuard = McpPolicyGuard(policy: policy, stateDirectory: store.rootDirectory)
        self.recorder = ScreenRecorderCoordinator()
        self.permissionProbe = permissionProbe
        self.hotkeysURL = store.rootDirectory.appendingPathComponent("hotkeys.json")
        self.pipelinesURL = store.rootDirectory.appendingPathComponent("pipelines.json")
        self.uploadQueueURL = store.rootDirectory.appendingPathComponent("upload-queue.json")
        self.sessionURL = store.rootDirectory.appendingPathComponent("recording-session.json")
        self.lastResultURL = store.rootDirectory.appendingPathComponent("recording-last-result.json")
        self.hotkeys = Self.loadHotkeys(from: self.hotkeysURL)

        if let injected = uploadService {
            self.uploadService = injected
        } else {
            let connStore = ProviderConnectionStore(stateDirectory: store.rootDirectory)
            let orchestrator = OAuthPkceOrchestrator(
                secretStore: KeychainSecretStore(),
                connectionStore: connStore
            )
            self.uploadService = StorageUploadService(
                orchestrator: orchestrator,
                stateDirectory: store.rootDirectory
            )
        }
    }

    func auditRefusal(command: String, target: String, harness: String) {
        policyGuard.appendAudit(harness: harness, tool: command, target: target, status: "Blocked (policy)", isWarning: true)
    }

    public func dispatch(command rawCmd: String, args: [String: String], harness: String = "CLI") -> CliEnvelope {
        let cmd = normalizeCommandName(rawCmd)

        if let violation = policyGuard.check(command: cmd, args: args) {
            auditRefusal(command: cmd, target: args["provider"] ?? "", harness: harness)
            return CliEnvelope.failure(command: cmd, error: violation)
        }

        let env = execute(command: cmd, args: args, harness: harness)
        let target = args["path"] ?? args["id"] ?? args["provider"] ?? args["action"] ?? args["out"] ?? ""
        policyGuard.appendAudit(harness: harness, tool: cmd, target: target, status: env.ok ? "Allowed" : "Error", isWarning: !env.ok)
        return env
    }

    /// Runs a detached recording worker that owns `ScreenRecorderCoordinator` until SIGTERM/SIGINT.
    public func runRecordWorker(args: [String: String]) -> Int32 {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let setup: (config: RecorderConfig, outputURL: URL)
        do {
            setup = try buildRecorderSetup(from: args)
        } catch {
            writeSessionFailure(message: error.localizedDescription)
            return 1
        }

        let permDecision = MacPermissionsService.evaluate(
            operation: .videoRecord(includeMic: setup.config.captureMic),
            statuses: permissionProbe()
        )
        if !permDecision.isAllowed {
            writeSessionFailure(message: permDecision.message)
            return 1
        }

        let startedAt = Date()
        let status: RecordingStatus
        do {
            status = try AsyncBridge.run { [recorder = self.recorder] in
                try await recorder.startRecording(config: setup.config, outputURL: setup.outputURL)
            }
        } catch {
            writeSessionFailure(message: error.localizedDescription)
            return 1
        }

        let control = RecordingSessionControl(
            pid: getpid(),
            outputPath: status.outputPath ?? setup.outputURL.path,
            startedAtISO: FastTimestamp.iso8601UTC(startedAt),
            startedAtEpochSec: startedAt.timeIntervalSince1970,
            codec: setup.config.resolvedCodec.rawValue,
            width: setup.config.width,
            height: setup.config.height,
            fps: setup.config.fps,
            hasSystemAudio: setup.config.captureSystemAudio,
            hasMicrophone: setup.config.captureMic,
            mode: "worker",
            status: "recording",
            errorMessage: nil
        )
        writeSessionControl(control)

        let stopSem = DispatchSemaphore(value: 0)
        let sigQueue = DispatchQueue(label: "ai.helms.ferrocapture.cli.worker.signal")
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
        termSource.setEventHandler { stopSem.signal() }
        termSource.resume()
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
        intSource.setEventHandler { stopSem.signal() }
        intSource.resume()

        // Wait cleanly for stop signal
        stopSem.wait()
        termSource.cancel()
        intSource.cancel()

        do {
            let result = try AsyncBridge.run { [recorder = self.recorder] in
                try await recorder.stopRecording()
            }
            indexRecordingInVault(result)
            writeLastRecordingResult(result)
            removeSessionControl()
            return 0
        } catch {
            writeSessionFailure(message: error.localizedDescription)
            return 1
        }
    }

    private func normalizeCommandName(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: "-")
    }

    private func arg(_ args: [String: String], _ keys: String...) -> String? {
        for key in keys {
            if let value = args[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private func parseBool(_ value: String?, default defaultValue: Bool) -> Bool {
        value.flatMap(BooleanArgument.parse) ?? defaultValue
    }

    private func checkPermissions(for operation: CaptureOperationKind, cmd: String) -> CliEnvelope? {
        let decision = MacPermissionsService.evaluate(operation: operation, statuses: permissionProbe())
        guard !decision.isAllowed else { return nil }
        let code: String
        let fixURL: String
        if decision.missingRequired.contains(.screenRecording) {
            code = "PERMISSION_SCREEN_RECORDING_REQUIRED"
            fixURL = MacPermissionKind.screenRecording.settingsURL.absoluteString
        } else if decision.missingRequired.contains(.microphone) {
            code = "PERMISSION_MICROPHONE_REQUIRED"
            fixURL = MacPermissionKind.microphone.settingsURL.absoluteString
        } else if decision.missingRequired.contains(.camera) {
            code = "PERMISSION_CAMERA_REQUIRED"
            fixURL = MacPermissionKind.camera.settingsURL.absoluteString
        } else if decision.missingRequired.contains(.speechRecognition) {
            code = "PERMISSION_SPEECH_RECOGNITION_REQUIRED"
            fixURL = MacPermissionKind.speechRecognition.settingsURL.absoluteString
        } else {
            code = "PERMISSION_REQUIRED"
            fixURL = MacPermissionKind.screenRecording.settingsURL.absoluteString
        }
        return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
            code: code,
            message: safeMessage(decision.message),
            hint: "Grant access in System Settings -> Privacy & Security, then relaunch FerroCapture if granting Screen Recording.",
            fixCommand: "open '\(fixURL)'"
        ))
    }

    // MARK: - Command Routing

    private func execute(command cmd: String, args: [String: String], harness: String) -> CliEnvelope {
        if let response = vaultRequest(command: cmd, args: args, mcp: harness != "CLI") { return response }
        switch cmd {
        case "status", "capture-status":
            struct StatusDTO: Codable {
                let version: String
                let coreBinary: String
                let vaultCount: Int
                let storageProvidersEnabled: Int
                let hotkeyCount: Int
                let hotkeyConflicts: Int
                let isRecording: Bool
                let policy: McpPolicyConfig
            }
            let currentHotkeys = refreshHotkeys()
            let recording = currentRecordingStatus().isRecording
            let dto = StatusDTO(
                version: BuildIdentity.version,
                coreBinary: "ferro-capture-core",
                vaultCount: harness == "CLI" ? vault.allEntries().count
                    : (try? VaultGrantStore(rootDirectory: vault.rootDirectory).current(catalog: vault)?.sources.count) ?? 0,
                storageProvidersEnabled: StorageProviderCatalog.defaultProviders(isAppleOS: true).count,
                hotkeyCount: currentHotkeys.bindings.count,
                hotkeyConflicts: currentHotkeys.detectConflicts().count,
                isRecording: recording,
                policy: policyGuard.policy
            )
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "permissions", "capture-permissions":
            struct PermDTO: Codable {
                let screenRecording: Bool
                let allRequiredGranted: Bool
                let permissions: [MacPermissionStatus]
                let codeSigning: CodeSigningInfo
            }
            let statuses = permissionProbe()
            let screenGranted = statuses.first(where: { $0.kind == .screenRecording })?.state == .granted
            return CliEnvelope.success(command: cmd, encodable: PermDTO(
                screenRecording: screenGranted,
                allRequiredGranted: screenGranted,
                permissions: statuses,
                codeSigning: MacPermissionsService.inspectCodeSigning()
            ))

        case "list-displays", "capture-list-displays":
            return CliEnvelope.success(command: cmd, encodable: CaptureEngine.listDisplays())

        case "list-windows", "capture-list-windows":
            let limit = args["limit"].flatMap(Int.init) ?? 25
            return CliEnvelope.success(command: cmd, encodable: CaptureEngine.listWindows(limit: limit))

        case "capture-region", "capture-window", "capture-display":
            if let blocked = checkPermissions(for: .stillCapture, cmd: cmd) {
                return blocked
            }
            let mode = cmd.replacingOccurrences(of: "capture-", with: "")
            let requestedOut = args["out"].map { URL(fileURLWithPath: $0) }
            do {
                let wid = arg(args, "window-id", "window_id").flatMap(Int.init)
                let displayId = args["display"].flatMap(UInt32.init)
                let source = CliStillSource.resolve(mode: mode, windowID: wid)
                let finalized = try captureStillImageViaScreenCaptureKit(
                    source: source, region: args["region"], displayId: displayId, explicitOutputURL: requestedOut)
                let entry = try vault.recordEntry(
                    fileName: finalized.finalURL.lastPathComponent,
                    filePath: finalized.finalURL.path,
                    mediaType: .image,
                    width: finalized.width,
                    height: finalized.height,
                    byteCount: finalized.data.count,
                    appName: source.appName,
                    ocrText: recognizedText(at: finalized.finalURL),
                    providerId: .local,
                    windowTitle: source.windowTitle
                )
                return CliEnvelope.success(command: cmd, encodable: entry)
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "CAPTURE_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Verify Screen Recording permission in System Settings -> Privacy & Security -> Screen Recording.",
                    fixCommand: "ferro-capture permissions --json"
                ))
            }

        case "capture-wait-for-change":
            return handleCaptureWaitForChange(cmd: cmd, args: args)

        case "capture-assert-visual":
            return handleCaptureAssertVisual(cmd: cmd, args: args)

        case "capture-annotate":
            return handleCaptureAnnotate(cmd: cmd, args: args)

        case "vault-semantic-search":
            return handleVaultSemanticSearch(cmd: cmd, args: args)

        case "vault-dedupe":
            return handleVaultDedupe(cmd: cmd, args: args)

        case "vault-retention":
            return handleVaultRetention(cmd: cmd, args: args)

        case "replay-ask-ai":
            return handleReplayAskAi(cmd: cmd, args: args)

        case "sop-generate":
            return handleSopGenerate(cmd: cmd, args: args)

        case "record-start":
            return handleRecordStart(cmd: cmd, args: args, harness: harness)

        case "record-stop":
            return handleRecordStop(cmd: cmd)

        case "record-status":
            return CliEnvelope.success(command: cmd, encodable: currentRecordingStatus())

        case "replay-save":
            return handleReplaySave(cmd: cmd, args: args)

        case "scroll-stitch":
            return handleScrollStitch(cmd: cmd, args: args)

        case "studio-export":
            return handleStudioExport(cmd: cmd, args: args)

        case "video-silence-trim":
            return handleVideoSilenceTrim(cmd: cmd, args: args)

        case "video-reframe":
            return handleVideoReframe(cmd: cmd, args: args)

        case "settings-get":
            return handleSettingsGet(cmd: cmd, args: args, mcp: harness != "CLI")

        case "settings-set":
            return handleSettingsSet(cmd: cmd, args: args, mcp: harness != "CLI")

        case "vault-sessions":
            return CliEnvelope.success(command: cmd, encodable: VaultAnalyticsEngine.groupSessions(entries: vault.allEntries()))

        case "vault-diff":
            guard let lId = args["left"] else { return missingArg(cmd: cmd, arg: "left") }
            guard let rId = args["right"] else { return missingArg(cmd: cmd, arg: "right") }
            guard let l = vault.entry(withId: lId), let r = vault.entry(withId: rId) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "NOT_FOUND",
                    message: "One or both vault entries not found.",
                    hint: "Run vault-search to inspect entry IDs.",
                    fixCommand: "ferro-capture vault-search --json"
                ))
            }
            return CliEnvelope.success(command: cmd, encodable: VaultAnalyticsEngine.diff(left: l, right: r))

        case "ai-build-pipeline":
            guard let prompt = args["prompt"] else { return missingArg(cmd: cmd, arg: "prompt") }
            let pipe = PipelineBuilder.build(from: prompt, existingShortcuts: Set(refreshHotkeys().bindings.map(\.displayString)))
            return CliEnvelope.success(command: cmd, encodable: pipe)

        case "ocr-extract":
            guard let path = args["path"], !path.isEmpty else {
                return missingArg(cmd: cmd, arg: "path")
            }
            do {
                let text = try CaptureEngine.extractText(fromImageURL: URL(fileURLWithPath: path))
                let out = policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: text).redactedText : text
                struct OcrDTO: Codable { let path: String; let text: String; let piiAutoRedacted: Bool }
                return CliEnvelope.success(command: cmd, encodable: OcrDTO(path: path, text: out, piiAutoRedacted: policyGuard.policy.autoRedactPii))
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "OCR_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Provide a readable PNG/JPEG file path.",
                    fixCommand: "ferro-capture ocr-extract --help --json"
                ))
            }

        case "qr-decode":
            guard let path = args["path"], !path.isEmpty else {
                return missingArg(cmd: cmd, arg: "path")
            }
            do {
                let payloads = try CaptureEngine.decodeBarcodes(fromImageURL: URL(fileURLWithPath: path))
                struct QrDTO: Codable { let path: String; let payloads: [String] }
                return CliEnvelope.success(command: cmd, encodable: QrDTO(path: path, payloads: payloads))
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "QR_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Provide a readable image path containing a QR or barcode.",
                    fixCommand: "ferro-capture qr-decode --help --json"
                ))
            }

        case "redact-scan-pii":
            guard let text = args["text"] else {
                return missingArg(cmd: cmd, arg: "text")
            }
            return CliEnvelope.success(command: cmd, encodable: PiiScanner.scan(text: text))

        case "vault-search":
            let q = args["query"] ?? ""
            let mt = args["type"].flatMap(MediaType.init(rawValue:))
            let pid = args["provider"].flatMap(StorageProviderId.init(rawValue:))
            return CliEnvelope.success(command: cmd, encodable: vault.search(query: q, mediaType: mt, providerId: pid))

        case "vault-get":
            guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            guard let entry = vault.entry(withId: id) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "NOT_FOUND",
                    message: "Vault entry '\(id)' not found.",
                    hint: "Run vault-search to list valid IDs.",
                    fixCommand: "ferro-capture vault-search --json"
                ))
            }
            return CliEnvelope.success(command: cmd, encodable: entry)

        case "vault-tag":
            guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            guard let csv = args["tags"] else { return missingArg(cmd: cmd, arg: "tags") }
            let tags = csv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            do {
                try vault.addTags(tags, toEntryId: id, expectedRevision: args["revision"].flatMap(Int.init))
                guard let updated = vault.entry(withId: id) else {
                    return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "NOT_FOUND", message: "Entry not found.", hint: "Check entry ID."))
                }
                return CliEnvelope.success(command: cmd, encodable: updated)
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "VAULT_WRITE_FAILED", message: safeMessage(error.localizedDescription), hint: "Check directory permissions."))
            }

        case "vault-delete":
            guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            do {
                let removed = try vault.removeEntry(withId: id, expectedRevision: args["revision"].flatMap(Int.init))
                struct DelDTO: Codable { let id: String; let deleted: Bool }
                return CliEnvelope.success(command: cmd, encodable: DelDTO(id: id, deleted: removed))
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "VAULT_DELETE_FAILED", message: safeMessage(error.localizedDescription), hint: "Check directory permissions."))
            }

        case "storage-list-providers":
            return CliEnvelope.success(command: cmd, encodable: StorageProviderCatalog.defaultProviders(isAppleOS: true))

        case "storage-upload":
            return handleStorageUpload(cmd: cmd, args: args)

        case "storage-queue-status":
            struct QueueDTO: Codable { let queuedCount: Int; let receiptCount: Int }
            let state = loadUploadQueueState()
            return CliEnvelope.success(command: cmd, encodable: QueueDTO(queuedCount: state.dlq.count, receiptCount: state.receipts.count))

        case "storage-retry-dlq":
            return handleStorageRetryDlq(cmd: cmd)

        case "pipeline-list":
            return CliEnvelope.success(command: cmd, encodable: loadPipelines())

        case "pipeline-run":
            return handlePipelineRun(cmd: cmd, args: args)

        case "hotkeys-list":
            struct HotkeysDTO: Codable {
                let preset: HotkeyPreset
                let count: Int
                let conflicts: [HotkeyConflict]
                let bindings: [HotkeyBinding]
            }
            let current = refreshHotkeys()
            let dto = HotkeysDTO(
                preset: current.preset,
                count: current.bindings.count,
                conflicts: current.detectConflicts(),
                bindings: current.bindings
            )
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "hotkeys-set":
            guard let actionRaw = args["action"], let action = HotkeyAction(rawValue: actionRaw) else {
                return missingArg(cmd: cmd, arg: "action")
            }
            let clearRequested = args["clear"]?.lowercased() == "true"
            let providedShortcut = args["shortcut"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clearRequested && providedShortcut == nil {
                return missingArg(cmd: cmd, arg: "shortcut")
            }
            struct UpdatedDTO: Codable { let binding: HotkeyBinding?; let conflicts: [HotkeyConflict] }
            let dto = lock.withLock { () -> UpdatedDTO in
                hotkeys = Self.loadHotkeys(from: hotkeysURL)
                if clearRequested || (providedShortcut?.isEmpty == true) {
                    hotkeys.clearBinding(action: action)
                } else if let shortcut = providedShortcut {
                    hotkeys.updateBinding(action: action, shortcut: shortcut)
                }
                Self.saveHotkeys(hotkeys, to: hotkeysURL)
                return UpdatedDTO(binding: hotkeys.binding(for: action), conflicts: hotkeys.detectConflicts())
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "hotkeys-preset":
            guard let presetRaw = args["preset"], let preset = HotkeyPreset(rawValue: presetRaw) else {
                return missingArg(cmd: cmd, arg: "preset")
            }
            let dto = lock.withLock { () -> [HotkeyBinding] in
                hotkeys = Self.loadHotkeys(from: hotkeysURL)
                hotkeys.applyPreset(preset)
                Self.saveHotkeys(hotkeys, to: hotkeysURL)
                return hotkeys.bindings
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "ai-analyze":
            return handleAiAnalyze(cmd: cmd, args: args)

        default:
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "UNKNOWN_COMMAND",
                message: "Unknown command '\(cmd)'.",
                hint: "Run `ferro-capture help --json` to list all commands and MCP tool mappings.",
                fixCommand: "ferro-capture help --json"
            ))
        }
    }

    // MARK: - Studio Verbs (Scroll Stitch, Image Studio Export, Video Silence Trim)

    private func recognizedText(at url: URL) -> String {
        let text = (try? CaptureEngine.extractText(fromImageURL: url)) ?? ""
        return policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: text).redactedText : text
    }

    private func handleScrollStitch(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let pathsRaw = args["paths"], !pathsRaw.isEmpty else {
            return missingArg(cmd: cmd, arg: "paths")
        }
        let paths = pathsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard paths.count >= 2 else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "INVALID_ARGUMENT",
                message: "At least two comma-separated image paths are required for '--paths'.",
                hint: "Pass --paths frame1.png,frame2.png.",
                fixCommand: "ferro-capture scroll-stitch --help --json"
            ))
        }
        let direction: StitchDirection = (args["direction"]?.lowercased() == "horizontal") ? .horizontal : .vertical
        var frames: [CGImage] = []
        frames.reserveCapacity(paths.count)
        for path in paths {
            guard let img = ImageStudioRenderer.loadCGImage(fromPath: path) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "FILE_MISSING",
                    message: "Could not load image frame at '\(path)'.",
                    hint: "Verify every path in --paths exists and is a readable image."
                ))
            }
            frames.append(img)
        }
        guard let result = ScrollStitchEngine.stitch(frames: frames, options: StitchOptions(direction: direction)),
              let encoded = ImageStudioRenderer.encodeWithMetadata(result.image, format: .png) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "STITCH_FAILED",
                message: "Failed to stitch frames or encode PNG output.",
                hint: "Ensure frames share compatible dimensions and color space."
            ))
        }
        let requestedURL = args["out"].map { URL(fileURLWithPath: $0) } ?? vault.rootDirectory.appendingPathComponent(
            LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "stitch", ext: "png")
        )
        do {
            let outURL = try LocalVaultStore.saveUnique(encoded.data, fileName: requestedURL.lastPathComponent,
                                                         in: requestedURL.deletingLastPathComponent())
            let entry = try? vault.recordEntry(
                fileName: outURL.lastPathComponent,
                filePath: outURL.path,
                mediaType: .image,
                width: result.image.width,
                height: result.image.height,
                byteCount: encoded.data.count,
                appName: "FerroCapture",
                ocrText: recognizedText(at: outURL),
                providerId: .local,
                tags: ["stitch", direction.rawValue]
            )
            struct StitchDTO: Codable {
                let filePath: String
                let width: Int
                let height: Int
                let byteCount: Int
                let direction: String
                let frameCount: Int
                let stickyBandRemoved: Int
                let overlapRemoved: Int
                let vaultEntryId: String?
            }
            return CliEnvelope.success(command: cmd, encodable: StitchDTO(
                filePath: outURL.path,
                width: result.image.width,
                height: result.image.height,
                byteCount: encoded.data.count,
                direction: result.direction.rawValue,
                frameCount: result.frameCount,
                stickyBandRemoved: result.stickyBandRemoved,
                overlapRemoved: result.overlapRemoved,
                vaultEntryId: entry?.id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "WRITE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check output directory permissions."
            ))
        }
    }

    // MARK: - v0.4.0 Agentic Capture, Vault & AI Verbs

    private static func parseExportFormat(_ raw: String) -> ImageStudioRenderer.ExportFormat {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "png-optimized", "png_optimized", "pngopt": return .pngOptimized
        case "jpg", "jpeg": return .jpeg
        case "pdf": return .pdf
        case "webp": return .webp
        case "heic", "heif": return .heic
        default: return .png
        }
    }

    private static func writePNGImage(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "FerroCaptureCli.ImageIO", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination."])
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "FerroCaptureCli.ImageIO", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG image."])
        }
    }

    private func captureLiveComparisonImage(region: String?, displayId: UInt32?) throws -> CGImage {
        let settings = settingsStore.load()
        let includeCursor = settings.includeCursorInStillCapture
        let excludedIDs = CaptureEngine.excludedWindowIDs(for: settings.livePrivacyRules)
        return try AsyncBridge.run {
            if let rawRegion = region, !rawRegion.isEmpty {
                let rect = try Self.parseRegionRect(rawRegion)
                return try await CaptureEngine.captureRegionImage(
                    rect: rect,
                    includeCursor: includeCursor,
                    excludedWindowNumbers: excludedIDs
                )
            }
            return try await CaptureEngine.captureDisplaySnapshot(
                displayID: displayId,
                includeCursor: includeCursor,
                excludedWindowNumbers: excludedIDs
            )
        }
    }

    private func handleCaptureWaitForChange(cmd: String, args: [String: String]) -> CliEnvelope {
        struct WaitDTO: Codable {
            let changed: Bool
            let stabilized: Bool
            let diffPercent: Double
            let changedPixels: Int
            let totalPixels: Int
            let polls: Int
            let elapsedMs: Int
            let thresholdPercent: Double
            let heatmapPath: String?
        }

        let threshold = max(0.0, arg(args, "threshold", "threshold-percent", "threshold_percent").flatMap(Double.init) ?? 0.5)
        let pixelThreshold = max(0, min(255, arg(args, "pixel-threshold", "pixel_threshold").flatMap(Int.init) ?? 12))
        let heatmapOut = arg(args, "heatmap-out", "heatmap_out", "heatmap")

        // Deterministic file-based comparison mode (no live ScreenCaptureKit needed)
        if let leftPath = args["left"], !leftPath.isEmpty,
           let rightPath = args["right"], !rightPath.isEmpty {
            guard let leftImg = ImageStudioRenderer.loadCGImage(fromPath: leftPath),
                  let rightImg = ImageStudioRenderer.loadCGImage(fromPath: rightPath) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "FILE_MISSING",
                    message: "Could not load --left or --right image.",
                    hint: "Provide readable PNG/JPEG/HEIF/WebP image paths."
                ))
            }
            let diff = VisualDiffEngine.compare(left: leftImg, right: rightImg, pixelThreshold: pixelThreshold)
            var savedHeatmap: String?
            if let hmPath = heatmapOut, !hmPath.isEmpty, let hm = diff.heatmap {
                try? Self.writePNGImage(hm, to: URL(fileURLWithPath: hmPath))
                savedHeatmap = hmPath
            }
            let changed = diff.diffPercent >= threshold && diff.changedPixelCount > 0
            return CliEnvelope.success(command: cmd, encodable: WaitDTO(
                changed: changed,
                stabilized: !changed,
                diffPercent: diff.diffPercent,
                changedPixels: diff.changedPixelCount,
                totalPixels: diff.totalPixelCount,
                polls: 1,
                elapsedMs: 0,
                thresholdPercent: threshold,
                heatmapPath: savedHeatmap
            ))
        }

        if let blocked = checkPermissions(for: .stillCapture, cmd: cmd) {
            return blocked
        }

        let timeoutMs: Int = {
            if let rawMs = arg(args, "timeout-ms", "timeout_ms").flatMap(Int.init) {
                return max(50, min(60_000, rawMs))
            }
            if let rawSec = arg(args, "timeout-sec", "timeout_sec").flatMap(Double.init) {
                return max(50, min(60_000, Int(rawSec * 1000.0)))
            }
            return 10_000
        }()
        let stableMs = max(0, min(30_000, arg(args, "stable-ms", "stable_ms").flatMap(Int.init) ?? 0))
        let intervalMs = max(50, min(2_000, arg(args, "interval-ms", "interval_ms").flatMap(Int.init) ?? 250))
        let displayId = args["display"].flatMap(UInt32.init)
        let region = args["region"]

        let start = Date()
        let baseline: CGImage
        do {
            baseline = try captureLiveComparisonImage(region: region, displayId: displayId)
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "CAPTURE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Verify Screen Recording permission via `ferro-capture permissions --json`."
            ))
        }

        var polls = 0
        var sawChange = false
        var stabilized = false
        var stableSince: Date?
        var previous = baseline
        var lastDiff = VisualDiffResult(diffPercent: 0, changedPixelCount: 0, totalPixelCount: baseline.width * baseline.height, changedRegions: [], heatmap: nil)

        while Date().timeIntervalSince(start) * 1000.0 < Double(timeoutMs) {
            Thread.sleep(forTimeInterval: Double(intervalMs) / 1000.0)
            guard let frame = try? captureLiveComparisonImage(region: region, displayId: displayId) else {
                continue
            }
            polls += 1
            let diffFromBase = VisualDiffEngine.compare(left: baseline, right: frame, pixelThreshold: pixelThreshold)
            lastDiff = diffFromBase

            if !sawChange && diffFromBase.diffPercent >= threshold && diffFromBase.changedPixelCount > 0 {
                sawChange = true
                if stableMs == 0 {
                    break
                }
                stableSince = Date()
            } else if sawChange && stableMs > 0 {
                let delta = VisualDiffEngine.compare(left: previous, right: frame, pixelThreshold: pixelThreshold)
                if delta.diffPercent < threshold {
                    if let since = stableSince, Date().timeIntervalSince(since) * 1000.0 >= Double(stableMs) {
                        stabilized = true
                        break
                    } else if stableSince == nil {
                        stableSince = Date()
                    }
                } else {
                    stableSince = nil
                }
            }
            previous = frame
        }

        var savedHeatmap: String?
        if let hmPath = heatmapOut, !hmPath.isEmpty, let hm = lastDiff.heatmap {
            try? Self.writePNGImage(hm, to: URL(fileURLWithPath: hmPath))
            savedHeatmap = hmPath
        }
        return CliEnvelope.success(command: cmd, encodable: WaitDTO(
            changed: sawChange,
            stabilized: stabilized,
            diffPercent: lastDiff.diffPercent,
            changedPixels: lastDiff.changedPixelCount,
            totalPixels: lastDiff.totalPixelCount,
            polls: polls,
            elapsedMs: Int(Date().timeIntervalSince(start) * 1000.0),
            thresholdPercent: threshold,
            heatmapPath: savedHeatmap
        ))
    }

    private func handleCaptureAssertVisual(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let baselinePath = args["baseline"], !baselinePath.isEmpty else {
            return missingArg(cmd: cmd, arg: "baseline")
        }
        guard let baselineImg = ImageStudioRenderer.loadCGImage(fromPath: baselinePath) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Could not load baseline image at '\(baselinePath)'.",
                hint: "Provide a readable image path for --baseline."
            ))
        }

        let candidateImg: CGImage
        if let candPath = arg(args, "path", "candidate"), !candPath.isEmpty {
            guard let loaded = ImageStudioRenderer.loadCGImage(fromPath: candPath) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "FILE_MISSING",
                    message: "Could not load candidate image at '\(candPath)'.",
                    hint: "Provide a readable image path for --path."
                ))
            }
            candidateImg = loaded
        } else {
            if let blocked = checkPermissions(for: .stillCapture, cmd: cmd) {
                return blocked
            }
            do {
                candidateImg = try captureLiveComparisonImage(region: args["region"], displayId: args["display"].flatMap(UInt32.init))
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "CAPTURE_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Provide --path <candidate> or grant Screen Recording permission."
                ))
            }
        }

        let maxDiff = max(0.0, arg(args, "max-diff-percent", "max_diff_percent", "threshold").flatMap(Double.init) ?? 0.0)
        let pixelThreshold = max(0, min(255, arg(args, "pixel-threshold", "pixel_threshold").flatMap(Int.init) ?? 12))
        let diff = VisualDiffEngine.compare(left: baselineImg, right: candidateImg, pixelThreshold: pixelThreshold)
        let passed = diff.diffPercent <= maxDiff

        var heatmapPath: String?
        let explicitHeatmap = arg(args, "heatmap-out", "heatmap_out", "heatmap")
        if let hm = diff.heatmap {
            if let explicit = explicitHeatmap, !explicit.isEmpty {
                try? Self.writePNGImage(hm, to: URL(fileURLWithPath: explicit))
                heatmapPath = explicit
            } else if !passed {
                let outURL = vault.rootDirectory
                    .appendingPathComponent("heatmaps", isDirectory: true)
                    .appendingPathComponent("assert-\(UUID().uuidString).png")
                try? Self.writePNGImage(hm, to: outURL)
                heatmapPath = outURL.path
            }
        }

        let baseOcr = SmartRedactionEngine.recognizeOcrBoxes(in: baselineImg).map(\.text).joined(separator: "\n")
        let candOcr = SmartRedactionEngine.recognizeOcrBoxes(in: candidateImg).map(\.text).joined(separator: "\n")
        let cleanBase = policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: baseOcr).redactedText : baseOcr
        let cleanCand = policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: candOcr).redactedText : candOcr
        let baseLines = Set(cleanBase.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let candLines = Set(cleanCand.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })

        struct AssertVisualDTO: Codable {
            let passed: Bool
            let diffPercent: Double
            let maxDiffPercent: Double
            let changedPixels: Int
            let totalPixels: Int
            let heatmapPath: String?
            let ocrAdded: [String]
            let ocrRemoved: [String]
            let changedRegions: [VisualDiffRegion]
        }
        return CliEnvelope.success(command: cmd, encodable: AssertVisualDTO(
            passed: passed,
            diffPercent: diff.diffPercent,
            maxDiffPercent: maxDiff,
            changedPixels: diff.changedPixelCount,
            totalPixels: diff.totalPixelCount,
            heatmapPath: heatmapPath,
            ocrAdded: Array(candLines.subtracting(baseLines)).sorted(),
            ocrRemoved: Array(baseLines.subtracting(candLines)).sorted(),
            changedRegions: diff.changedRegions
        ))
    }

    private struct AnnotationInputDTO: Decodable {
        let id: String?
        let kind: String
        let x: Double
        let y: Double
        let width: Double?
        let height: Double?
        let text: String?
        let hexColor: String?
        let strokeColorHex: String?
        let strokeWidth: Double?
        let fontSize: Double?
        let magnifyZoom: Double?

        func toVectorAnnotation() -> VectorAnnotation? {
            let normalizedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedKind: AnnotationKind?
            switch normalizedKind {
            case "arrow": resolvedKind = .arrow
            case "step_badge", "stepBadge": resolvedKind = .stepBadge
            case "rectangle", "rect": resolvedKind = .rectangle
            case "text": resolvedKind = .text
            case "blur_redact", "blurRedact", "redact": resolvedKind = .blurRedact
            case "spotlight": resolvedKind = .spotlight
            case "crop": resolvedKind = .crop
            case "demo_sanitize", "demoSanitize": resolvedKind = .demoSanitize
            case "magnify_loupe", "magnifyLoupe", "loupe": resolvedKind = .magnifyLoupe
            default: resolvedKind = AnnotationKind(rawValue: normalizedKind)
            }
            guard let finalKind = resolvedKind else { return nil }
            return VectorAnnotation(
                id: id ?? UUID().uuidString,
                kind: finalKind,
                x: x,
                y: y,
                width: width ?? 0.15,
                height: height ?? 0.15,
                text: text ?? "",
                hexColor: hexColor ?? "#dc2626",
                strokeColorHex: strokeColorHex,
                strokeWidth: strokeWidth,
                fontSize: fontSize,
                magnifyZoom: magnifyZoom
            )
        }
    }

    private func handleCaptureAnnotate(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let inPath = args["path"], !inPath.isEmpty else {
            return missingArg(cmd: cmd, arg: "path")
        }
        guard let source = ImageStudioRenderer.loadCGImage(fromPath: inPath) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Could not load image at '\(inPath)'.",
                hint: "Provide a readable PNG/JPEG/HEIF/WebP image path."
            ))
        }

        var annotations: [VectorAnnotation] = []
        if let rawAnns = args["annotations"], !rawAnns.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let data = rawAnns.data(using: .utf8),
                  let dtos = try? JSONDecoder().decode([AnnotationInputDTO].self, from: data) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "INVALID_ARGUMENT",
                    message: "Invalid JSON array for '--annotations'.",
                    hint: "Pass a JSON array of objects with kind, x, y, width, height, and optional text/magnifyZoom."
                ))
            }
            annotations = dtos.compactMap { $0.toVectorAnnotation() }
            if annotations.count != dtos.count {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "INVALID_ANNOTATION_KIND",
                    message: "One or more annotation objects had an unsupported 'kind'.",
                    hint: "Supported kinds: arrow, step_badge, rectangle, text, blur_redact, spotlight, crop, demo_sanitize, magnify_loupe."
                ))
            }
        }

        let formatRaw = args["format"] ?? "png"
        let format = Self.parseExportFormat(formatRaw)
        let scale = max(0.5, min(3.0, args["scale"].flatMap(Double.init) ?? 1.0))

        guard let rendered = ImageStudioRenderer.render(
            source: source,
            annotations: annotations,
            config: BeautifierConfig(),
            cropNormalized: nil,
            scale: scale
        ),
              let encoded = ImageStudioRenderer.encodeWithMetadata(rendered, format: format) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "EXPORT_FAILED",
                message: "Failed to render or encode annotated image in format '\(formatRaw)'.",
                hint: "Try --format png, png-optimized, webp, heic, jpeg, or pdf."
            ))
        }

        let requestedURL = args["out"].map { URL(fileURLWithPath: $0) } ?? vault.rootDirectory.appendingPathComponent(
            LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "annotated", ext: encoded.fileExtension)
        )
        do {
            let outURL = try LocalVaultStore.saveUnique(encoded.data, fileName: requestedURL.lastPathComponent,
                                                         in: requestedURL.deletingLastPathComponent())
            let entry = try? vault.recordEntry(
                fileName: outURL.lastPathComponent,
                filePath: outURL.path,
                mediaType: .image,
                width: rendered.width,
                height: rendered.height,
                byteCount: encoded.data.count,
                appName: "FerroCapture",
                ocrText: recognizedText(at: outURL),
                providerId: .local,
                tags: ["annotated", encoded.fileExtension],
                imageForHash: rendered
            )
            struct AnnotateDTO: Codable {
                let filePath: String
                let format: String
                let fileExtension: String
                let isFallback: Bool
                let width: Int
                let height: Int
                let byteCount: Int
                let annotationCount: Int
                let vaultEntryId: String?
            }
            return CliEnvelope.success(command: cmd, encodable: AnnotateDTO(
                filePath: outURL.path,
                format: format.rawValue,
                fileExtension: encoded.fileExtension,
                isFallback: encoded.isFallback,
                width: rendered.width,
                height: rendered.height,
                byteCount: encoded.data.count,
                annotationCount: annotations.count,
                vaultEntryId: entry?.id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "WRITE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check output directory permissions."
            ))
        }
    }

    private func handleVaultSemanticSearch(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let query = args["query"], !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return missingArg(cmd: cmd, arg: "query")
        }
        let limit = max(1, min(200, args["limit"].flatMap(Int.init) ?? 20))
        let entries = vault.allEntries()
        let semanticIndex = SemanticVaultIndex(stateDirectory: vault.rootDirectory)
        do {
            try semanticIndex.synchronize(entries: entries)
        } catch {
            return .failure(command: cmd, error: CliErrorDetail(code: "INDEX_UPDATE_FAILED",
                message: "Related search could not update.", hint: "Use vault-search for text results."))
        }

        let queryImg = args["image"].flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
        var semanticHits = semanticIndex.search(query: query, entries: entries, limit: limit, queryImage: queryImg)

        // Merge any exact FTS5 matches not already returned by SemanticVaultIndex
        let ftsMatches = vault.search(query: query, mediaType: nil, providerId: nil)
        let seen = Set(semanticHits.map(\.entry.id))
        for ftsEntry in ftsMatches where !seen.contains(ftsEntry.id) && semanticHits.count < limit {
            semanticHits.append(SemanticSearchHit(
                entry: ftsEntry,
                score: 0.25,
                textScore: 0.25,
                visualScore: 0,
                embeddingScore: 0,
                recencyScore: 0,
                matchedTerms: [query],
                reasons: [.textBm25]
            ))
        }

        struct HitDTO: Codable {
            let entry: VaultEntry
            let score: Double
            let textScore: Double
            let visualScore: Double
            let embeddingScore: Double
            let recencyScore: Double
            let matchedTerms: [String]
            let reasons: [String]
        }
        struct SemanticSearchDTO: Codable {
            let query: String
            let totalHits: Int
            let hits: [HitDTO]
        }
        let dtoHits = semanticHits.map {
            HitDTO(
                entry: $0.entry,
                score: $0.score,
                textScore: $0.textScore,
                visualScore: $0.visualScore,
                embeddingScore: $0.embeddingScore,
                recencyScore: $0.recencyScore,
                matchedTerms: $0.matchedTerms,
                reasons: $0.reasons.map(\.rawValue)
            )
        }
        return CliEnvelope.success(command: cmd, encodable: SemanticSearchDTO(
            query: query,
            totalHits: dtoHits.count,
            hits: dtoHits
        ))
    }

    func handleVaultDedupe(cmd: String, args: [String: String], selection: Set<String>? = nil) -> CliEnvelope {
        let maxDistance = max(0, min(64, arg(args, "max-distance", "max_distance").flatMap(Int.init) ?? 6))
        let apply = selection == nil && parseBool(args["apply"], default: false)
        let clusters = vault.findNearDuplicates(maxDistance: maxDistance, restrictedTo: selection)

        let members = Set(clusters.flatMap(\.memberIds)).compactMap { vault.entry(withId: $0) }
        let entries = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
        var duplicateIds: [String] = []
        for cluster in clusters {
            for memberId in cluster.memberIds where memberId != cluster.representativeId {
                guard let entry = entries[memberId], !entry.isKept, !entry.isLinked, entry.tags.isEmpty else { continue }
                duplicateIds.append(memberId)
            }
        }

        var deletedIds: [String] = []
        var reclaimedBytes: Int64 = 0
        if apply {
            for id in duplicateIds {
                guard let entry = entries[id] else { continue }
                do {
                    if try vault.removeEntry(withId: id, expectedRevision: entry.revision) {
                        deletedIds.append(id)
                        reclaimedBytes += Int64(max(0, entry.byteCount))
                    }
                } catch {
                    return .failure(command: cmd, error: CliErrorDetail(code: "DEDUPE_INTERRUPTED",
                        message: "Cleanup stopped after moving \(deletedIds.count) captures to Trash.",
                        hint: "Run vault-dedupe without --apply to review remaining duplicates."))
                }
            }
        }

        struct DedupeDTO: Codable {
            let dryRun: Bool
            let maxDistance: Int
            let clusterCount: Int
            let duplicateCount: Int
            let clusters: [DuplicateCluster]
            let deletedEntryIds: [String]
            let reclaimedBytes: Int64
        }
        return CliEnvelope.success(command: cmd, encodable: DedupeDTO(
            dryRun: !apply,
            maxDistance: maxDistance,
            clusterCount: clusters.count,
            duplicateCount: duplicateIds.count,
            clusters: clusters,
            deletedEntryIds: deletedIds,
            reclaimedBytes: reclaimedBytes
        ))
    }

    func handleVaultRetention(cmd: String, args: [String: String], selection: [VaultEntry]? = nil) -> CliEnvelope {
        let apply = selection == nil && parseBool(args["apply"], default: false)
        let maxAgeDays = arg(args, "max-age-days", "max_age_days").flatMap(Int.init) ?? 30
        let maxTotalBytes = arg(args, "max-total-bytes", "max_total_bytes").flatMap(Int64.init)
        let uploadedOnly = parseBool(arg(args, "uploaded-only", "uploaded_only"), default: true)
        let protectPinned = parseBool(arg(args, "protect-pinned-and-tagged", "protect_pinned_and_tagged"), default: true)
        let useTrash = parseBool(arg(args, "use-trash", "use_trash"), default: true)

        let policy = RetentionPolicy(
            enabled: true,
            maxAgeDays: maxAgeDays,
            maxTotalBytes: maxTotalBytes,
            uploadedOnly: uploadedOnly,
            protectPinnedAndTagged: protectPinned,
            useTrash: useTrash
        )
        let plan = RetentionPlanner.plan(entries: selection ?? vault.allEntries(), policy: policy)
        do {
            let exec = try RetentionPlanner.execute(plan: plan, dryRun: !apply, vault: vault)
            struct RetentionDTO: Codable {
                let dryRun: Bool
                let protectedCount: Int
                let reclaimableBytes: Int64
                let reclaimedBytes: Int64
                let useTrash: Bool
                let candidates: [RetentionCandidate]
                let deletedEntryIds: [String]
            }
            return CliEnvelope.success(command: cmd, encodable: RetentionDTO(
                dryRun: exec.dryRun,
                protectedCount: plan.protectedCount,
                reclaimableBytes: plan.reclaimableBytes,
                reclaimedBytes: exec.reclaimedBytes,
                useTrash: plan.useTrash,
                candidates: plan.candidates,
                deletedEntryIds: exec.deletedEntryIds
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "RETENTION_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check vault directory permissions."
            ))
        }
    }

    private func handleReplayAskAi(cmd: String, args: [String: String]) -> CliEnvelope {
        let lastSeconds = max(1.0, min(300.0, arg(args, "last-seconds", "last_seconds").flatMap(Double.init) ?? 30.0))
        let prompt = args["prompt"] ?? "What just happened and why did it fail?"
        let offlineOnly = parseBool(args["offline"], default: settingsStore.load().aiOfflineOnly)

        let videoURL: URL
        if let rawPath = args["path"], !rawPath.isEmpty {
            videoURL = URL(fileURLWithPath: rawPath)
        } else if let latestVideoPath = vault.allEntries().first(where: { $0.mediaType == .video && $0.filePath != nil })?.filePath {
            videoURL = URL(fileURLWithPath: latestVideoPath)
        } else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "No replay video found. Pass --path <video.mp4> or record a clip first.",
                hint: "Run `ferro-capture replay-save --json` or pass `--path`."
            ))
        }

        do {
            let result = try AsyncBridge.run {
                await ReplayCopilotService.analyzeReplay(
                    videoURL: videoURL,
                    lastSeconds: lastSeconds,
                    prompt: prompt,
                    provider: nil,
                    offlineOnly: offlineOnly
                )
            }
            struct ReplayAskDTO: Codable {
                let videoPath: String
                let summary: String
                let errorLines: [String]
                let keyframesAnalyzed: Int
                let usedOfflineFallback: Bool
                let modelLabel: String
                let transportUsed: String
                let redactedPiiCount: Int
                let proposals: [FerroCaptureProposal]
                let keyframes: [ReplayKeyframeSummary]
            }
            return CliEnvelope.success(command: cmd, encodable: ReplayAskDTO(
                videoPath: videoURL.path,
                summary: result.summary,
                errorLines: result.errorLines,
                keyframesAnalyzed: result.keyframesAnalyzed,
                usedOfflineFallback: result.usedOfflineFallback,
                modelLabel: result.modelLabel,
                transportUsed: result.transportUsed.rawValue,
                redactedPiiCount: result.redactedPiiCount,
                proposals: result.proposals,
                keyframes: result.keyframes
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "REPLAY_AI_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Verify the video path is readable and retry with --offline true."
            ))
        }
    }

    private func handleSopGenerate(cmd: String, args: [String: String]) -> CliEnvelope {
        let formatRaw = (args["format"] ?? "sop").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let format: WorkflowDocumentFormat
        switch formatRaw {
        case "pr", "pr-walkthrough", "pr_walkthrough": format = .prWalkthrough
        case "bug", "bug-ticket", "bug_ticket": format = .bugTicket
        default: format = .sopGuide
        }
        let appName = args["app"] ?? "FerroCapture"
        let videoURL = args["path"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let assetsDir = arg(args, "assets-dir", "assets_dir").flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let notes = arg(args, "notes", "text") ?? ""
        let captions: [CaptionCue] = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [CaptionCue(index: 1, startSec: 0, endSec: 5, text: notes)]

        do {
            let doc = try AsyncBridge.run {
                await WorkflowDocumentGenerator.generate(
                    videoURL: videoURL,
                    telemetry: [],
                    captions: captions,
                    format: format,
                    outputAssetsDir: assetsDir,
                    appName: appName
                )
            }
            var outputPath: String?
            if let out = args["out"], !out.isEmpty {
                let outURL = URL(fileURLWithPath: out)
                try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try doc.markdown.write(to: outURL, atomically: true, encoding: .utf8)
                outputPath = outURL.path
            }
            struct SopDTO: Codable {
                let format: String
                let title: String
                let outputPath: String?
                let stepCount: Int
                let keyframePaths: [String]
                let redactedPiiCount: Int
                let markdown: String
            }
            return CliEnvelope.success(command: cmd, encodable: SopDTO(
                format: doc.format.rawValue,
                title: doc.format.displayTitle,
                outputPath: outputPath,
                stepCount: doc.steps.count,
                keyframePaths: doc.keyframePaths,
                redactedPiiCount: doc.redactedPiiCount,
                markdown: doc.markdown
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "SOP_GENERATE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check --path and --out permissions."
            ))
        }
    }

    private func handleStudioExport(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let inPath = args["path"], !inPath.isEmpty else {
            return missingArg(cmd: cmd, arg: "path")
        }
        guard let source = ImageStudioRenderer.loadCGImage(fromPath: inPath) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Could not load image at '\(inPath)'.",
                hint: "Provide a readable PNG/JPEG/HEIF image path.",
                fixCommand: "ferro-capture studio-export --help --json"
            ))
        }
        let formatRaw = (args["format"] ?? "png").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let format = Self.parseExportFormat(formatRaw)
        let scale = max(0.5, min(3.0, args["scale"].flatMap(Double.init) ?? 1.0))
        let autoRedact = parseBool(arg(args, "auto-redact", "auto_redact"), default: false)

        var annotations: [VectorAnnotation] = []
        if autoRedact {
            let regions = (try? CaptureEngine.detectPiiRegions(inCGImage: source)) ?? []
            annotations = regions.map {
                VectorAnnotation(kind: .blurRedact, x: $0.x, y: $0.y, width: $0.width, height: $0.height)
            }
        }

        let config = BeautifierConfig()
        guard let rendered = ImageStudioRenderer.render(
            source: source,
            annotations: annotations,
            config: config,
            cropNormalized: nil,
            scale: scale
        ),
              let encoded = ImageStudioRenderer.encodeWithMetadata(rendered, format: format) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "EXPORT_FAILED",
                message: "Failed to render or encode image in format '\(formatRaw)'.",
                hint: "Try --format png, jpeg, pdf, or webp."
            ))
        }

        let requestedURL = args["out"].map { URL(fileURLWithPath: $0) } ?? vault.rootDirectory.appendingPathComponent(
            LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: "studio", ext: encoded.fileExtension)
        )
        do {
            let outURL = try LocalVaultStore.saveUnique(encoded.data, fileName: requestedURL.lastPathComponent,
                                                         in: requestedURL.deletingLastPathComponent())
            let entry = try? vault.recordEntry(
                fileName: outURL.lastPathComponent,
                filePath: outURL.path,
                mediaType: .image,
                width: rendered.width,
                height: rendered.height,
                byteCount: encoded.data.count,
                appName: "FerroCapture",
                ocrText: recognizedText(at: outURL),
                providerId: .local,
                tags: ["studio-export", encoded.fileExtension]
            )
            struct StudioExportDTO: Codable {
                let filePath: String
                let format: String
                let fileExtension: String
                let isFallback: Bool
                let scale: Double
                let width: Int
                let height: Int
                let byteCount: Int
                let redactedRegionsCount: Int
                let vaultEntryId: String?
            }
            return CliEnvelope.success(command: cmd, encodable: StudioExportDTO(
                filePath: outURL.path,
                format: format.rawValue,
                fileExtension: encoded.fileExtension,
                isFallback: encoded.isFallback,
                scale: scale,
                width: rendered.width,
                height: rendered.height,
                byteCount: encoded.data.count,
                redactedRegionsCount: annotations.count,
                vaultEntryId: entry?.id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "WRITE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check output directory permissions."
            ))
        }
    }

    private func handleVideoSilenceTrim(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let inPath = args["path"], !inPath.isEmpty else {
            return missingArg(cmd: cmd, arg: "path")
        }
        let sourceURL = URL(fileURLWithPath: inPath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Source video not found at '\(inPath)'.",
                hint: "Provide a readable .mp4 or .mov file path.",
                fixCommand: "ferro-capture video-silence-trim --help --json"
            ))
        }
        let thresholdDb = arg(args, "threshold-db", "threshold_db").flatMap(Float.init) ?? -42.0
        let minSilenceSec = arg(args, "min-silence-sec", "min_silence_sec").flatMap(Double.init) ?? 0.6
        do {
            let outURL = try videoOutput(explicit: args["out"], name: "trimmed", fileExtension: "mp4")
            let result = try AsyncBridge.run {
                let silence = try await SilenceDetector.detectAndTrim(
                    sourceURL: sourceURL,
                    thresholdDb: thresholdDb,
                    minSilenceSec: minSilenceSec
                )
                let exported = try await VideoExporter.export(
                    sourceURL: sourceURL,
                    to: outURL,
                    timeline: silence.timeline,
                    format: .mp4H264
                )
                return (silence, exported)
            }
            let silence = result.0
            let exported = result.1
            let entry = try? vault.recordEntry(
                fileName: exported.fileURL.lastPathComponent,
                filePath: exported.fileURL.path,
                mediaType: .video,
                width: exported.width,
                height: exported.height,
                byteCount: Int(min(exported.byteCount, Int64(Int.max))),
                appName: "FerroCapture",
                ocrText: "",
                providerId: .local,
                tags: ["video", "silence-trim"],
                durationSec: exported.durationSec
            )
            struct SilenceTrimDTO: Codable {
                let filePath: String
                let sourcePath: String
                let durationSec: Double
                let sourceDurationSec: Double
                let removedSeconds: Double
                let intervalCount: Int
                let width: Int
                let height: Int
                let byteCount: Int64
                let vaultEntryId: String?
            }
            return CliEnvelope.success(command: cmd, encodable: SilenceTrimDTO(
                filePath: exported.fileURL.path,
                sourcePath: sourceURL.path,
                durationSec: exported.durationSec,
                sourceDurationSec: silence.sourceDurationSec,
                removedSeconds: silence.removedSeconds,
                intervalCount: silence.intervalCount,
                width: exported.width,
                height: exported.height,
                byteCount: exported.byteCount,
                vaultEntryId: entry?.id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "SILENCE_TRIM_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Verify the input file is a valid playable video with an H.264/HEVC video track."
            ))
        }
    }

    // MARK: - Live Screen Recording & Rolling Replay

    private func handleRecordStart(cmd: String, args: [String: String], harness: String) -> CliEnvelope {
        let setup: (config: RecorderConfig, outputURL: URL)
        do {
            setup = try buildRecorderSetup(from: args)
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "INVALID_RECORD_ARGS",
                message: safeMessage(error.localizedDescription),
                hint: "Check --region x,y,w,h, --display, --fps, and --codec (h264|hevc).",
                fixCommand: "ferro-capture record-start --help --json"
            ))
        }

        if let blocked = checkPermissions(for: .videoRecord(includeMic: setup.config.captureMic), cmd: cmd) {
            return blocked
        }

        // Single-shot timed recording: record -> finalize MP4 -> index in vault -> return RecordingResult.
        if let durationRaw = args["duration"] {
            guard let durationSec = Double(durationRaw), durationSec > 0, durationSec.isFinite else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "INVALID_DURATION",
                    message: "Invalid '--duration' value '\(durationRaw)'.",
                    hint: "Pass a positive number of seconds, e.g. --duration 2.",
                    fixCommand: "ferro-capture record-start --help --json"
                ))
            }
            do {
                let result = try AsyncBridge.run { [recorder = self.recorder] in
                    _ = try await recorder.startRecording(config: setup.config, outputURL: setup.outputURL)
                    let sleepNs = UInt64((durationSec * 1_000_000_000.0).rounded())
                    try await Task.sleep(nanoseconds: sleepNs)
                    return try await recorder.stopRecording()
                }
                indexRecordingInVault(result)
                return CliEnvelope.success(command: cmd, encodable: result)
            } catch {
                _ = try? AsyncBridge.run { [recorder = self.recorder] in
                    await recorder.stop()
                }
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "RECORD_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Verify Screen Recording permission and active display access.",
                    fixCommand: "ferro-capture permissions --json"
                ))
            }
        }

        // Check if another recording session is already active (in-process or worker PID)
        if currentRecordingStatus().isRecording {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "ALREADY_RECORDING",
                message: "A recording session is already active.",
                hint: "Run `ferro-capture record-stop --json` before starting a new recording.",
                fixCommand: "ferro-capture record-stop --json"
            ))
        }

        // Persistent session inside long-lived MCP server (or non-CLI caller)
        if harness != "CLI" {
            do {
                let status = try AsyncBridge.run { [recorder = self.recorder] in
                    try await recorder.startRecording(config: setup.config, outputURL: setup.outputURL)
                }
                let now = Date()
                writeSessionControl(RecordingSessionControl(
                    pid: getpid(),
                    outputPath: status.outputPath ?? setup.outputURL.path,
                    startedAtISO: FastTimestamp.iso8601UTC(now),
                    startedAtEpochSec: now.timeIntervalSince1970,
                    codec: setup.config.resolvedCodec.rawValue,
                    width: setup.config.width,
                    height: setup.config.height,
                    fps: setup.config.fps,
                    hasSystemAudio: setup.config.captureSystemAudio,
                    hasMicrophone: setup.config.captureMic,
                    mode: "in_process",
                    status: "recording",
                    errorMessage: nil
                ))
                return CliEnvelope.success(command: cmd, encodable: status)
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "RECORD_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Verify Screen Recording permission and active display access.",
                    fixCommand: "ferro-capture permissions --json"
                ))
            }
        }

        // Cross-invocation CLI session: spawn detached worker owning SCStream until `record-stop`.
        removeSessionControl()
        try? FileManager.default.removeItem(at: lastResultURL)

        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        worker.arguments = Self.recordWorkerArguments(
            args: args,
            policy: policyGuard.policy,
            vaultRoot: vault.rootDirectory,
            outputURL: setup.outputURL
        )
        worker.standardInput = FileHandle.nullDevice
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice

        do {
            try worker.run()
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "RECORD_WORKER_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check executable permissions or pass --duration <sec> for single-shot recording.",
                fixCommand: "ferro-capture record-start --help --json"
            ))
        }

        // Wait up to 4.0s for the worker to confirm recording started or report a startup error.
        let deadline = Date().addingTimeInterval(4.0)
        while Date() < deadline {
            if let ctrl = readSessionControl() {
                if ctrl.status == "recording" {
                    return CliEnvelope.success(command: cmd, encodable: statusFromControl(ctrl))
                }
                if ctrl.status == "failed" {
                    let msg = ctrl.errorMessage ?? "Recording worker failed to start."
                    removeSessionControl()
                    return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                        code: "RECORD_FAILED",
                        message: safeMessage(msg),
                        hint: "Verify Screen Recording permission in System Settings.",
                        fixCommand: "ferro-capture permissions --json"
                    ))
                }
            }
            if !worker.isRunning {
                let fallback = readSessionControl()?.errorMessage ?? "Recording worker exited early (status \(worker.terminationStatus))."
                removeSessionControl()
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "RECORD_FAILED",
                    message: safeMessage(fallback),
                    hint: "Verify Screen Recording permission in System Settings.",
                    fixCommand: "ferro-capture permissions --json"
                ))
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        return CliEnvelope.success(command: cmd, encodable: RecordingStatus(
            isRecording: worker.isRunning,
            outputPath: setup.outputURL.path,
            elapsedSec: 0,
            replayWindowSec: setup.config.replayWindow.rawValue,
            replayBytes: 0,
            isPaused: false,
            codec: setup.config.resolvedCodec.rawValue,
            byteCount: 0,
            droppedFrames: 0
        ))
    }

    /// Every option `buildRecorderSetup` reads, except `out`, which is passed separately.
    private static let recordWorkerOptionKeys: Set<String> = [
        "display", "window-id", "window_id", "fps", "codec", "cursor", "system-audio", "system_audio",
        "mic", "replay-window", "replay_window", "region", "width", "height",
    ]

    /// Builds the detached worker's command line. The worker re-parses it and does not check policy again,
    /// so unknown keys and flag-like values are dropped: either could enable `--mic` or `--allow-av`.
    static func recordWorkerArguments(
        args: [String: String],
        policy: McpPolicyConfig,
        vaultRoot: URL,
        outputURL: URL
    ) -> [String] {
        var workerArgs = ["__record-worker", "--vault-root", vaultRoot.path, "--out", outputURL.path]
        if policy.allowAv { workerArgs.append("--allow-av") }
        if policy.allowUpload { workerArgs.append("--allow-upload") }
        if !policy.autoRedactPii { workerArgs.append("--no-auto-redact-pii") }
        for (k, v) in args.sorted(by: { $0.key < $1.key })
            where recordWorkerOptionKeys.contains(k) && !v.hasPrefix("--") {
            workerArgs.append("--\(k)")
            workerArgs.append(v)
        }
        return workerArgs
    }

    private func handleRecordStop(cmd: String) -> CliEnvelope {
        // 1. In-process session (MCP or direct caller)
        if recorder.status().isRecording {
            do {
                let result = try AsyncBridge.run { [recorder = self.recorder] in
                    try await recorder.stopRecording()
                }
                removeSessionControl()
                indexRecordingInVault(result)
                return CliEnvelope.success(command: cmd, encodable: result)
            } catch {
                removeSessionControl()
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "RECORD_STOP_FAILED",
                    message: safeMessage(error.localizedDescription),
                    hint: "Check disk space and output path permissions."
                ))
            }
        }

        // 2. Cross-invocation worker session
        guard let ctrl = readSessionControl() else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "NOT_RECORDING",
                message: "No active recording session to stop.",
                hint: "Start a recording first with `ferro-capture record-start --json`.",
                fixCommand: "ferro-capture record-status --json"
            ))
        }

        if ctrl.mode == "worker" && isProcessAlive(ctrl.pid) {
            kill(ctrl.pid, SIGTERM)
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline && isProcessAlive(ctrl.pid) {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

        if let data = try? Data(contentsOf: lastResultURL),
           let savedResult = try? JSONDecoder().decode(RecordingResult.self, from: data) {
            try? FileManager.default.removeItem(at: lastResultURL)
            removeSessionControl()
            return CliEnvelope.success(command: cmd, encodable: savedResult)
        }

        removeSessionControl()
        let outURL = URL(fileURLWithPath: ctrl.outputPath)
        guard FileManager.default.fileExists(atPath: outURL.path) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "RECORD_STOP_FAILED",
                message: ctrl.errorMessage ?? "Recording session ended without writing an output file.",
                hint: "Retry with `ferro-capture record-start --duration 2 --json` to verify capture access.",
                fixCommand: "ferro-capture permissions --json"
            ))
        }

        let elapsed = max(0, Date().timeIntervalSince1970 - ctrl.startedAtEpochSec)
        let result = RecordingResult(
            fileURL: outURL,
            durationSec: elapsed,
            byteCount: Int64(Self.fileByteCount(at: outURL)),
            codec: ctrl.codec,
            width: ctrl.width,
            height: ctrl.height,
            fps: ctrl.fps,
            hasSystemAudio: ctrl.hasSystemAudio,
            hasMicrophone: ctrl.hasMicrophone
        )
        indexRecordingInVault(result)
        return CliEnvelope.success(command: cmd, encodable: result)
    }

    private func handleReplaySave(cmd: String, args: [String: String]) -> CliEnvelope {
        let lastSeconds = arg(args, "last-seconds", "last_seconds", "seconds").flatMap(Double.init)
        let codec = VideoCodec.from(raw: args["codec"] ?? "h264")
        let outURL: URL
        do {
            outURL = try videoOutput(explicit: args["out"], name: "replay", fileExtension: codec.fileExtension)
        } catch {
            return .failure(command: cmd, error: CliErrorDetail(code: "REPLAY_OUTPUT_UNAVAILABLE",
                message: "Could not create a new replay file.", hint: "Choose a new output filename."))
        }
        do {
            let result = try AsyncBridge.run { [recorder = self.recorder] in
                try await recorder.saveRetroactiveReplay(lastSeconds: lastSeconds, to: outURL, codec: codec)
            }
            indexRecordingInVault(result)
            return CliEnvelope.success(command: cmd, encodable: result)
        } catch let localError {
            let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: BuildIdentity.bundleID)
            if !runningApps.isEmpty {
                let ipcResult = Self.sendReplaySaveIpc(
                    outputPath: outURL.path,
                    lastSeconds: lastSeconds,
                    timeoutSec: 5.0
                )
                if let resp = ipcResult {
                    if resp.ok, let savedPath = resp.filePath, !savedPath.isEmpty {
                        let savedURL = URL(fileURLWithPath: savedPath)
                        let result = RecordingResult(
                            fileURL: savedURL,
                            durationSec: resp.durationSec ?? 0,
                            byteCount: resp.byteCount ?? Int64(Self.fileByteCount(at: savedURL)),
                            codec: codec.rawValue,
                            width: resp.width ?? 0,
                            height: resp.height ?? 0,
                            fps: 60,
                            hasSystemAudio: false,
                            hasMicrophone: false
                        )
                        indexRecordingInVault(result)
                        return CliEnvelope.success(command: cmd, encodable: result)
                    }
                    return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                        code: "REPLAY_SAVE_FAILED",
                        message: safeMessage(resp.error ?? "Running FerroCapture.app failed to save replay buffer."),
                        hint: "Ensure rolling replay monitoring is active in FerroCapture.app (Settings -> Capture & Audio).",
                        fixCommand: "ferro-capture record-status --json"
                    ))
                }
            }
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "REPLAY_SAVE_FAILED",
                message: safeMessage(localError.localizedDescription),
                hint: "Start FerroCapture.app with rolling replay active, or start a recording with `ferro-capture record-start`.",
                fixCommand: "ferro-capture record-status --json"
            ))
        }
    }

    static func sendReplaySaveIpc(
        outputPath: String?,
        lastSeconds: Double?,
        timeoutSec: TimeInterval = 5.0,
        notificationName: Notification.Name = ReplaySaveIpcContract.notificationName
    ) -> ReplaySaveIpcResponse? {
        let reqId = UUID().uuidString
        let tmpDir = FileManager.default.temporaryDirectory
        let reqURL = tmpDir.appendingPathComponent("fc-replay-req-\(reqId).json")
        let respURL = tmpDir.appendingPathComponent("fc-replay-resp-\(reqId).json")
        defer {
            try? FileManager.default.removeItem(at: reqURL)
            try? FileManager.default.removeItem(at: respURL)
        }
        let req = ReplaySaveIpcRequest(
            requestId: reqId,
            responsePath: respURL.path,
            outputPath: outputPath,
            lastSeconds: lastSeconds
        )
        guard let reqData = try? JSONEncoder().encode(req),
              (try? reqData.write(to: reqURL, options: .atomic)) != nil else {
            return nil
        }
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: reqURL.path,
            userInfo: nil,
            deliverImmediately: true
        )
        let deadline = Date().addingTimeInterval(max(0.1, timeoutSec))
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: respURL.path),
               let data = try? Data(contentsOf: respURL),
               let decoded = try? JSONDecoder().decode(ReplaySaveIpcResponse.self, from: data),
               decoded.requestId == reqId {
                return decoded
            }
            if !RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        return nil
    }

    private func currentRecordingStatus() -> RecordingStatus {
        let local = recorder.status()
        if local.isRecording {
            return local
        }
        guard let ctrl = readSessionControl() else {
            return local
        }
        if ctrl.status == "recording" && isProcessAlive(ctrl.pid) {
            return statusFromControl(ctrl)
        }
        // Clean up stale session file
        removeSessionControl()
        return local
    }

    private func statusFromControl(_ ctrl: RecordingSessionControl) -> RecordingStatus {
        let elapsed = max(0, Date().timeIntervalSince1970 - ctrl.startedAtEpochSec)
        let bytes = Int64(Self.fileByteCount(at: URL(fileURLWithPath: ctrl.outputPath)))
        return RecordingStatus(
            isRecording: true,
            outputPath: ctrl.outputPath,
            elapsedSec: elapsed,
            replayWindowSec: recorder.replayWindow().rawValue,
            replayBytes: recorder.replayBuffer.currentBytes(),
            isPaused: false,
            codec: ctrl.codec,
            byteCount: bytes,
            droppedFrames: 0
        )
    }

    private func buildRecorderSetup(from args: [String: String]) throws -> (config: RecorderConfig, outputURL: URL) {
        let displayId = args["display"].flatMap(UInt32.init)
        let windowId = arg(args, "window-id", "window_id").flatMap(UInt32.init)
        let fps = min(120, max(1, args["fps"].flatMap(Int.init) ?? 60))
        let codec = VideoCodec.from(raw: args["codec"] ?? "h264")
        let showCursor = parseBool(args["cursor"], default: true)
        let systemAudio = parseBool(arg(args, "system-audio", "system_audio"), default: false)
        let mic = parseBool(args["mic"], default: false)
        let replaySec = arg(args, "replay-window", "replay_window").flatMap(Int.init) ?? 60
        let replayWindow = RollingReplayWindow(rawValue: replaySec) ?? .sec60

        var target: CaptureTarget = .display(displayID: displayId)
        var defaultWidth = 1920
        var defaultHeight = 1080

        if let regionStr = args["region"], !regionStr.isEmpty {
            let rect = try Self.parseRegionRect(regionStr)
            target = .region(rect, displayID: displayId)
            defaultWidth = max(16, Int(rect.width.rounded()) & ~1)
            defaultHeight = max(16, Int(rect.height.rounded()) & ~1)
        } else if let wid = windowId {
            target = .window(windowID: wid)
            if let win = CaptureEngine.listWindows(limit: 100).first(where: { $0.id == Int(wid) }) {
                defaultWidth = max(16, win.width & ~1)
                defaultHeight = max(16, win.height & ~1)
            }
        } else {
            let displays = CaptureEngine.listDisplays()
            let chosen = displays.first(where: { $0.id == displayId }) ?? displays.first(where: \.isPrimary) ?? displays.first
            if let chosen {
                var pw = max(16, Int((Double(chosen.width) * chosen.scale).rounded()))
                var ph = max(16, Int((Double(chosen.height) * chosen.scale).rounded()))
                // Cap default auto-size for H.264 compatibility on 5K/6K displays unless overridden explicitly.
                if codec == .h264 && pw > 3840 {
                    let ratio = 3840.0 / Double(pw)
                    pw = 3840
                    ph = max(16, Int((Double(ph) * ratio).rounded()))
                }
                defaultWidth = pw & ~1
                defaultHeight = ph & ~1
            }
        }

        let width = args["width"].flatMap(Int.init) ?? defaultWidth
        let height = args["height"].flatMap(Int.init) ?? defaultHeight
        let settings = settingsStore.load()
        let excludedIDs = CaptureEngine.excludedWindowIDs(for: settings.livePrivacyRules)

        let config = RecorderConfig(
            width: width,
            height: height,
            fps: fps,
            codec: codec.rawValue,
            captureSystemAudio: systemAudio,
            captureMic: mic,
            target: target,
            replayWindow: replayWindow,
            showCursor: showCursor,
            excludedWindowIDs: excludedIDs
        ).validated()

        let outURL = try videoOutput(explicit: args["out"], name: "record", fileExtension: codec.fileExtension)
        return (config, outURL)
    }

    private func indexRecordingInVault(_ result: RecordingResult) {
        _ = try? vault.recordEntry(
            fileName: result.fileURL.lastPathComponent,
            filePath: result.fileURL.path,
            mediaType: .video,
            width: result.width,
            height: result.height,
            byteCount: Int(min(result.byteCount, Int64(Int.max))),
            appName: "FerroCapture",
            ocrText: "",
            providerId: .local,
            tags: ["recording", result.codec],
            durationSec: result.durationSec
        )
    }

    private func readSessionControl() -> RecordingSessionControl? {
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        return try? JSONDecoder().decode(RecordingSessionControl.self, from: data)
    }

    private func writeSessionControl(_ control: RecordingSessionControl) {
        guard let data = try? JSONEncoder().encode(control) else { return }
        try? data.write(to: sessionURL, options: .atomic)
    }

    private func writeSessionFailure(message: String) {
        let now = Date()
        let control = RecordingSessionControl(
            pid: getpid(),
            outputPath: "",
            startedAtISO: FastTimestamp.iso8601UTC(now),
            startedAtEpochSec: now.timeIntervalSince1970,
            codec: "h264",
            width: 0,
            height: 0,
            fps: 0,
            hasSystemAudio: false,
            hasMicrophone: false,
            mode: "worker",
            status: "failed",
            errorMessage: safeMessage(message)
        )
        writeSessionControl(control)
    }

    private func writeLastRecordingResult(_ result: RecordingResult) {
        guard let data = try? JSONEncoder().encode(result) else { return }
        try? data.write(to: lastResultURL, options: .atomic)
    }

    private func removeSessionControl() {
        try? FileManager.default.removeItem(at: sessionURL)
    }

    private func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    // MARK: - Live Storage Upload & DLQ Retry

    private func handleStorageUpload(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let providerRaw = args["provider"], let pid = StorageProviderId(rawValue: providerRaw) else {
            return missingArg(cmd: cmd, arg: "provider")
        }
        guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
        guard let entry = vault.entry(withId: id) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "NOT_FOUND",
                message: "Vault entry '\(id)' not found.",
                hint: "Run vault-search to inspect valid entry IDs.",
                fixCommand: "ferro-capture vault-search --json"
            ))
        }
        guard let filePath = entry.filePath, FileManager.default.fileExists(atPath: filePath) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Capture file for '\(entry.fileName)' does not exist on disk.",
                hint: "Verify the file still exists in ~/Pictures/\(BuildIdentity.dataFolder).",
                fixCommand: "ferro-capture vault-get --id \(id) --json"
            ))
        }

        let fileURL = URL(fileURLWithPath: filePath)
        guard let fileData = try? Data(contentsOf: fileURL) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_READ_FAILED",
                message: "Unable to read capture file bytes for '\(entry.fileName)'.",
                hint: "Check read permissions on the vault directory."
            ))
        }

        let env = UploadEnvelope(
            correlationId: UUID().uuidString,
            vaultEntryId: id,
            providerId: pid,
            fileName: entry.fileName,
            sha256: CaptureEngine.sha256Hex(of: fileData),
            byteCount: fileData.count
        )

        do {
            let outcome = try AsyncBridge.run { [uploadService = self.uploadService] in
                await uploadService.upload(envelope: env, fileURL: fileURL, isOnline: true)
            }
            if let errMsg = outcome.errorMessage {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "UPLOAD_FAILED",
                    message: safeMessage(errMsg),
                    hint: "Sign in or configure credentials in Settings -> Storage Providers. The upload was queued in the offline DLQ.",
                    fixCommand: "ferro-capture storage-queue-status --json"
                ))
            }
            if outcome.receipt.status != .queuedOffline, pid != .local {
                do {
                    try vault.updateDetails(id: entry.id, expectedRevision: entry.revision, providerId: pid,
                                            uploadStatus: "Uploaded", shareLink: outcome.shareLink ?? "")
                } catch {
                    return .failure(command: cmd, error: CliErrorDetail(code: "RECEIPT_UPDATE_FAILED",
                        message: "Upload completed but Vault could not save the receipt.",
                        hint: "Check the remote file and the current capture before retrying."))
                }
            }
            struct UploadDTO: Codable {
                let receipt: UploadReceipt
                let shareLink: String?
                let vaultEntryId: String
            }
            return CliEnvelope.success(command: cmd, encodable: UploadDTO(
                receipt: outcome.receipt,
                shareLink: outcome.shareLink,
                vaultEntryId: id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "UPLOAD_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check provider sign-in and network connectivity."
            ))
        }
    }

    private func handleStorageRetryDlq(cmd: String) -> CliEnvelope {
        var state = loadUploadQueueState()
        let pending = state.dlq
        guard !pending.isEmpty else {
            return CliEnvelope.success(command: cmd, encodable: [UploadReceipt]())
        }

        var receipts: [UploadReceipt] = []
        var remaining: [UploadEnvelope] = []
        var completed = Set(state.completedDigests)

        for env in pending {
            let key = "\(env.providerId.rawValue):\(env.sha256)"
            if completed.contains(key) {
                let dup = UploadReceipt(
                    correlationId: env.correlationId,
                    providerId: env.providerId,
                    fileName: env.fileName,
                    sha256: env.sha256,
                    status: .deduplicated,
                    remotePath: "\(env.providerId.rawValue)/\(env.fileName)",
                    timestampISO: FastTimestamp.iso8601UTC()
                )
                receipts.append(dup)
                continue
            }

            guard let filePath = vault.entry(withId: env.vaultEntryId)?.filePath,
                  FileManager.default.fileExists(atPath: filePath),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)) else {
                remaining.append(env)
                receipts.append(UploadReceipt(
                    correlationId: env.correlationId,
                    providerId: env.providerId,
                    fileName: env.fileName,
                    sha256: env.sha256,
                    status: .queuedOffline,
                    remotePath: "pending://\(env.providerId.rawValue)/\(env.fileName)",
                    timestampISO: FastTimestamp.iso8601UTC()
                ))
                continue
            }

            do {
                let adapter = uploadService.adapter(for: env.providerId)
                let outcome = try AsyncBridge.run {
                    try await adapter.upload(envelope: env, data: data)
                }
                completed.insert(key)
                receipts.append(UploadReceipt(
                    correlationId: env.correlationId,
                    providerId: env.providerId,
                    fileName: env.fileName,
                    sha256: env.sha256,
                    status: .uploaded,
                    remotePath: outcome.remotePath,
                    timestampISO: FastTimestamp.iso8601UTC()
                ))
            } catch {
                remaining.append(env)
                receipts.append(UploadReceipt(
                    correlationId: env.correlationId,
                    providerId: env.providerId,
                    fileName: env.fileName,
                    sha256: env.sha256,
                    status: .queuedOffline,
                    remotePath: "pending://\(env.providerId.rawValue)/\(env.fileName)",
                    timestampISO: FastTimestamp.iso8601UTC()
                ))
            }
        }

        state.completedDigests = Array(completed).sorted()
        state.receipts = Array((state.receipts + receipts).suffix(200))
        state.dlq = remaining
        saveUploadQueueState(state)
        return CliEnvelope.success(command: cmd, encodable: receipts)
    }

    private func loadUploadQueueState() -> PersistedUploadQueueState {
        guard let data = try? Data(contentsOf: uploadQueueURL),
              let state = try? JSONDecoder().decode(PersistedUploadQueueState.self, from: data) else {
            return PersistedUploadQueueState(completedDigests: [], receipts: [], dlq: [])
        }
        return state
    }

    private func saveUploadQueueState(_ state: PersistedUploadQueueState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: uploadQueueURL, options: .atomic)
    }

    // MARK: - Live Pipelines (`pipelines.json` shared with GUI)

    private func loadPipelines() -> [PipelineDefinition] {
        guard let data = try? Data(contentsOf: pipelinesURL),
              let saved = try? JSONDecoder().decode([PipelineDefinition].self, from: data),
              !saved.isEmpty else {
            return PipelineDefinition.defaultPipelines
        }
        return saved
    }

    private func handlePipelineRun(cmd: String, args: [String: String]) -> CliEnvelope {
        guard let pid = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
        guard let pipe = loadPipelines().first(where: { $0.id == pid }) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "PIPELINE_NOT_FOUND",
                message: "Pipeline '\(pid)' not found.",
                hint: "Run pipeline-list to inspect available pipelines.",
                fixCommand: "ferro-capture pipeline-list --json"
            ))
        }

        struct StepOutcome: Codable {
            let step: String
            let status: String
            let detail: String
        }
        struct PipelineRunDTO: Codable {
            let id: String
            let name: String
            let executedSteps: [StepOutcome]
            let vaultEntryId: String?
            let filePath: String?
            let redactedFindingsCount: Int
            let shareLink: String?
            let clipboardUpdated: Bool
        }

        var capturedSource: CliStillSource?
        var activeImageURL: URL? = args["path"].map { URL(fileURLWithPath: $0) }
        let needsLiveCapture = pipe.steps.contains { $0.lowercased().contains("capture") }
            && (activeImageURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true)
        if needsLiveCapture, let blocked = checkPermissions(for: .pipelineCapture, cmd: cmd) {
            return blocked
        }
        var ocrText = ""
        var redactedFindingsCount = 0
        var savedEntry: VaultEntry?
        var shareLink: String?
        var clipboardUpdated = false
        var outcomes: [StepOutcome] = []

        for step in pipe.steps {
            let lower = step.lowercased()
            if lower.contains("capture") {
                if let existing = activeImageURL, FileManager.default.fileExists(atPath: existing.path) {
                    outcomes.append(StepOutcome(step: step, status: "ok", detail: "Reused \(existing.lastPathComponent)"))
                    continue
                }
                let mode = lower.contains("window") ? "window" : (lower.contains("display") ? "display" : "region")
                do {
                    let wid = arg(args, "window-id", "window_id").flatMap(Int.init)
                    let displayId = args["display"].flatMap(UInt32.init)
                    let source = CliStillSource.resolve(mode: mode, windowID: wid)
                    let finalized = try captureStillImageViaScreenCaptureKit(
                        source: source, region: args["region"], displayId: displayId, explicitOutputURL: nil, appSlug: pipe.id)
                    capturedSource = source
                    activeImageURL = finalized.finalURL
                    outcomes.append(StepOutcome(step: step, status: "ok", detail: "Captured \(finalized.finalURL.lastPathComponent)"))
                } catch {
                    outcomes.append(StepOutcome(step: step, status: "failed", detail: safeMessage(error.localizedDescription)))
                    return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                        code: "PIPELINE_STEP_FAILED",
                        message: "Step '\(step)' failed: \(safeMessage(error.localizedDescription))",
                        hint: "Pass --path <image> to run against an existing file, or verify Screen Recording permission.",
                        fixCommand: "ferro-capture permissions --json"
                    ))
                }
            } else if lower.contains("ocr") || lower.contains("vision") {
                guard let url = activeImageURL else {
                    outcomes.append(StepOutcome(step: step, status: "skipped", detail: "No image available for OCR"))
                    continue
                }
                do {
                    ocrText = try CaptureEngine.extractText(fromImageURL: url)
                    outcomes.append(StepOutcome(step: step, status: "ok", detail: "Extracted \(ocrText.count) chars"))
                } catch {
                    outcomes.append(StepOutcome(step: step, status: "failed", detail: safeMessage(error.localizedDescription)))
                }
            } else if lower.contains("redact") || lower.contains("secret") || lower.contains("pii") || lower.contains("sanitize") {
                if ocrText.isEmpty, let url = activeImageURL {
                    ocrText = (try? CaptureEngine.extractText(fromImageURL: url)) ?? ""
                }
                let scan = PiiScanner.scan(text: ocrText)
                ocrText = scan.redactedText
                redactedFindingsCount = scan.findings.count
                outcomes.append(StepOutcome(step: step, status: "ok", detail: "Masked \(scan.findings.count) PII/secret hit(s)"))
            } else if lower.contains("save") || lower.contains("vault") {
                guard let url = activeImageURL else {
                    outcomes.append(StepOutcome(step: step, status: "skipped", detail: "No artifact to save"))
                    continue
                }
                let dims = CaptureEngine.imageDimensions(at: url)
                let bytes = Self.fileByteCount(at: url)
                do {
                    let entry = try vault.recordEntry(
                        fileName: url.lastPathComponent,
                        filePath: url.path,
                        mediaType: .image,
                        width: dims?.width ?? 0,
                        height: dims?.height ?? 0,
                        byteCount: bytes,
                        appName: capturedSource?.appName ?? "Pipeline",
                        ocrText: policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: ocrText).redactedText : ocrText,
                        providerId: .local,
                        tags: ["pipeline", pipe.id],
                        windowTitle: capturedSource?.windowTitle ?? ""
                    )
                    savedEntry = entry
                    outcomes.append(StepOutcome(step: step, status: "ok", detail: "Indexed vault entry \(entry.id)"))
                } catch {
                    outcomes.append(StepOutcome(step: step, status: "failed", detail: safeMessage(error.localizedDescription)))
                }
            } else if lower.contains("upload") {
                guard policyGuard.policy.allowUpload else {
                    outcomes.append(StepOutcome(step: step, status: "skipped_policy_upload_disabled", detail: "Pass --allow-upload to enable cloud upload"))
                    continue
                }
                guard let url = activeImageURL, let data = try? Data(contentsOf: url) else {
                    outcomes.append(StepOutcome(step: step, status: "skipped", detail: "No file available to upload"))
                    continue
                }
                let targetProvider = args["provider"].flatMap(StorageProviderId.init(rawValue:)) ?? Self.detectProvider(from: lower)
                let entryId = savedEntry?.id ?? UUID().uuidString
                let env = UploadEnvelope(
                    correlationId: UUID().uuidString,
                    vaultEntryId: entryId,
                    providerId: targetProvider,
                    fileName: url.lastPathComponent,
                    sha256: CaptureEngine.sha256Hex(of: data),
                    byteCount: data.count
                )
                do {
                    let res = try AsyncBridge.run { [uploadService = self.uploadService] in
                        await uploadService.upload(envelope: env, fileURL: url, isOnline: true)
                    }
                    if let errMsg = res.errorMessage {
                        outcomes.append(StepOutcome(step: step, status: "queued_offline", detail: safeMessage(errMsg)))
                    } else {
                        shareLink = res.shareLink
                        outcomes.append(StepOutcome(step: step, status: "ok", detail: "Uploaded to \(targetProvider.rawValue)"))
                    }
                } catch {
                    outcomes.append(StepOutcome(step: step, status: "failed", detail: safeMessage(error.localizedDescription)))
                }
            } else if lower.contains("copy") || lower.contains("clipboard") || lower.contains("link") {
                let payload = shareLink ?? (ocrText.isEmpty ? activeImageURL?.path : ocrText)
                if let payload, !payload.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(payload, forType: .string)
                    clipboardUpdated = true
                    outcomes.append(StepOutcome(step: step, status: "ok", detail: "Copied \(payload.count) chars to clipboard"))
                } else {
                    outcomes.append(StepOutcome(step: step, status: "skipped", detail: "Nothing to copy"))
                }
            } else {
                outcomes.append(StepOutcome(step: step, status: "ok", detail: "No-op custom step"))
            }
        }

        return CliEnvelope.success(command: cmd, encodable: PipelineRunDTO(
            id: pipe.id,
            name: pipe.name,
            executedSteps: outcomes,
            vaultEntryId: savedEntry?.id,
            filePath: activeImageURL?.path,
            redactedFindingsCount: redactedFindingsCount,
            shareLink: shareLink,
            clipboardUpdated: clipboardUpdated
        ))
    }

    // MARK: - AI Analyze (Local Ollama with Deterministic Offline Fallback)

    private static func offlineEvidence(_ brief: VaultBrief, mode: String) -> String {
        let context = mode == "bug-report"
            ? "# Bug report draft\n\nReproduction steps and expected behavior need confirmation.\n\n"
            : "# Error context\n\n"
        return context + brief.markdown
    }

    func handleAiAnalyze(cmd: String, args: [String: String], brief: VaultBrief? = nil) -> CliEnvelope {
        guard let text = brief?.markdown ?? args["text"] else { return missingArg(cmd: cmd, arg: "text") }
        let mode = args["mode"] ?? "stacktrace-pack"
        let app = brief == nil ? args["app"] ?? "Unknown" : "Selected captures"
        let model = args["model"] ?? "qwen2.5vl"
        let offlineOnly = parseBool(args["offline"], default: brief != nil)
        let imageURL = args["path"].map { URL(fileURLWithPath: $0) }
        let dims = imageURL.flatMap { CaptureEngine.imageDimensions(at: $0) }

        let prompt: String
        switch mode {
        case "bug-report":
            prompt = "Write a concise bug report for app '\(app)' based on this captured text:\n\(text)"
        case "design-xray":
            let sizeLabel = dims.map { "\($0.width)x\($0.height)" } ?? "unknown size"
            prompt = "Provide a Design & Accessibility X-Ray (\(sizeLabel)) checklist for:\n\(text)"
        default:
            prompt = "Summarize this stacktrace or error context for app '\(app)':\n\(text)"
        }

        struct AiDTO: Codable {
            let mode: String
            let model: String
            let offline: Bool
            let output: String
            let proposals: [FerroCaptureProposal]
            var sources: [VaultSourceRef]?
        }

        if let brief, offlineOnly {
            return .success(command: cmd, encodable: AiDTO(
                mode: mode, model: "Offline", offline: true, output: Self.offlineEvidence(brief, mode: mode),
                proposals: [], sources: brief.sources))
        }

        let dominantHex = (mode == "design-xray" ? imageURL.flatMap { CaptureEngine.sampleDominantHex(at: $0) } : nil) ?? ""

        if mode == "design-xray" && offlineOnly {
            let output = AiAssistService.buildDesignXRay(
                width: dims?.width ?? 0,
                height: dims?.height ?? 0,
                hexSample: dominantHex
            )
            return CliEnvelope.success(command: cmd, encodable: AiDTO(
                mode: mode,
                model: "Offline Vision & Regex",
                offline: true,
                output: output,
                proposals: []
            ))
        }

        let response = (try? AsyncBridge.run {
            await AiAssistService.runVisionOrTextWithFallback(
                prompt: prompt,
                model: model,
                imageURL: imageURL,
                ocrContext: text,
                appName: app,
                allowProposals: brief == nil,
                offlineOnly: offlineOnly
            )
        })
        if let response {
            let output: String
            if let brief, response.usedOfflineFallback {
                output = Self.offlineEvidence(brief, mode: mode)
            } else if mode == "design-xray" && response.usedOfflineFallback {
                output = AiAssistService.buildDesignXRay(
                    width: dims?.width ?? 0,
                    height: dims?.height ?? 0,
                    hexSample: dominantHex
                )
            } else {
                output = response.visibleText
            }
            return CliEnvelope.success(command: cmd, encodable: AiDTO(
                mode: mode,
                model: response.modelLabel,
                offline: response.usedOfflineFallback,
                output: output,
                proposals: brief == nil ? response.proposals : [],
                sources: brief?.sources
            ))
        }

        let fallback: String
        switch mode {
        case "bug-report":
            fallback = AiAssistService.buildBugReport(title: "Captured Issue", observedText: text, appName: app)
        case "design-xray":
            fallback = AiAssistService.buildDesignXRay(
                width: dims?.width ?? 0,
                height: dims?.height ?? 0,
                hexSample: dominantHex
            )
        default:
            fallback = AiAssistService.buildStacktracePack(rawText: text, appName: app)
        }
        return CliEnvelope.success(command: cmd, encodable: AiDTO(
            mode: mode,
            model: "Offline Vision & Regex",
            offline: true,
            output: fallback,
            proposals: [],
            sources: brief?.sources
        ))
    }

    // MARK: - In-Process ScreenCaptureKit Still Capture

    private func captureStillImageViaScreenCaptureKit(
        source: CliStillSource,
        region: String?,
        displayId: UInt32?,
        explicitOutputURL: URL?,
        appSlug: String? = nil
    ) throws -> FinalizedCapture {
        let settings = settingsStore.load()
        let includeCursor = settings.includeCursorInStillCapture
        let includeShadow = settings.includeWindowShadow
        let excludedIDs = CaptureEngine.excludedWindowIDs(for: settings.livePrivacyRules)

        let cgImage: CGImage = try AsyncBridge.run {
            switch source.mode {
            case "window":
                guard let resolvedId = source.windowID else {
                    throw NSError(
                        domain: "FerroCaptureCli.Capture",
                        code: 404,
                        userInfo: [NSLocalizedDescriptionKey: "No visible window found. Pass --window-id <id> from ferro-capture list-windows --json."]
                    )
                }
                return try await CaptureEngine.captureWindowImage(
                    windowID: resolvedId,
                    includeWindowShadow: includeShadow,
                    includeCursor: includeCursor
                )
            case "region":
                if let rawRegion = region, !rawRegion.isEmpty {
                    let rect = try Self.parseRegionRect(rawRegion)
                    return try await CaptureEngine.captureRegionImage(
                        rect: rect,
                        includeCursor: includeCursor,
                        excludedWindowNumbers: excludedIDs
                    )
                }
                return try await CaptureEngine.captureDisplaySnapshot(
                    displayID: displayId,
                    includeCursor: includeCursor,
                    excludedWindowNumbers: excludedIDs
                )
            default:
                return try await CaptureEngine.captureDisplaySnapshot(
                    displayID: displayId,
                    includeCursor: includeCursor,
                    excludedWindowNumbers: excludedIDs
                )
            }
        }

        let targetDisplay = displayId ?? CGMainDisplayID()
        let backingScale = CGDisplayCopyDisplayMode(targetDisplay).map {
            $0.width > 0 ? Double($0.pixelWidth) / Double($0.width) : 2.0
        } ?? 2.0

        return try source.finalize(cgImage, output: explicitOutputURL, directory: vault.rootDirectory,
                                   settings: settings, scale: backingScale, appSlug: appSlug)
    }

    // MARK: - Video Reframe (Geometry + Real MP4 Export)

    private func handleVideoReframe(cmd: String, args: [String: String]) -> CliEnvelope {
        let aspectLabel = (args["aspect"] ?? "9:16").trimmingCharacters(in: .whitespacesAndNewlines)
        let targetAspect: Double
        switch aspectLabel {
        case "1:1": targetAspect = 1.0
        case "4:5": targetAspect = 4.0 / 5.0
        case "16:9": targetAspect = 16.0 / 9.0
        default: targetAspect = 9.0 / 16.0
        }
        let focusX = min(1.0, max(0.0, arg(args, "focus-x", "focus_x").flatMap(Double.init) ?? 0.5))
        let focusY = min(1.0, max(0.0, arg(args, "focus-y", "focus_y").flatMap(Double.init) ?? 0.5))

        guard let inPath = args["path"], !inPath.isEmpty else {
            let w = args["width"].flatMap(Int.init) ?? 3840
            let h = args["height"].flatMap(Int.init) ?? 2160
            let crop = DynamicReframer.cropRect(
                sourceWidth: w,
                sourceHeight: h,
                targetAspect: targetAspect,
                focusX: focusX,
                focusY: focusY
            )
            return CliEnvelope.success(command: cmd, encodable: crop)
        }

        let sourceURL = URL(fileURLWithPath: inPath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "FILE_MISSING",
                message: "Source video not found at '\(inPath)'.",
                hint: "Provide a readable .mp4 or .mov file path.",
                fixCommand: "ferro-capture video-reframe --help --json"
            ))
        }

        do {
            let outURL = try videoOutput(explicit: args["out"], name: "reframed", fileExtension: "mp4")
            let (crop, exported) = try AsyncBridge.run { () -> (ReframeCropRect, VideoExportResult) in
                let asset = AVURLAsset(url: sourceURL)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard let videoTrack = tracks.first else {
                    throw NSError(
                        domain: "FerroCaptureCli.Reframe",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Video file contains no video track."]
                    )
                }
                let naturalSize = try await videoTrack.load(.naturalSize)
                let transform = try await videoTrack.load(.preferredTransform)
                let displayRect = CGRect(origin: .zero, size: naturalSize).applying(transform)
                let srcW = max(1, Int(abs(displayRect.width).rounded()))
                let srcH = max(1, Int(abs(displayRect.height).rounded()))
                let crop = DynamicReframer.cropRect(
                    sourceWidth: srcW,
                    sourceHeight: srcH,
                    targetAspect: targetAspect,
                    focusX: focusX,
                    focusY: focusY
                )
                let pixelRect = CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
                let exported = try await VideoExporter.export(
                    sourceURL: sourceURL,
                    to: outURL,
                    timeline: nil,
                    format: .mp4H264,
                    reframeCrop: pixelRect
                )
                return (crop, exported)
            }
            let entry = try? vault.recordEntry(
                fileName: exported.fileURL.lastPathComponent,
                filePath: exported.fileURL.path,
                mediaType: .video,
                width: exported.width,
                height: exported.height,
                byteCount: Int(min(exported.byteCount, Int64(Int.max))),
                appName: "FerroCapture",
                ocrText: "",
                providerId: .local,
                tags: ["video", "reframe"],
                durationSec: exported.durationSec
            )
            struct ReframeExportDTO: Codable {
                let crop: ReframeCropRect
                let filePath: String
                let byteCount: Int64
                let durationSec: Double
                let width: Int
                let height: Int
                let vaultEntryId: String?
            }
            return CliEnvelope.success(command: cmd, encodable: ReframeExportDTO(
                crop: crop,
                filePath: exported.fileURL.path,
                byteCount: exported.byteCount,
                durationSec: exported.durationSec,
                width: exported.width,
                height: exported.height,
                vaultEntryId: entry?.id
            ))
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "REFRAME_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Verify the input is a readable H.264/HEVC video and the output directory is writable.",
                fixCommand: "ferro-capture video-reframe --help --json"
            ))
        }
    }

    // MARK: - Settings Get / Set (`settings.json` shared with GUI)

    private static let settingKeyAliases: [String: String] = [
        "launch_at_login": "launchAtLogin",
        "keep_in_tray": "keepInTray",
        "show_tray_shortcuts": "showTrayShortcuts",
        "default_image_format": "defaultImageFormat",
        "default_retina_scale": "defaultRetinaScale",
        "include_window_shadow": "includeWindowShadow",
        "include_cursor_in_still_capture": "includeCursorInStillCapture",
        "play_capture_sound": "playCaptureSound",
        "open_in_editor_after_capture": "openInEditorAfterCapture",
        "open_video_in_editor_after_recording": "openVideoInEditorAfterRecording",
        "auto_copy_to_clipboard": "autoCopyToClipboard",
        "auto_copy_video_to_clipboard": "autoCopyVideoToClipboard",
        "show_quick_shelf_after_capture": "showQuickShelfAfterCapture",
        "quick_shelf_auto_dismiss_seconds": "quickShelfAutoDismissSeconds",
        "auto_upload_after_capture": "autoUploadAfterCapture",
        "filename_template": "filenameTemplate",
        "video_codec": "videoCodec",
        "video_fps": "videoFps",
        "separate_audio_tracks": "separateAudioTracks",
        "show_cursor_in_video": "showCursorInVideo",
        "system_audio_on": "systemAudioOn",
        "mic_on": "micOn",
        "replay_seconds": "replaySeconds",
        "countdown_seconds": "countdownSeconds",
        "hide_desktop_icons": "hideDesktopIcons",
        "theme_id": "themeId",
        "default_provider_id": "defaultProviderId",
        "local_vault_path": "localVaultPath",
        "ai_offline_only": "aiOfflineOnly",
        "ai_propose_mode": "aiProposeMode",
        "video_auto_zoom": "videoAutoZoom",
        "video_motion_blur": "videoMotionBlur",
        "video_click_ripples": "videoClickRipples",
        "video_cursor_smoothing": "videoCursorSmoothing",
        "video_webcam_layout": "videoWebcamLayout",
        "video_export_format": "videoExportFormat",
        "video_size_target": "videoSizeTarget",
        "live_privacy_rules": "livePrivacyRules",
    ]

    private func canonicalSettingKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.settingKeyAliases[trimmed.lowercased()] ?? trimmed
    }

    private func clampQuickShelfSeconds(_ raw: Int) -> Int {
        if raw <= 0 { return 0 }
        let positives = QuickShelfPolicy.durationOptions.filter { $0 > 0 }
        if positives.contains(raw) { return raw }
        return positives.min(by: { abs($0 - raw) < abs($1 - raw) }) ?? QuickShelfPolicy.defaultAutoDismissSeconds
    }

    private func handleSettingsGet(cmd: String, args: [String: String], mcp: Bool) -> CliEnvelope {
        var settings = settingsStore.load()
        if mcp { settings.localVaultPath = nil }
        guard let encodedData = try? JSONEncoder().encode(settings),
              let rawJSON = String(data: encodedData, encoding: .utf8) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "SETTINGS_ENCODE_FAILED",
                message: "Could not encode current settings.",
                hint: "Inspect settings.json permissions."
            ))
        }
        guard let rawKey = args["key"], !rawKey.isEmpty else {
            return CliEnvelope(ok: true, command: cmd, dataJSON: rawJSON)
        }
        let key = canonicalSettingKey(rawKey)
        guard let dict = (try? JSONSerialization.jsonObject(with: encodedData)) as? [String: Any],
              dict.keys.contains(key) else {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "UNKNOWN_SETTING_KEY",
                message: "Unknown setting key '\(rawKey)'.",
                hint: "Run `ferro-capture settings-get --json` to list valid setting keys.",
                fixCommand: "ferro-capture settings-get --json"
            ))
        }
        let payload: [String: Any] = ["key": key, "value": dict[key] ?? NSNull()]
        let outData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        return CliEnvelope(ok: true, command: cmd, dataJSON: String(data: outData, encoding: .utf8))
    }

    private func handleSettingsSet(cmd: String, args: [String: String], mcp: Bool) -> CliEnvelope {
        guard let rawKey = args["key"], !rawKey.isEmpty else {
            return missingArg(cmd: cmd, arg: "key")
        }
        guard let rawValue = args["value"] else {
            return missingArg(cmd: cmd, arg: "value")
        }
        let key = canonicalSettingKey(rawKey)
        var settings = settingsStore.load()

        func badValue(_ expected: String) -> CliEnvelope {
            CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "INVALID_SETTING_VALUE",
                message: "Invalid value '\(rawValue)' for setting '\(key)'. Expected \(expected).",
                hint: "Inspect valid keys and current types via `ferro-capture settings-get --json`.",
                fixCommand: "ferro-capture settings-get --json"
            ))
        }

        switch key {
        case "launchAtLogin", "hideDesktopIcons":
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "SETTING_BELONGS_TO_MACOS",
                message: "macOS keeps the setting '\(key)'. A command cannot change it.",
                hint: "Change it in the FerroCapture app.",
                fixCommand: "ferro-capture settings-get --json"
            ))
        case "keepInTray":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.keepInTray = v
        case "showTrayShortcuts":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.showTrayShortcuts = v
        case "defaultImageFormat":
            settings.defaultImageFormat = rawValue
        case "defaultRetinaScale":
            settings.defaultRetinaScale = rawValue
        case "includeWindowShadow":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.includeWindowShadow = v
        case "includeCursorInStillCapture":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.includeCursorInStillCapture = v
        case "playCaptureSound":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.playCaptureSound = v
        case "openInEditorAfterCapture":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.openInEditorAfterCapture = v
        case "openVideoInEditorAfterRecording":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.openVideoInEditorAfterRecording = v
        case "autoCopyToClipboard":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.autoCopyToClipboard = v
        case "autoCopyVideoToClipboard":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.autoCopyVideoToClipboard = v
        case "showQuickShelfAfterCapture":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.showQuickShelfAfterCapture = v
        case "quickShelfAutoDismissSeconds":
            guard let v = Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return badValue("integer (\(QuickShelfPolicy.durationOptions))")
            }
            settings.quickShelfAutoDismissSeconds = clampQuickShelfSeconds(v)
        case "autoUploadAfterCapture":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.autoUploadAfterCapture = v
        case "filenameTemplate":
            guard !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return badValue("non-empty template string")
            }
            settings.filenameTemplate = rawValue
        case "videoCodec":
            settings.videoCodec = rawValue
        case "videoFps":
            settings.videoFps = rawValue
        case "separateAudioTracks":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.separateAudioTracks = v
        case "showCursorInVideo":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.showCursorInVideo = v
        case "systemAudioOn":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.systemAudioOn = v
        case "micOn":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.micOn = v
        case "replaySeconds":
            guard let v = Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)), v > 0 else {
                return badValue("positive integer")
            }
            settings.replaySeconds = v
        case "countdownSeconds":
            guard let v = Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)), v >= 0 else {
                return badValue("non-negative integer")
            }
            settings.countdownSeconds = v
        case "themeId":
            settings.themeId = rawValue
        case "defaultProviderId":
            settings.defaultProviderId = rawValue
        case "localVaultPath":
            guard !mcp else {
                return .failure(command: cmd, error: CliErrorDetail(code: "VAULT_REVIEW_REQUIRED",
                    message: "Choose the Vault folder in the app.", hint: "Open Storage Providers in Settings."))
            }
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.localVaultPath = trimmed.isEmpty ? nil : trimmed
        case "aiOfflineOnly":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.aiOfflineOnly = v
        case "aiProposeMode":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.aiProposeMode = v
        case "videoAutoZoom":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.videoAutoZoom = v
        case "videoMotionBlur":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.videoMotionBlur = v
        case "videoClickRipples":
            guard let v = BooleanArgument.parse(rawValue) else { return badValue("boolean") }
            settings.videoClickRipples = v
        case "videoCursorSmoothing":
            guard let v = Double(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)), v >= 0, v <= 1 else {
                return badValue("number between 0.0 and 1.0")
            }
            settings.videoCursorSmoothing = v
        case "videoWebcamLayout":
            settings.videoWebcamLayout = rawValue
        case "videoExportFormat":
            settings.videoExportFormat = rawValue
        case "videoSizeTarget":
            settings.videoSizeTarget = rawValue
        case "livePrivacyRules":
            guard let data = rawValue.data(using: .utf8),
                  let rules = try? JSONDecoder().decode([LivePrivacyRule].self, from: data) else {
                return badValue("JSON array of LivePrivacyRule objects")
            }
            settings.livePrivacyRules = rules
        default:
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "UNKNOWN_SETTING_KEY",
                message: "Unknown setting key '\(rawKey)'.",
                hint: "Run `ferro-capture settings-get --json` to list valid setting keys.",
                fixCommand: "ferro-capture settings-get --json"
            ))
        }

        do {
            try settingsStore.save(settings)
            if mcp { settings.localVaultPath = nil }
            return CliEnvelope.success(command: cmd, encodable: settings)
        } catch {
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "SETTINGS_WRITE_FAILED",
                message: safeMessage(error.localizedDescription),
                hint: "Check write permissions for \(settingsStore.fileURL.path)."
            ))
        }
    }

    // MARK: - Hotkey Persistence (`hotkeys.json` shared with GUI)

    private func refreshHotkeys() -> HotkeyRegistry {
        lock.withLock {
            let loaded = Self.loadHotkeys(from: hotkeysURL)
            hotkeys = loaded
            return loaded
        }
    }

    private static func loadHotkeys(from url: URL) -> HotkeyRegistry {
        var registry = HotkeyRegistry(preset: .ferro)
        guard let data = try? Data(contentsOf: url),
              let profile = try? JSONDecoder().decode(PersistedHotkeyProfile.self, from: data) else {
            return registry
        }
        registry.restore(from: profile)
        return registry
    }

    private static func saveHotkeys(_ registry: HotkeyRegistry, to url: URL) {
        let profile = PersistedHotkeyProfile(preset: registry.preset, bindings: registry.bindings)
        guard let data = try? JSONEncoder().encode(profile) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Fast Helpers

    private static func fileByteCount(at url: URL) -> Int {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        return (attrs[.size] as? NSNumber)?.intValue ?? 0
    }

    private static func parseRegionRect(_ raw: String) throws -> CGRect {
        let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, parts[2] > 0, parts[3] > 0 else {
            throw NSError(
                domain: "FerroCaptureCli.Args",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Expected '--region x,y,w,h' with positive width and height."]
            )
        }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    private static func detectProvider(from stepLower: String) -> StorageProviderId {
        if stepLower.contains("google drive") || stepLower.contains("gdrive") { return .googleDrive }
        if stepLower.contains("google photos") { return .googlePhotos }
        if stepLower.contains("onedrive") { return .oneDrive }
        if stepLower.contains("dropbox") { return .dropbox }
        if stepLower.contains("box") { return .box }
        if stepLower.contains("icloud") { return .icloud }
        if stepLower.contains("nextcloud") || stepLower.contains("webdav") { return .nextcloud }
        if stepLower.contains("s3") || stepLower.contains("r2") || stepLower.contains("minio") { return .s3 }
        return .local
    }

    private func safeMessage(_ message: String) -> String {
        PiiScanner.scan(text: message).redactedText
    }

    private func missingArg(cmd: String, arg: String) -> CliEnvelope {
        CliEnvelope.failure(command: cmd, error: CliErrorDetail(
            code: "MISSING_ARGUMENT",
            message: "Missing required argument '--\(arg)'.",
            hint: "Inspect the exact schema for '\(cmd)'.",
            fixCommand: "ferro-capture \(cmd) --help --json"
        ))
    }
}
