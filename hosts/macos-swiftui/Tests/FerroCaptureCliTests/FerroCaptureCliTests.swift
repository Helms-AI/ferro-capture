import Foundation
import XCTest
@testable import FerroCaptureCli
@testable import FerroCaptureKit

final class FerroCaptureCliTests: XCTestCase {

    func testAiNativeHelpJsonAndLlmsCheatSheet() throws {
        let jsonStr = AiNativeHelp.rootHelpJSON()
        let data = try XCTUnwrap(jsonStr.data(using: .utf8))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["schema_version"] as? Int, 1)
        XCTAssertEqual(root["version"] as? String, "0.2.1")
        let commands = try XCTUnwrap(root["commands"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(commands.count, 35)
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "capture_region" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "storage_upload" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "record_stop" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "replay_save" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "scroll_stitch" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "studio_export" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "video_silence_trim" })

        let cmdNames = commands.compactMap { $0["command"] as? String }
        let mcpNames = commands.compactMap { $0["mcp_tool"] as? String }
        XCTAssertEqual(cmdNames.count, Set(cmdNames).count, "Duplicate CLI command names")
        XCTAssertEqual(mcpNames.count, Set(mcpNames).count, "Duplicate MCP tool names")
        XCTAssertEqual(cmdNames.count, mcpNames.count, "CLI and MCP commands must stay 1:1")

