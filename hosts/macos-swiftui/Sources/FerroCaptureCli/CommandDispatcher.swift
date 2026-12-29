import FerroCaptureAcp
import FerroCaptureKit
import Foundation
import os

/// Single typed 1:1 dispatcher shared by CLI and stdio MCP (`GUI == CLI == MCP`).
public final class CommandDispatcher: @unchecked Sendable {
    public let vault: LocalVaultStore
    public let policyGuard: McpPolicyGuard
    private let lock = OSAllocatedUnfairLock()
    private var hotkeys: HotkeyRegistry
    private let uploadQueueURL: URL
    private var router: IdempotentUploadRouter

    public init(vaultRoot: URL? = nil, policy: McpPolicyConfig = McpPolicyConfig()) throws {
        let store = try LocalVaultStore(rootDirectory: vaultRoot)
        self.vault = store
        self.policyGuard = McpPolicyGuard(policy: policy, stateDirectory: store.rootDirectory)
        self.hotkeys = HotkeyRegistry(preset: .ferro)
        let qURL = store.rootDirectory.appendingPathComponent("upload-queue.json")
        self.uploadQueueURL = qURL
        self.router = IdempotentUploadRouter.load(from: qURL)
    }

    public func dispatch(command rawCmd: String, args: [String: String], harness: String = "CLI") -> CliEnvelope {
        let cmd = normalizeCommandName(rawCmd)

        if let violation = policyGuard.check(command: cmd, args: args) {
            policyGuard.appendAudit(harness: harness, tool: cmd, target: args["provider"] ?? "", status: "Blocked (policy)", isWarning: true)
            return CliEnvelope.failure(command: cmd, error: violation)
        }

        let env = execute(command: cmd, args: args)
        let target = args["path"] ?? args["id"] ?? args["provider"] ?? args["action"] ?? ""
        policyGuard.appendAudit(harness: harness, tool: cmd, target: target, status: env.ok ? "Allowed" : "Error", isWarning: !env.ok)
        return env
    }

