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
        XCTAssertEqual(root["version"] as? String, "0.2.0")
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
        XCTAssertTrue(llms.contains("v0.2.0"))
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
        XCTAssertTrue(initOut.contains("0.2.0"))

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
}