        let workflows = try XCTUnwrap(root["workflows"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(workflows.count, 3)

        let llms = AiNativeHelp.llmsCheatSheet()
        XCTAssertLessThan(llms.utf8.count, 2048, "help --llms must stay strictly under 2 KB (got \(llms.utf8.count) bytes)")
        XCTAssertTrue(llms.contains("v0.2.1"))
        XCTAssertTrue(llms.contains("ferro-capture help --json"))
    }

    func testProcessPolicyBlocksUploadAndAvByDefaultWithActionableError() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let policy = McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: false, allowAv: false)
        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: policy)

        let uploadResp = dispatcher.dispatch(command: "storage-upload", args: ["provider": "onedrive", "id": "v-1"])
        XCTAssertFalse(uploadResp.ok)
        XCTAssertEqual(uploadResp.error?.code, "POLICY_UPLOAD_DISABLED")
        XCTAssertNotNil(uploadResp.error?.fixCommand)
        XCTAssertEqual(uploadResp.error?.docsCommand, "ferro-capture help --llms")

        let retryResp = dispatcher.dispatch(command: "storage-retry-dlq", args: [:])
        XCTAssertFalse(retryResp.ok)
        XCTAssertEqual(retryResp.error?.code, "POLICY_UPLOAD_DISABLED")

        let avResp = dispatcher.dispatch(command: "record-start", args: ["mic": "true"])
        XCTAssertFalse(avResp.ok)
        XCTAssertEqual(avResp.error?.code, "POLICY_AV_DISABLED")

        let piiResp = dispatcher.dispatch(command: "redact-scan-pii", args: ["text": "key=sk-live-abcdef1234567890"])
        XCTAssertTrue(piiResp.ok)
        let encoded = piiResp.toJSONString()
        XCTAssertTrue(encoded.contains("REDACTED"))
    }

    func testMcpJsonRpcInitializeListCallPolicyAndAuditPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-mcp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let server = McpServer(dispatcher: dispatcher)

        let initOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        XCTAssertTrue(initOut.contains("ferro-capture"))
        XCTAssertTrue(initOut.contains("0.2.1"))

        let listOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        XCTAssertTrue(listOut.contains("capture_region"))
        XCTAssertTrue(listOut.contains("storage_list_providers"))

        let callOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"storage_list_providers","arguments":{}}}"#))
        XCTAssertTrue(callOut.contains("google-photos"))
        XCTAssertTrue(callOut.contains("onedrive"))

        // Fail-closed policy gates via MCP tools/call
        let blockedUpload = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"storage_upload","arguments":{"provider":"onedrive","id":"v-1"}}}"#))
        let blockedUploadJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(blockedUpload.utf8)) as? [String: Any])
        let blockedUploadResult = try XCTUnwrap(blockedUploadJSON["result"] as? [String: Any])
        XCTAssertEqual(blockedUploadResult["isError"] as? Bool, true)
        XCTAssertTrue(blockedUpload.contains("POLICY_UPLOAD_DISABLED"))

        let blockedAv = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"record_start","arguments":{"mic":true}}}"#))
        let blockedAvJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(blockedAv.utf8)) as? [String: Any])
        let blockedAvResult = try XCTUnwrap(blockedAvJSON["result"] as? [String: Any])
        XCTAssertEqual(blockedAvResult["isError"] as? Bool, true)
        XCTAssertTrue(blockedAv.contains("POLICY_AV_DISABLED"))

        // Verify JSONL audit persistence and zero secret leakage
        let fakeSecret = "sk-live-secret9999999999"
        _ = dispatcher.dispatch(command: "redact-scan-pii", args: ["text": "token=\(fakeSecret)"], harness: "CLI")

        let auditEntries = McpPolicyGuard.readAuditLog(inDirectory: tmpDir, limit: 20)
        XCTAssertGreaterThanOrEqual(auditEntries.count, 3)
        XCTAssertEqual(auditEntries.first?.harness, "CLI")
        XCTAssertTrue(auditEntries.contains { $0.tool == "storage-upload" && $0.isWarning })

        let rawAudit = try String(contentsOf: tmpDir.appendingPathComponent("audit.jsonl"), encoding: .utf8)
        XCTAssertFalse(rawAudit.contains(fakeSecret), "audit.jsonl must NEVER persist raw secrets")
    }

    func testCliRecordStatusStopReplayAndPersistedHotkeysPipelines() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-persist-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        let status = dispatcher.dispatch(command: "record-status", args: [:])
        XCTAssertTrue(status.ok)

        let stopIdle = dispatcher.dispatch(command: "record-stop", args: [:])
        XCTAssertFalse(stopIdle.ok)
        XCTAssertEqual(stopIdle.error?.code, "NOT_RECORDING")

        let replayEmpty = dispatcher.dispatch(command: "replay-save", args: [:])
        XCTAssertFalse(replayEmpty.ok)
        XCTAssertEqual(replayEmpty.error?.code, "REPLAY_SAVE_FAILED")

        // Persist hotkeys.json and verify reload in a brand-new CommandDispatcher
        let setHK = dispatcher.dispatch(command: "hotkeys-set", args: ["action": "capture_window", "shortcut": "⌃⌥W"])
        XCTAssertTrue(setHK.ok)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("hotkeys.json").path))

        let reloaded = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let listHK = reloaded.dispatch(command: "hotkeys-list", args: [:])
        XCTAssertTrue(listHK.ok)
        XCTAssertTrue(listHK.toJSONString().contains("⌃⌥W"))

        // Persist custom pipelines.json and verify pipeline-list/run read it without dryRun stub
        let customPipeline = PipelineDefinition(
            id: "qa-custom-pipe",
            name: "QA Custom Pipe",
            enabled: true,
            steps: ["Auto-Redact Secrets"],
            shortcut: "⌃⌥9"
        )
        let pipeData = try JSONEncoder().encode([customPipeline])
        try pipeData.write(to: tmpDir.appendingPathComponent("pipelines.json"))

        let listPipes = reloaded.dispatch(command: "pipeline-list", args: [:])
        XCTAssertTrue(listPipes.ok)
        XCTAssertTrue(listPipes.toJSONString().contains("qa-custom-pipe"))

        let runPipe = reloaded.dispatch(command: "pipeline-run", args: ["id": "qa-custom-pipe"])
        XCTAssertTrue(runPipe.ok)
        XCTAssertFalse(runPipe.toJSONString().contains("\"dryRun\""), "pipeline-run must not return dryRun stub")
    }

    func testCliStudioVerbsScrollStitchStudioExportAndSilenceTrim() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-studio-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Generate two small PNG frames for real scroll-stitch + studio-export
        let frame1 = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 120, height: 80, hex: "#141923"))
        let frame2 = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 120, height: 80, hex: "#dc2626"))
        let f1URL = tmpDir.appendingPathComponent("f1.png")
        let f2URL = tmpDir.appendingPathComponent("f2.png")
        try XCTUnwrap(ImageStudioRenderer.encode(frame1, format: .png)).write(to: f1URL)
        try XCTUnwrap(ImageStudioRenderer.encode(frame2, format: .png)).write(to: f2URL)

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        let stitchedURL = tmpDir.appendingPathComponent("stitched.png")
        let stitchResp = dispatcher.dispatch(
            command: "scroll-stitch",
            args: ["paths": "\(f1URL.path),\(f2URL.path)", "out": stitchedURL.path, "direction": "vertical"]
        )
        XCTAssertTrue(stitchResp.ok, stitchResp.toJSONString())
        XCTAssertTrue(FileManager.default.fileExists(atPath: stitchedURL.path))
        let stitchDims = try XCTUnwrap(CaptureEngine.imageDimensions(at: stitchedURL))
        XCTAssertEqual(stitchDims.width, 120)
        XCTAssertGreaterThan(stitchDims.height, 80)

        let exportURL = tmpDir.appendingPathComponent("exported.png")
        let exportResp = dispatcher.dispatch(
            command: "studio-export",
            args: ["path": f1URL.path, "out": exportURL.path, "format": "png", "scale": "2", "auto-redact": "false"]
        )
        XCTAssertTrue(exportResp.ok, exportResp.toJSONString())
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportURL.path))

        // Missing path returns structured failure for video-silence-trim
        let badTrim = dispatcher.dispatch(command: "video-silence-trim", args: ["path": tmpDir.appendingPathComponent("missing.mp4").path, "out": tmpDir.appendingPathComponent("out.mp4").path])
        XCTAssertFalse(badTrim.ok)
    }

    func testLoadPolicyMissingCorruptAndInvalidTypeDefaultFailClosed() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-policy-missing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let expectedFailClosed = McpPolicyConfig(
            autoRedactPii: true,
            pulseTrayOnActivity: true,
            allowUpload: false,
            allowAv: false
        )

        // Missing file -> fail-closed
        XCTAssertEqual(McpPolicyGuard.loadPolicy(from: tmpDir), expectedFailClosed)

        // Corrupt JSON -> fail-closed
        let policyFile = McpPolicyGuard.policyURL(in: tmpDir)
        try Data("{not valid json".utf8).write(to: policyFile)
        XCTAssertEqual(McpPolicyGuard.loadPolicy(from: tmpDir), expectedFailClosed)

        // Wrong field type -> fail-closed
        try Data(#"{"allowUpload":"true","allowAv":false}"#.utf8).write(to: policyFile)
        XCTAssertEqual(McpPolicyGuard.loadPolicy(from: tmpDir), expectedFailClosed)
    }

    func testLoadPolicyHonorsPersistedValuesAndPartialDefaults() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-policy-persist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let policyFile = McpPolicyGuard.policyURL(in: tmpDir)

        // Full persisted policy
        let persisted = McpPolicyConfig(
            autoRedactPii: false,
            pulseTrayOnActivity: false,
            allowUpload: true,
            allowAv: true
        )
        try JSONEncoder().encode(persisted).write(to: policyFile)
        XCTAssertEqual(McpPolicyGuard.loadPolicy(from: tmpDir), persisted)

        // Partial JSON: omitted fields fall back to fail-closed defaults
        try Data(#"{"allowUpload":true}"#.utf8).write(to: policyFile)
        XCTAssertEqual(
            McpPolicyGuard.loadPolicy(from: tmpDir),
            McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: true, allowAv: false)
        )

        // Partial JSON disabling auto-redact only
        try Data(#"{"autoRedactPii":false}"#.utf8).write(to: policyFile)
        XCTAssertEqual(
            McpPolicyGuard.loadPolicy(from: tmpDir),
            McpPolicyConfig(autoRedactPii: false, pulseTrayOnActivity: true, allowUpload: false, allowAv: false)
        )
    }

    func testResolveProcessPolicyCliFlagOverridePrecedence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-policy-precedence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let policyFile = McpPolicyGuard.policyURL(in: tmpDir)

        // Baseline restrictive policy with pulseTrayOnActivity disabled
        let restrictive = McpPolicyConfig(
            autoRedactPii: true,
            pulseTrayOnActivity: false,
            allowUpload: false,
            allowAv: false
        )
        try JSONEncoder().encode(restrictive).write(to: policyFile)

        // No flags -> exact persisted policy
        XCTAssertEqual(McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir), restrictive)

        // Individual flag overrides leave unrelated fields intact
        XCTAssertEqual(
            McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir, allowUploadFlag: true),
            McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: false, allowUpload: true, allowAv: false)
        )
        XCTAssertEqual(
            McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir, allowAvFlag: true),
            McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: false, allowUpload: false, allowAv: true)
        )
        XCTAssertEqual(
            McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir, noAutoRedactPiiFlag: true),
            McpPolicyConfig(autoRedactPii: false, pulseTrayOnActivity: false, allowUpload: false, allowAv: false)
        )

        // All override flags combined
        XCTAssertEqual(
            McpPolicyGuard.resolveProcessPolicy(
                stateDirectory: tmpDir,
                allowUploadFlag: true,
                allowAvFlag: true,
                noAutoRedactPiiFlag: true
            ),
            McpPolicyConfig(autoRedactPii: false, pulseTrayOnActivity: false, allowUpload: true, allowAv: true)
        )

        // Absent flags do NOT revoke persisted permissive settings
        let permissive = McpPolicyConfig(
            autoRedactPii: false,
            pulseTrayOnActivity: true,
            allowUpload: true,
            allowAv: true
        )
        try JSONEncoder().encode(permissive).write(to: policyFile)
        XCTAssertEqual(McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir), permissive)
    }

    func testCliArgsParsingAndPersistedPolicyResolution() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-args-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let persisted = McpPolicyConfig(
            autoRedactPii: true,
            pulseTrayOnActivity: false,
            allowUpload: false,
            allowAv: true
        )
        try JSONEncoder().encode(persisted).write(to: McpPolicyGuard.policyURL(in: tmpDir))

        let parsed = FerroCaptureCliArgs.parse([
            "mcp",
            "--vault-root", tmpDir.path,
            "--allow-upload",
            "--no-auto-redact-pii",
        ])
        XCTAssertEqual(parsed.positional, ["mcp"])
        XCTAssertEqual(parsed.flags["vault-root"], tmpDir.path)
        XCTAssertTrue(parsed.allowUploadFlag)
        XCTAssertFalse(parsed.allowAvFlag)
        XCTAssertTrue(parsed.noAutoRedactPiiFlag)

        let resolved = McpPolicyGuard.resolveProcessPolicy(
            stateDirectory: parsed.resolvedStateDirectory(),
            allowUploadFlag: parsed.allowUploadFlag,
            allowAvFlag: parsed.allowAvFlag,
            noAutoRedactPiiFlag: parsed.noAutoRedactPiiFlag
        )
        XCTAssertEqual(
            resolved,
            McpPolicyConfig(autoRedactPii: false, pulseTrayOnActivity: false, allowUpload: true, allowAv: true)
        )
    }

    func testMcpToolCallArgumentsCannotOverrideProcessPolicy() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-mcp-injection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let strictPolicy = McpPolicyConfig(
            autoRedactPii: true,
            pulseTrayOnActivity: true,
            allowUpload: false,
            allowAv: false
        )
        try JSONEncoder().encode(strictPolicy).write(to: McpPolicyGuard.policyURL(in: tmpDir))

        let resolved = McpPolicyGuard.resolveProcessPolicy(stateDirectory: tmpDir)
        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: resolved)
        let server = McpServer(dispatcher: dispatcher)

        // Upload arg injection blocked
        let uploadOut = try XCTUnwrap(server.handleLine(
            #"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"storage_upload","arguments":{"provider":"google-drive","id":"v-1","allowUpload":true,"allow_upload":true,"--allow-upload":true,"autoRedactPii":false}}}"#
        ))
        let uploadObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(uploadOut.utf8)) as? [String: Any])
        let uploadResult = try XCTUnwrap(uploadObj["result"] as? [String: Any])
        XCTAssertEqual(uploadResult["isError"] as? Bool, true)
        XCTAssertTrue(uploadOut.contains("POLICY_UPLOAD_DISABLED"))

        // AV arg injection blocked
        let avOut = try XCTUnwrap(server.handleLine(
            #"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"record_start","arguments":{"mic":true,"camera":true,"allowAv":true,"allow_av":true,"--allow-av":true}}}"#
        ))
        let avObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(avOut.utf8)) as? [String: Any])
        let avResult = try XCTUnwrap(avObj["result"] as? [String: Any])
        XCTAssertEqual(avResult["isError"] as? Bool, true)
        XCTAssertTrue(avOut.contains("POLICY_AV_DISABLED"))

        // Status call with injected policy overrides still reports immutable host policy
        let statusOut = try XCTUnwrap(server.handleLine(
            #"{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"capture_status","arguments":{"allowUpload":true,"allowAv":true,"autoRedactPii":false,"no-auto-redact-pii":true,"--no-auto-redact-pii":true}}}"#
        ))
        let statusObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(statusOut.utf8)) as? [String: Any])
        let statusResult = try XCTUnwrap(statusObj["result"] as? [String: Any])
        XCTAssertEqual(statusResult["isError"] as? Bool, false)
        let contentArr = try XCTUnwrap(statusResult["content"] as? [[String: Any]])
        let innerText = try XCTUnwrap(contentArr.first?["text"] as? String)
        let innerObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(innerText.utf8)) as? [String: Any])
        let innerData = try XCTUnwrap(innerObj["data"] as? [String: Any])
        let reportedPolicy = try XCTUnwrap(innerData["policy"] as? [String: Any])
        XCTAssertEqual(reportedPolicy["allowUpload"] as? Bool, false)
        XCTAssertEqual(reportedPolicy["allowAv"] as? Bool, false)
        XCTAssertEqual(reportedPolicy["autoRedactPii"] as? Bool, true)
        XCTAssertEqual(reportedPolicy["pulseTrayOnActivity"] as? Bool, true)

        // Verify persisted audit.jsonl contains valid JSONL with harness == "MCP"
        let rawAudit = try String(contentsOf: tmpDir.appendingPathComponent("audit.jsonl"), encoding: .utf8)
        XCTAssertTrue(rawAudit.contains("\"harness\":\"MCP\""))
    }

    func testCliPreflightBlocksCaptureRecordAndPipelineWithoutPermissions() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-perm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Save a capture pipeline and a non-capture pipeline
        let capturePipe = PipelineDefinition(
            id: "perm-capture-pipe",
            name: "Perm Capture Pipe",
            enabled: true,
            steps: ["Capture Region", "Auto-Redact Secrets"],
            shortcut: "⌃⌥8"
        )
        let textOnlyPipe = PipelineDefinition(
            id: "perm-text-pipe",
            name: "Perm Text Pipe",
            enabled: true,
            steps: ["Auto-Redact Secrets"],
            shortcut: "⌃⌥7"
        )
        try JSONEncoder().encode([capturePipe, textOnlyPipe]).write(to: tmpDir.appendingPathComponent("pipelines.json"))

        // Create a dummy readable PNG for pipeline --path bypass test
        let img = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 40, height: 40, hex: "#141923"))
        let imgURL = tmpDir.appendingPathComponent("existing.png")
        try XCTUnwrap(ImageStudioRenderer.encode(img, format: .png)).write(to: imgURL)

        let deniedScreen: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: .notDetermined)
        }
        let allowAvPolicy = McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: false, allowAv: true)
        let dispatcherDenied = try CommandDispatcher(
            vaultRoot: tmpDir,
            policy: allowAvPolicy,
            permissionProbe: { deniedScreen }
        )

        for cmd in ["capture-region", "capture-window", "capture-display"] {
            let resp = dispatcherDenied.dispatch(command: cmd, args: [:])
            XCTAssertFalse(resp.ok, "\(cmd) must fail closed without Screen Recording")
            XCTAssertEqual(resp.error?.code, "PERMISSION_SCREEN_RECORDING_REQUIRED")
            XCTAssertFalse((resp.error?.hint ?? "").isEmpty)
            XCTAssertTrue(resp.error?.fixCommand?.contains("Privacy_ScreenCapture") == true)
        }

        // Both timed and persistent record-start fail closed
        let timedRecord = dispatcherDenied.dispatch(command: "record-start", args: ["duration": "1"])
        XCTAssertFalse(timedRecord.ok)
        XCTAssertEqual(timedRecord.error?.code, "PERMISSION_SCREEN_RECORDING_REQUIRED")
        XCTAssertTrue(timedRecord.error?.fixCommand?.contains("Privacy_ScreenCapture") == true)

        let sessionRecord = dispatcherDenied.dispatch(command: "record-start", args: [:])
        XCTAssertFalse(sessionRecord.ok)
        XCTAssertEqual(sessionRecord.error?.code, "PERMISSION_SCREEN_RECORDING_REQUIRED")

        // Pipeline with a capture step and no --path fails closed
        let blockedPipe = dispatcherDenied.dispatch(command: "pipeline-run", args: ["id": "perm-capture-pipe"])
        XCTAssertFalse(blockedPipe.ok)
        XCTAssertEqual(blockedPipe.error?.code, "PERMISSION_SCREEN_RECORDING_REQUIRED")

        // Pipeline with existing --path or no capture step still succeeds
        let pipeWithPath = dispatcherDenied.dispatch(command: "pipeline-run", args: ["id": "perm-capture-pipe", "path": imgURL.path])
        XCTAssertTrue(pipeWithPath.ok, pipeWithPath.toJSONString())

        let pipeNoCapture = dispatcherDenied.dispatch(command: "pipeline-run", args: ["id": "perm-text-pipe"])
        XCTAssertTrue(pipeNoCapture.ok, pipeNoCapture.toJSONString())

        // Permissions command reports rich structured payload
        let permsResp = dispatcherDenied.dispatch(command: "permissions", args: [:])
        XCTAssertTrue(permsResp.ok)
        let permsObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(permsResp.toJSONString().utf8)) as? [String: Any])
        let permsData = try XCTUnwrap(permsObj["data"] as? [String: Any])
        XCTAssertEqual(permsData["screenRecording"] as? Bool, false)
        XCTAssertEqual(permsData["allRequiredGranted"] as? Bool, false)
        let permsList = try XCTUnwrap(permsData["permissions"] as? [[String: Any]])
        XCTAssertEqual(permsList.count, 5)
        XCTAssertNotNil(permsData["codeSigning"] as? [String: Any])

        // Screen Recording granted, Microphone denied -> record-start --mic true fails closed with PERMISSION_MICROPHONE_REQUIRED
        let screenOnly: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: $0 == .screenRecording ? .granted : .denied)
        }
        let dispatcherScreenOnly = try CommandDispatcher(
            vaultRoot: tmpDir,
            policy: allowAvPolicy,
            permissionProbe: { screenOnly }
        )
        let blockedMicRecord = dispatcherScreenOnly.dispatch(command: "record-start", args: ["mic": "true"])
        XCTAssertFalse(blockedMicRecord.ok)
        XCTAssertEqual(blockedMicRecord.error?.code, "PERMISSION_MICROPHONE_REQUIRED")
        XCTAssertTrue(blockedMicRecord.error?.fixCommand?.contains("Privacy_Microphone") == true)
    }

    func testCliHotkeysSetClearPersistsEmptyBinding() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-hk-clear-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        let clearFlagResp = dispatcher.dispatch(command: "hotkeys-set", args: ["action": "decode_qr", "clear": "true"])
        XCTAssertTrue(clearFlagResp.ok, clearFlagResp.toJSONString())

        let clearEmptyResp = dispatcher.dispatch(command: "hotkeys-set", args: ["action": "pin_clipboard", "shortcut": ""])
        XCTAssertTrue(clearEmptyResp.ok, clearEmptyResp.toJSONString())

        let reloaded = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let listResp = reloaded.dispatch(command: "hotkeys-list", args: [:])
        XCTAssertTrue(listResp.ok)

        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(listResp.toJSONString().utf8)) as? [String: Any])
        let data = try XCTUnwrap(obj["data"] as? [String: Any])
        let bindings = try XCTUnwrap(data["bindings"] as? [[String: Any]])
        let decodeQr = bindings.first { ($0["action"] as? String) == "decode_qr" }
        let pinClipboard = bindings.first { ($0["action"] as? String) == "pin_clipboard" }
        XCTAssertEqual(decodeQr?["displayString"] as? String, "")
        XCTAssertEqual(pinClipboard?["displayString"] as? String, "")
    }
}