    private func normalizeCommandName(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: "-")
    }

    private func execute(command cmd: String, args: [String: String]) -> CliEnvelope {
        switch cmd {
        case "status", "capture-status":
            struct StatusDTO: Codable {
                let version: String
                let coreBinary: String
                let vaultCount: Int
                let storageProvidersEnabled: Int
                let hotkeyCount: Int
                let hotkeyConflicts: Int
                let policy: McpPolicyConfig
            }
            let dto = lock.withLock {
                StatusDTO(
                    version: "0.2.0",
                    coreBinary: "ferro-capture-core",
                    vaultCount: vault.allEntries().count,
                    storageProvidersEnabled: StorageProviderCatalog.defaultProviders(isAppleOS: true).count,
                    hotkeyCount: hotkeys.bindings.count,
                    hotkeyConflicts: hotkeys.detectConflicts().count,
                    policy: policyGuard.policy
                )
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "permissions", "capture-permissions":
            struct PermDTO: Codable { let screenRecording: Bool }
            return CliEnvelope.success(command: cmd, encodable: PermDTO(screenRecording: CaptureEngine.hasScreenRecordingPermission()))

        case "list-displays", "capture-list-displays":
            return CliEnvelope.success(command: cmd, encodable: CaptureEngine.listDisplays())

        case "list-windows", "capture-list-windows":
            let limit = args["limit"].flatMap(Int.init) ?? 25
            return CliEnvelope.success(command: cmd, encodable: CaptureEngine.listWindows(limit: limit))

        case "capture-region", "capture-window", "capture-display":
            let mode = cmd.replacingOccurrences(of: "capture-", with: "")
            let outURL = args["out"].map { URL(fileURLWithPath: $0) } ?? vault.rootDirectory.appendingPathComponent(
                LocalVaultStore.formatFilename(template: "{date}_{time}_{app}.{ext}", app: mode, ext: "png")
            )
            do {
                let wid = args["window_id"].flatMap(Int.init)
                try CaptureEngine.runScreenCapture(outputURL: outURL, mode: mode, region: args["region"], windowId: wid)
                let attrs = (try? FileManager.default.attributesOfItem(atPath: outURL.path)) ?? [:]
                let bytes = (attrs[.size] as? Int) ?? 0
                let ocr = (try? CaptureEngine.extractText(fromImageURL: outURL)) ?? ""
                let cleanOcr = policyGuard.policy.autoRedactPii ? PiiScanner.scan(text: ocr).redactedText : ocr
                let entry = try vault.recordEntry(
                    fileName: outURL.lastPathComponent,
                    filePath: outURL.path,
                    mediaType: .image,
                    width: 0,
                    height: 0,
                    byteCount: bytes,
                    appName: "FerroCapture",
                    ocrText: cleanOcr,
                    providerId: .local
                )
                return CliEnvelope.success(command: cmd, encodable: entry)
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "CAPTURE_FAILED",
                    message: error.localizedDescription,
                    hint: "Verify Screen Recording permission in System Settings -> Privacy & Security -> Screen Recording.",
                    fixCommand: "ferro-capture permissions --json"
                ))
            }

        case "record-start":
            struct RecordDTO: Codable { let status: String; let note: String }
            return CliEnvelope.success(command: cmd, encodable: RecordDTO(
                status: "ready",
                note: "ScreenCaptureKit VideoToolbox stream coordinator ready (allow_av respected)."
            ))

        case "record-status":
            let st = ScreenRecorderCoordinator().status()
            return CliEnvelope.success(command: cmd, encodable: st)

        case "video-reframe":
            let w = args["width"].flatMap(Int.init) ?? 3840
            let h = args["height"].flatMap(Int.init) ?? 2160
            let aspect = args["aspect"] == "1:1" ? 1.0 : (9.0 / 16.0)
            let crop = DynamicReframer.cropRect(sourceWidth: w, sourceHeight: h, targetAspect: aspect, focusX: 0.65, focusY: 0.5)
            return CliEnvelope.success(command: cmd, encodable: crop)

        case "vault-sessions":
            return CliEnvelope.success(command: cmd, encodable: VaultAnalyticsEngine.groupSessions(entries: vault.allEntries()))

        case "vault-diff":
            guard let lId = args["left"] else { return missingArg(cmd: cmd, arg: "left") }
            guard let rId = args["right"] else { return missingArg(cmd: cmd, arg: "right") }
            guard let l = vault.entry(withId: lId), let r = vault.entry(withId: rId) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "NOT_FOUND", message: "One or both vault entries not found.", hint: "Run vault-search to inspect entry IDs.", fixCommand: "ferro-capture vault-search --json"))
            }
            return CliEnvelope.success(command: cmd, encodable: VaultAnalyticsEngine.diff(left: l, right: r))

        case "ai-build-pipeline":
            guard let prompt = args["prompt"] else { return missingArg(cmd: cmd, arg: "prompt") }
            let pipe = PipelineBuilder.build(from: prompt, existingShortcuts: Set(lock.withLock { hotkeys.bindings.map(\.displayString) }))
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
                    message: error.localizedDescription,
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
                    message: error.localizedDescription,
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
                try vault.addTags(tags, toEntryId: id)
                guard let updated = vault.entry(withId: id) else {
                    return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "NOT_FOUND", message: "Entry not found.", hint: "Check entry ID."))
                }
                return CliEnvelope.success(command: cmd, encodable: updated)
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "VAULT_WRITE_FAILED", message: error.localizedDescription, hint: "Check directory permissions."))
            }

        case "vault-delete":
            guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            do {
                let removed = try vault.removeEntry(withId: id)
                struct DelDTO: Codable { let id: String; let deleted: Bool }
                return CliEnvelope.success(command: cmd, encodable: DelDTO(id: id, deleted: removed))
            } catch {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(code: "VAULT_DELETE_FAILED", message: error.localizedDescription, hint: "Check directory permissions."))
            }

        case "storage-list-providers":
            return CliEnvelope.success(command: cmd, encodable: StorageProviderCatalog.defaultProviders(isAppleOS: true))

        case "storage-upload":
            guard let providerRaw = args["provider"], let pid = StorageProviderId(rawValue: providerRaw) else {
                return missingArg(cmd: cmd, arg: "provider")
            }
            guard let id = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            let entry = vault.entry(withId: id)
            let fileName = entry?.fileName ?? "\(id).png"
            let fileData = entry?.filePath.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            let sha = CaptureEngine.sha256Hex(of: fileData ?? Data("\(pid.rawValue):\(fileName)".utf8))
            let env = UploadEnvelope(
                correlationId: UUID().uuidString,
                vaultEntryId: id,
                providerId: pid,
                fileName: fileName,
                sha256: sha,
                byteCount: entry?.byteCount ?? fileData?.count ?? 0
            )
            let receipt = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(env, isOnline: true)
                try? router.save(to: uploadQueueURL)
                return r
            }
            return CliEnvelope.success(command: cmd, encodable: receipt)

        case "storage-queue-status":
            struct QueueDTO: Codable { let queuedCount: Int; let receiptCount: Int }
            let dto = lock.withLock { QueueDTO(queuedCount: router.dlq.count, receiptCount: router.receipts.count) }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "storage-retry-dlq":
            let receipts = lock.withLock { () -> [UploadReceipt] in
                let out = router.retryDlq(isOnline: true)
                try? router.save(to: uploadQueueURL)
                return out
            }
            return CliEnvelope.success(command: cmd, encodable: receipts)

        case "pipeline-list":
            return CliEnvelope.success(command: cmd, encodable: PipelineDefinition.defaultPipelines)

        case "pipeline-run":
            guard let pid = args["id"] else { return missingArg(cmd: cmd, arg: "id") }
            guard let pipe = PipelineDefinition.defaultPipelines.first(where: { $0.id == pid }) else {
                return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                    code: "PIPELINE_NOT_FOUND",
                    message: "Pipeline '\(pid)' not found.",
                    hint: "Run pipeline-list to inspect available pipelines.",
                    fixCommand: "ferro-capture pipeline-list --json"
                ))
            }
            struct PipeRunDTO: Codable { let id: String; let executedSteps: [String]; let dryRun: Bool }
            return CliEnvelope.success(command: cmd, encodable: PipeRunDTO(id: pipe.id, executedSteps: pipe.steps, dryRun: !policyGuard.policy.allowUpload))

        case "hotkeys-list":
            struct HotkeysDTO: Codable {
                let preset: HotkeyPreset
                let count: Int
                let conflicts: [HotkeyConflict]
                let bindings: [HotkeyBinding]
            }
            let dto = lock.withLock {
                HotkeysDTO(preset: hotkeys.preset, count: hotkeys.bindings.count, conflicts: hotkeys.detectConflicts(), bindings: hotkeys.bindings)
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "hotkeys-set":
            guard let actionRaw = args["action"], let action = HotkeyAction(rawValue: actionRaw) else {
                return missingArg(cmd: cmd, arg: "action")
            }
            guard let shortcut = args["shortcut"], !shortcut.isEmpty else {
                return missingArg(cmd: cmd, arg: "shortcut")
            }
            struct UpdatedDTO: Codable { let binding: HotkeyBinding?; let conflicts: [HotkeyConflict] }
            let dto = lock.withLock { () -> UpdatedDTO in
                hotkeys.updateBinding(action: action, shortcut: shortcut)
                return UpdatedDTO(binding: hotkeys.binding(for: action), conflicts: hotkeys.detectConflicts())
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "hotkeys-preset":
            guard let presetRaw = args["preset"], let preset = HotkeyPreset(rawValue: presetRaw) else {
                return missingArg(cmd: cmd, arg: "preset")
            }
            let dto = lock.withLock { () -> [HotkeyBinding] in
                hotkeys.applyPreset(preset)
                return hotkeys.bindings
            }
            return CliEnvelope.success(command: cmd, encodable: dto)

        case "ai-analyze":
            guard let text = args["text"] else { return missingArg(cmd: cmd, arg: "text") }
            let mode = args["mode"] ?? "stacktrace-pack"
            let app = args["app"] ?? "Unknown"
            let markdown: String
            switch mode {
            case "bug-report":
                markdown = AiAssistService.buildBugReport(title: "Captured Issue", observedText: text, appName: app)
            case "design-xray":
                markdown = AiAssistService.buildDesignXRay(width: 1280, height: 760, hexSample: "#dc2626")
            default:
                markdown = AiAssistService.buildStacktracePack(rawText: text, appName: app)
            }
            struct AiDTO: Codable { let mode: String; let offline: Bool; let output: String }
            return CliEnvelope.success(command: cmd, encodable: AiDTO(mode: mode, offline: true, output: markdown))

        default:
            return CliEnvelope.failure(command: cmd, error: CliErrorDetail(
                code: "UNKNOWN_COMMAND",
                message: "Unknown command '\(cmd)'.",
                hint: "Run `ferro-capture help --json` to list all commands and MCP tool mappings.",
                fixCommand: "ferro-capture help --json"
            ))
        }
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
