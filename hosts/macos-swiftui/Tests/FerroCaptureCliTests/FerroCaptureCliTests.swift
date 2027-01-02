import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import FerroCaptureCli
@testable import FerroCaptureKit

final class FerroCaptureCliTests: XCTestCase {

    func testAiNativeHelpJsonAndLlmsCheatSheet() throws {
        let jsonStr = AiNativeHelp.rootHelpJSON()
        let data = try XCTUnwrap(jsonStr.data(using: .utf8))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["schema_version"] as? Int, 1)
        XCTAssertEqual(root["version"] as? String, BuildIdentity.version)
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
        XCTAssertTrue(llms.contains("v\(BuildIdentity.version)"))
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

    /// Checks the guard directly (never `dispatch`) so a regression cannot start a real recording.
    func testAvPolicyBlocksEveryTruthySpellingTheRecorderAccepts() {
        let stateDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-av-policy-\(UUID().uuidString)")
        func makeGuard(allowAv: Bool) -> McpPolicyGuard {
            McpPolicyGuard(
                policy: McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: false, allowAv: allowAv),
                stateDirectory: stateDir
            )
        }
        let denying = makeGuard(allowAv: false)
        let allowing = makeGuard(allowAv: true)

        for key in ["mic", "camera", "webcam"] {
            for value in ["true", "1", "yes", "on", "ON", " on "] {
                XCTAssertEqual(
                    denying.check(command: "record-start", args: [key: value])?.code,
                    "POLICY_AV_DISABLED",
                    "\(key)=\(value) must be blocked"
                )
                XCTAssertNil(allowing.check(command: "record-start", args: [key: value]))
            }
            for value in ["false", "0", "no", "off", ""] {
                XCTAssertNil(denying.check(command: "record-start", args: [key: value]), "\(key)=\(value) must stay allowed")
            }
        }
        XCTAssertNil(denying.check(command: "record-start", args: [:]))
    }

    /// Builds and parses the worker command line only; no worker process is launched.
    func testRecordWorkerArgumentsCannotSmuggleFlagsPastAvPolicy() {
        let policy = McpPolicyConfig(autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: false, allowAv: false)
        let root = URL(fileURLWithPath: "/tmp/ferro-capture-worker-args")
        func workerView(of args: [String: String]) -> FerroCaptureCliArgs {
            FerroCaptureCliArgs.parse(CommandDispatcher.recordWorkerArguments(
                args: args, policy: policy, vaultRoot: root, outputURL: root.appendingPathComponent("clip.mp4")
            ))
        }

        for args in [["cursor": "--mic"], ["zzz": "--mic"], ["allow-av": "true", "cursor": "--mic"], ["no-auto-redact-pii": "true"]] {
            let parsed = workerView(of: args)
            XCTAssertNil(parsed.flags["mic"], "\(args) must not enable the microphone")
            XCTAssertFalse(parsed.allowAvFlag, "\(args) must not grant mic/camera access")
            XCTAssertFalse(parsed.noAutoRedactPiiFlag, "\(args) must not disable redaction")
        }

        let recorderArgs = [
            "display": "1", "window-id": "7", "window_id": "7", "fps": "30", "codec": "hevc", "cursor": "false",
            "system-audio": "true", "system_audio": "true", "mic": "off", "replay-window": "30", "replay_window": "30",
            "region": "-10,0,640,480", "width": "640", "height": "480",
        ]
        let parsed = workerView(of: recorderArgs)
        for (key, value) in recorderArgs {
            XCTAssertEqual(parsed.flags[key], value, "\(key) must still reach the worker")
        }
        XCTAssertEqual(parsed.positional, ["__record-worker"])
    }

    func testMcpJsonRpcInitializeListCallPolicyAndAuditPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-mcp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let server = McpServer(dispatcher: dispatcher)

        let initOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        XCTAssertTrue(initOut.contains("ferro-capture"))
        XCTAssertTrue(initOut.contains(BuildIdentity.version))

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

    func testAiNativeHelpIncludes45VerbsAndMcpParityWithLlmsUnder2KB() throws {
        let jsonStr = AiNativeHelp.rootHelpJSON()
        let data = try XCTUnwrap(jsonStr.data(using: .utf8))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let commands = try XCTUnwrap(root["commands"] as? [[String: Any]])
        XCTAssertEqual(commands.count, 45, "Expected 45 1:1 CLI/MCP verbs")

        let expectedPairs: [(String, String)] = [
            ("capture-wait-for-change", "capture_wait_for_change"),
            ("capture-assert-visual", "capture_assert_visual"),
            ("capture-annotate", "capture_annotate"),
            ("vault-semantic-search", "vault_semantic_search"),
            ("vault-dedupe", "vault_dedupe"),
            ("vault-retention", "vault_retention"),
            ("replay-ask-ai", "replay_ask_ai"),
            ("sop-generate", "sop_generate"),
            ("settings-get", "settings_get"),
            ("settings-set", "settings_set"),
        ]
        for (cli, mcp) in expectedPairs {
            XCTAssertTrue(
                commands.contains { ($0["command"] as? String) == cli && ($0["mcp_tool"] as? String) == mcp },
                "Missing 1:1 verb \(cli) / \(mcp)"
            )
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-mcp45-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let server = McpServer(dispatcher: try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig()))
        let listLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        let listObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(listLine.utf8)) as? [String: Any])
        let listResult = try XCTUnwrap(listObj["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 45, "MCP tools/list must expose all 45 verbs")

        let llms = AiNativeHelp.llmsCheatSheet()
        XCTAssertLessThan(llms.utf8.count, 2048, "help --llms must stay strictly under 2 KB (got \(llms.utf8.count) bytes)")
        XCTAssertTrue(llms.contains("settings-get"))
        XCTAssertTrue(llms.contains("capture-annotate"))
        XCTAssertTrue(llms.contains("sop-generate"))
        XCTAssertTrue(llms.contains("replay-ask-ai"))
    }

    func testCliSettingsGetAndSetRoundTripAndValidation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        // Full settings-get
        let allResp = dispatcher.dispatch(command: "settings-get", args: [:])
        XCTAssertTrue(allResp.ok, allResp.toJSONString())
        let allObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(allResp.toJSONString().utf8)) as? [String: Any])
        let allData = try XCTUnwrap(allObj["data"] as? [String: Any])
        XCTAssertEqual(allData["quickShelfAutoDismissSeconds"] as? Int, QuickShelfPolicy.defaultAutoDismissSeconds)

        // Single-key settings-get
        let oneResp = dispatcher.dispatch(command: "settings-get", args: ["key": "defaultImageFormat"])
        XCTAssertTrue(oneResp.ok, oneResp.toJSONString())
        let oneObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(oneResp.toJSONString().utf8)) as? [String: Any])
        let oneData = try XCTUnwrap(oneObj["data"] as? [String: Any])
        XCTAssertEqual(oneData["key"] as? String, "defaultImageFormat")
        XCTAssertEqual(oneData["value"] as? String, "PNG")

        // settings-set persists atomically and clamps quickShelfAutoDismissSeconds to allowed options
        let setFmt = dispatcher.dispatch(command: "settings-set", args: ["key": "defaultImageFormat", "value": "JPEG"])
        XCTAssertTrue(setFmt.ok, setFmt.toJSONString())

        let setBool = dispatcher.dispatch(command: "settings-set", args: ["key": "openVideoInEditorAfterRecording", "value": "false"])
        XCTAssertTrue(setBool.ok, setBool.toJSONString())

        let setShelf = dispatcher.dispatch(command: "settings-set", args: ["key": "quickShelfAutoDismissSeconds", "value": "999"])
        XCTAssertTrue(setShelf.ok, setShelf.toJSONString())
        let shelfObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(setShelf.toJSONString().utf8)) as? [String: Any])
        let shelfData = try XCTUnwrap(shelfObj["data"] as? [String: Any])
        XCTAssertEqual(shelfData["quickShelfAutoDismissSeconds"] as? Int, 30)

        let setShelfNeg = dispatcher.dispatch(command: "settings-set", args: ["key": "quickShelfAutoDismissSeconds", "value": "-5"])
        XCTAssertTrue(setShelfNeg.ok, setShelfNeg.toJSONString())
        let shelfNegObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(setShelfNeg.toJSONString().utf8)) as? [String: Any])
        let shelfNegData = try XCTUnwrap(shelfNegObj["data"] as? [String: Any])
        XCTAssertEqual(shelfNegData["quickShelfAutoDismissSeconds"] as? Int, 0)

        // Reload verifies persistence on disk
        let reloaded = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let reloadedFmt = reloaded.dispatch(command: "settings-get", args: ["key": "defaultImageFormat"])
        XCTAssertTrue(reloadedFmt.ok)
        XCTAssertTrue(reloadedFmt.toJSONString().contains("JPEG"))

        // Unknown key fails closed
        // macOS owns these two. Writing them to a file would report success and change nothing.
        for key in ["launchAtLogin", "hide_desktop_icons"] {
            let owned = dispatcher.dispatch(command: "settings-set", args: ["key": key, "value": "true"])
            XCTAssertFalse(owned.ok, key)
            XCTAssertEqual(owned.error?.code, "SETTING_BELONGS_TO_MACOS")
        }

        let badKey = dispatcher.dispatch(command: "settings-set", args: ["key": "doesNotExist", "value": "123"])
        XCTAssertFalse(badKey.ok)
        XCTAssertEqual(badKey.error?.code, "UNKNOWN_SETTING_KEY")

        // Invalid typed value fails closed
        let badBool = dispatcher.dispatch(command: "settings-set", args: ["key": "openInEditorAfterCapture", "value": "maybe"])
        XCTAssertFalse(badBool.ok)
        XCTAssertEqual(badBool.error?.code, "INVALID_SETTING_VALUE")
    }

    func testCliVideoReframeGeometryAndMissingFile() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-reframe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        // Geometry-only mode supports 9:16, 1:1, 4:5, 16:9 and custom focus
        let geom9x16 = dispatcher.dispatch(command: "video-reframe", args: [
            "width": "1920", "height": "1080", "aspect": "9:16", "focus-x": "0.5", "focus-y": "0.5",
        ])
        XCTAssertTrue(geom9x16.ok, geom9x16.toJSONString())
        let gObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(geom9x16.toJSONString().utf8)) as? [String: Any])
        let gData = try XCTUnwrap(gObj["data"] as? [String: Any])
        XCTAssertEqual(gData["height"] as? Int, 1080)
        XCTAssertEqual(gData["width"] as? Int, 608)

        let geom4x5 = dispatcher.dispatch(command: "video-reframe", args: [
            "width": "1920", "height": "1080", "aspect": "4:5",
        ])
        XCTAssertTrue(geom4x5.ok, geom4x5.toJSONString())
        let g45Obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(geom4x5.toJSONString().utf8)) as? [String: Any])
        let g45Data = try XCTUnwrap(g45Obj["data"] as? [String: Any])
        XCTAssertEqual(g45Data["width"] as? Int, 864)

        // Real export mode with missing video returns FILE_MISSING
        let missing = dispatcher.dispatch(command: "video-reframe", args: [
            "path": tmpDir.appendingPathComponent("missing.mp4").path,
            "aspect": "9:16",
        ])
        XCTAssertFalse(missing.ok)
        XCTAssertEqual(missing.error?.code, "FILE_MISSING")
    }

    func testCliVideoReframeExportsRealMP4() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-reframe-mp4-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let srcURL = tmpDir.appendingPathComponent("src.mp4")
        let outURL = tmpDir.appendingPathComponent("reframed.mp4")

        // Generate a tiny real 320x180 H.264 MP4 fixture
        try await Self.writeSolidTestVideo(to: srcURL, width: 320, height: 180, frameCount: 12, fps: 12)

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let resp = dispatcher.dispatch(command: "video-reframe", args: [
            "path": srcURL.path,
            "out": outURL.path,
            "aspect": "9:16",
            "focus-x": "0.5",
            "focus-y": "0.5",
        ])
        XCTAssertTrue(resp.ok, resp.toJSONString())
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(resp.toJSONString().utf8)) as? [String: Any])
        let data = try XCTUnwrap(obj["data"] as? [String: Any])
        XCTAssertEqual(data["filePath"] as? String, outURL.path)
        XCTAssertGreaterThan(data["byteCount"] as? Int ?? 0, 0)
        XCTAssertGreaterThan(data["durationSec"] as? Double ?? 0, 0.2)
        let capture = try XCTUnwrap(dispatcher.vault.allEntries().first)
        XCTAssertEqual(capture.durationSec, data["durationSec"] as? Double)
        XCTAssertTrue(capture.ocrText.isEmpty)
        XCTAssertNotNil(data["crop"] as? [String: Any])
        XCTAssertNotNil(data["vaultEntryId"] as? String)
    }

    func testCliAiAnalyzeDesignXRayOfflineHasNoHardcodedMockDefaults() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-cli-xray-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let resp = dispatcher.dispatch(command: "ai-analyze", args: [
            "mode": "design-xray",
            "text": "Simple layout check",
            "offline": "true",
        ])
        XCTAssertTrue(resp.ok, resp.toJSONString())
        XCTAssertFalse(resp.toJSONString().contains("1280×760"), "Must not fabricate 1280x760 when no image path is provided")
        XCTAssertFalse(resp.toJSONString().contains("#dc2626"), "Must not fabricate #dc2626 when no image path is provided")

        // With real image path, uses real dimensions and sampled dominant hex
        let solid = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 96, height: 64, hex: "#1e40af"))
        let imgURL = tmpDir.appendingPathComponent("blue.png")
        try XCTUnwrap(ImageStudioRenderer.encode(solid, format: .png)).write(to: imgURL)
        let imgResp = dispatcher.dispatch(command: "ai-analyze", args: [
            "mode": "design-xray",
            "text": "Check blue card",
            "path": imgURL.path,
            "offline": "true",
        ])
        XCTAssertTrue(imgResp.ok, imgResp.toJSONString())
        XCTAssertTrue(imgResp.toJSONString().contains("96"), imgResp.toJSONString())
        XCTAssertTrue(imgResp.toJSONString().contains("64"), imgResp.toJSONString())
        XCTAssertTrue(imgResp.toJSONString().lowercased().contains("#1e40af"), imgResp.toJSONString())
        XCTAssertFalse(imgResp.toJSONString().contains("#dc2626"))
    }

    func testReplaySaveIpcContractRoundTrip() throws {
        let center = DistributedNotificationCenter.default()
        let testNotificationName = Notification.Name("ai.helms.ferrocapture.saveReplay.test.\(UUID().uuidString)")
        let queue = OperationQueue()
        let observer = center.addObserver(
            forName: testNotificationName,
            object: nil,
            queue: queue
        ) { notification in
            guard let reqPath = notification.object as? String,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: reqPath)),
                  let req = try? JSONDecoder().decode(ReplaySaveIpcRequest.self, from: data) else {
                return
            }
            let resp = ReplaySaveIpcResponse(
                requestId: req.requestId,
                ok: true,
                filePath: req.outputPath ?? "/tmp/mock-replay.mp4",
                byteCount: 4096,
                durationSec: 5.0,
                width: 1280,
                height: 720
            )
            if let encoded = try? JSONEncoder().encode(resp) {
                try? encoded.write(to: URL(fileURLWithPath: req.responsePath), options: .atomic)
            }
        }
        defer { center.removeObserver(observer) }

        let resp = CommandDispatcher.sendReplaySaveIpc(
            outputPath: "/tmp/test-replay-ipc.mp4",
            lastSeconds: 10.0,
            timeoutSec: 2.0,
            notificationName: testNotificationName
        )
        XCTAssertNotNil(resp)
        XCTAssertEqual(resp?.ok, true)
        XCTAssertEqual(resp?.filePath, "/tmp/test-replay-ipc.mp4")
        XCTAssertEqual(resp?.byteCount, 4096)
        XCTAssertEqual(resp?.durationSec, 5.0)
    }

    private static func writeSolidTestVideo(
        to outputURL: URL,
        width: Int,
        height: Int,
        frameCount: Int,
        fps: Int
    ) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for idx in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &pb)
            guard let pixelBuffer = pb else { continue }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let o = y * bytesPerRow + x * 4
                        ptr[o] = 255
                        ptr[o + 1] = UInt8((idx * 15) % 255)
                        ptr[o + 2] = 100
                        ptr[o + 3] = 180
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(idx), timescale: Int32(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    // MARK: - v0.4.0 Agentic CLI/MCP Verbs (37 -> 45)

    private func writeSolidPNG(to url: URL, width: Int = 64, height: Int = 64, r: UInt8, g: UInt8, b: UInt8, stripeX: Int? = nil) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let o = (y * width + x) * 4
                if let sx = stripeX, x >= sx && x < sx + 16 {
                    bytes[o] = 255
                    bytes[o + 1] = 255
                    bytes[o + 2] = 0
                    bytes[o + 3] = 255
                } else {
                    bytes[o] = r
                    bytes[o + 1] = g
                    bytes[o + 2] = b
                    bytes[o + 3] = 255
                }
            }
        }
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return img
    }

    private func decodeJSONDataField(_ envelope: CliEnvelope) throws -> [String: Any] {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(envelope.toJSONString().utf8)) as? [String: Any])
        return try XCTUnwrap(obj["data"] as? [String: Any])
    }

    func testCaptureWaitForChangeAndAssertVisual() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-v04-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let baseURL = tmpDir.appendingPathComponent("base.png")
        let sameURL = tmpDir.appendingPathComponent("same.png")
        let diffURL = tmpDir.appendingPathComponent("diff.png")
        let heatmapURL = tmpDir.appendingPathComponent("heatmap.png")
        _ = try writeSolidPNG(to: baseURL, r: 20, g: 40, b: 80)
        _ = try writeSolidPNG(to: sameURL, r: 20, g: 40, b: 80)
        _ = try writeSolidPNG(to: diffURL, r: 20, g: 40, b: 80, stripeX: 8)

        let deniedProbe: @Sendable () -> [MacPermissionStatus] = {
            [MacPermissionStatus(kind: .screenRecording, state: .denied)]
        }
        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig(), permissionProbe: deniedProbe)

        // Live wait-for-change fails closed without screen recording permission
        let liveDenied = dispatcher.dispatch(command: "capture-wait-for-change", args: ["timeout-ms": "200"])
        XCTAssertFalse(liveDenied.ok)
        XCTAssertEqual(liveDenied.error?.code, "PERMISSION_SCREEN_RECORDING_REQUIRED")

        // Deterministic left/right comparison: identical -> changed=false
        let waitSame = dispatcher.dispatch(command: "capture-wait-for-change", args: ["left": baseURL.path, "right": sameURL.path, "threshold": "1.0"])
        XCTAssertTrue(waitSame.ok, waitSame.toJSONString())
        let waitSameData = try decodeJSONDataField(waitSame)
        XCTAssertEqual(waitSameData["changed"] as? Bool, false)
        XCTAssertEqual(waitSameData["diffPercent"] as? Double, 0.0)

        // Deterministic left/right comparison: changed -> changed=true
        let waitDiff = dispatcher.dispatch(command: "capture-wait-for-change", args: ["left": baseURL.path, "right": diffURL.path, "threshold": "1.0"])
        XCTAssertTrue(waitDiff.ok, waitDiff.toJSONString())
        let waitDiffData = try decodeJSONDataField(waitDiff)
        XCTAssertEqual(waitDiffData["changed"] as? Bool, true)
        XCTAssertGreaterThan(waitDiffData["diffPercent"] as? Double ?? 0, 10.0)

        // assert-visual identical -> passed=true, diffPercent=0
        let assertSame = dispatcher.dispatch(command: "capture-assert-visual", args: ["baseline": baseURL.path, "path": sameURL.path])
        XCTAssertTrue(assertSame.ok, assertSame.toJSONString())
        let sameData = try decodeJSONDataField(assertSame)
        XCTAssertEqual(sameData["passed"] as? Bool, true)
        XCTAssertEqual(sameData["diffPercent"] as? Double, 0.0)

        // assert-visual changed -> passed=false, writes heatmap
        let assertDiff = dispatcher.dispatch(command: "capture-assert-visual", args: ["baseline": baseURL.path, "path": diffURL.path, "heatmap-out": heatmapURL.path])
        XCTAssertTrue(assertDiff.ok, assertDiff.toJSONString())
        let diffData = try decodeJSONDataField(assertDiff)
        XCTAssertEqual(diffData["passed"] as? Bool, false)
        XCTAssertGreaterThan(diffData["changedPixels"] as? Int ?? 0, 0)
        XCTAssertEqual(diffData["heatmapPath"] as? String, heatmapURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: heatmapURL.path))
    }

    func testCaptureAnnotateExportsDecodableWebPAndPngOptimized() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-v04-annotate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let srcURL = tmpDir.appendingPathComponent("src.png")
        let outWebP = tmpDir.appendingPathComponent("annotated.webp")
        let outOpt = tmpDir.appendingPathComponent("annotated-opt.png")
        _ = try writeSolidPNG(to: srcURL, r: 24, g: 52, b: 96, stripeX: 20)

        let annotationsJSON = #"[{"kind":"magnify_loupe","x":0.25,"y":0.25,"width":0.3,"height":0.3,"magnifyZoom":2.0},{"kind":"blur_redact","x":0.6,"y":0.1,"width":0.2,"height":0.2}]"#
        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        let webpResp = dispatcher.dispatch(command: "capture-annotate", args: [
            "path": srcURL.path,
            "out": outWebP.path,
            "format": "webp",
            "annotations": annotationsJSON,
        ])
        XCTAssertTrue(webpResp.ok, webpResp.toJSONString())
        let webpDataField = try decodeJSONDataField(webpResp)
        XCTAssertEqual(webpDataField["fileExtension"] as? String, "webp")
        XCTAssertEqual(webpDataField["isFallback"] as? Bool, false)
        XCTAssertEqual(webpDataField["annotationCount"] as? Int, 2)

        let webpBytes = try Data(contentsOf: outWebP)
        let imgSrc = try XCTUnwrap(CGImageSourceCreateWithData(webpBytes as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imgSrc, 0, nil))
        XCTAssertGreaterThan(decoded.width, 0)
        XCTAssertGreaterThan(decoded.height, 0)

        let optResp = dispatcher.dispatch(command: "capture-annotate", args: [
            "path": srcURL.path,
            "out": outOpt.path,
            "format": "png-optimized",
            "annotations": annotationsJSON,
        ])
        XCTAssertTrue(optResp.ok, optResp.toJSONString())
        XCTAssertTrue(FileManager.default.fileExists(atPath: outOpt.path))
    }

    func testVaultSemanticSearchDedupeAndRetention() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-v04-vault-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        let imgA = tmpDir.appendingPathComponent("dup-a.png")
        let imgB = tmpDir.appendingPathComponent("dup-b.png")
        let imgC = tmpDir.appendingPathComponent("unique.png")
        let cgA = try writeSolidPNG(to: imgA, r: 30, g: 30, b: 120, stripeX: 4)
        let cgB = try writeSolidPNG(to: imgB, r: 30, g: 30, b: 120, stripeX: 4)
        let cgC = try writeSolidPNG(to: imgC, r: 220, g: 60, b: 30)

        let entryA = try dispatcher.vault.recordEntry(
            fileName: "dup-a.png", filePath: imgA.path, mediaType: .image,
            width: 64, height: 64, byteCount: 1024, appName: "Terminal",
            ocrText: "deploy kubernetes cluster timeout error", providerId: .local,
            imageForHash: cgA
        )
        let entryB = try dispatcher.vault.recordEntry(
            fileName: "dup-b.png", filePath: imgB.path, mediaType: .image,
            width: 64, height: 64, byteCount: 1024, appName: "Terminal",
            ocrText: "duplicate frame", providerId: .local,
            imageForHash: cgB
        )
        let entryC = try dispatcher.vault.recordEntry(
            fileName: "unique.png", filePath: imgC.path, mediaType: .image,
            width: 64, height: 64, byteCount: 2048, appName: "Xcode",
            ocrText: "build succeeded", providerId: .local, tags: ["pinned"],
            imageForHash: cgC
        )

        // Semantic search finds entryA
        let searchResp = dispatcher.dispatch(command: "vault-semantic-search", args: ["query": "kubernetes timeout"])
        XCTAssertTrue(searchResp.ok, searchResp.toJSONString())
        let searchData = try decodeJSONDataField(searchResp)
        XCTAssertGreaterThanOrEqual(searchData["totalHits"] as? Int ?? 0, 1)
        let hits = try XCTUnwrap(searchData["hits"] as? [[String: Any]])
        XCTAssertTrue(hits.contains { (($0["entry"] as? [String: Any])?["id"] as? String) == entryA.id })

        // Dedupe dry-run finds 1 cluster containing A and B without deleting
        let dedupeDry = dispatcher.dispatch(command: "vault-dedupe", args: ["max-distance": "6"])
        XCTAssertTrue(dedupeDry.ok, dedupeDry.toJSONString())
        let dedupeDryData = try decodeJSONDataField(dedupeDry)
        XCTAssertEqual(dedupeDryData["dryRun"] as? Bool, true)
        XCTAssertEqual(dedupeDryData["duplicateCount"] as? Int, 1)
        XCTAssertEqual(dispatcher.vault.allEntries().count, 3)

        // Dedupe apply deletes 1 duplicate leaving 2 entries
        let dedupeApply = dispatcher.dispatch(command: "vault-dedupe", args: ["max-distance": "6", "apply": "true"])
        XCTAssertTrue(dedupeApply.ok, dedupeApply.toJSONString())
        let dedupeApplyData = try decodeJSONDataField(dedupeApply)
        XCTAssertEqual(dedupeApplyData["dryRun"] as? Bool, false)
        XCTAssertEqual((dedupeApplyData["deletedEntryIds"] as? [String])?.count, 1)
        XCTAssertEqual(dispatcher.vault.allEntries().count, 2)
        XCTAssertNotNil(dispatcher.vault.entry(withId: entryC.id))
        _ = entryB

        // Retention dry-run protects tagged/pinned entryC
        let retDry = dispatcher.dispatch(command: "vault-retention", args: [
            "max-age-days": "0",
            "uploaded-only": "false",
            "protect-pinned-and-tagged": "true",
        ])
        XCTAssertTrue(retDry.ok, retDry.toJSONString())
        let retDryData = try decodeJSONDataField(retDry)
        XCTAssertEqual(retDryData["dryRun"] as? Bool, true)
        XCTAssertGreaterThanOrEqual(retDryData["protectedCount"] as? Int ?? 0, 1)
        XCTAssertEqual(dispatcher.vault.allEntries().count, 2)
    }

    func testReplayAskAiAndSopGenerate() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-v04-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())

        // sop-generate writes PII-scrubbed Markdown
        let outMd = tmpDir.appendingPathComponent("sop.md")
        let sopResp = dispatcher.dispatch(command: "sop-generate", args: [
            "format": "sop",
            "app": "FerroCapture",
            "notes": "Open settings and rotate token <your-api-token>",
            "out": outMd.path,
        ])
        XCTAssertTrue(sopResp.ok, sopResp.toJSONString())
        let sopData = try decodeJSONDataField(sopResp)
        XCTAssertEqual(sopData["format"] as? String, "sop_guide")
        XCTAssertEqual(sopData["outputPath"] as? String, outMd.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outMd.path))

        // pr-walkthrough & bug-ticket format aliases
        let prResp = dispatcher.dispatch(command: "sop-generate", args: ["format": "pr"])
        XCTAssertTrue(prResp.ok, prResp.toJSONString())
        XCTAssertEqual((try decodeJSONDataField(prResp))["format"] as? String, "pr_walkthrough")

        let bugResp = dispatcher.dispatch(command: "sop-generate", args: ["format": "bug-ticket"])
        XCTAssertTrue(bugResp.ok, bugResp.toJSONString())
        XCTAssertEqual((try decodeJSONDataField(bugResp))["format"] as? String, "bug_ticket")

        // replay-ask-ai returns structured response on missing clip gracefully
        let missingClip = tmpDir.appendingPathComponent("missing.mp4")
        let replayResp = dispatcher.dispatch(command: "replay-ask-ai", args: [
            "path": missingClip.path,
            "offline": "true",
            "prompt": "Summarize what failed",
        ])
        XCTAssertTrue(replayResp.ok, replayResp.toJSONString())
        let replayData = try decodeJSONDataField(replayResp)
        XCTAssertEqual(replayData["usedOfflineFallback"] as? Bool, true)
        XCTAssertNotNil(replayData["summary"] as? String)
    }

    func testCheckedInputRunsCallsPrintsRepliesAndAuditsRefusals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-checked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let dispatcher = try CommandDispatcher(vaultRoot: dir, policy: McpPolicyConfig())
        let server = McpServer(dispatcher: dispatcher)

        XCTAssertEqual(server.handleCheckedLine(#"={"id":1,"result":{}}"#), #"{"id":1,"result":{}}"#)

        let call = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"hotkeys_list","arguments":{}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleCheckedLine(call)).contains(#""isError":false"#))

        XCTAssertEqual(server.handleCheckedLine("!storage-upload\tbox\t{\"id\":3}"), #"{"id":3}"#)
        let refused = try XCTUnwrap(dispatcher.policyGuard.readRecentAuditEntries(limit: 1).first)
        XCTAssertEqual(refused.tool, "storage-upload")
        XCTAssertEqual(refused.target, "box")
        XCTAssertEqual(refused.harness, "MCP")
        XCTAssertEqual(refused.status, "Blocked (policy)")
        XCTAssertTrue(refused.isWarning)
    }

    /// The platform checks policy again, so a faulty relay cannot turn on the microphone.
    func testCheckedInputStillEnforcesPolicyAndRejectsMalformedLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-checked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = McpServer(dispatcher: try CommandDispatcher(vaultRoot: dir, policy: McpPolicyConfig()))
        let mic = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"record_start","arguments":{"mic":"true"}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleCheckedLine(mic)).contains("POLICY_AV_DISABLED"))
        XCTAssertTrue(try XCTUnwrap(server.handleCheckedLine("!no-fields")).contains("-32603"))
        XCTAssertTrue(try XCTUnwrap(server.handleCheckedLine("garbage")).contains("-32700"))
    }


    func testCheckedCommandRunsPrintsAndAuditsRefusals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-plan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        func run(_ json: String) -> CheckedCommand.Outcome { CheckedCommand.run(Data(json.utf8)) }

        let listed = run(#"{"state_dir":"\#(dir.path)","command":"hotkeys-list","arguments":{}}"#)
        XCTAssertEqual(listed.exitCode, 0)
        XCTAssertTrue(listed.reply.contains(#""command":"hotkeys-list""#))

        XCTAssertEqual(run(#"{"command":"help","arguments":{}}"#).reply, AiNativeHelp.rootHelpJSON())
        XCTAssertEqual(run(#"{"reply":"a\nb","exit_code":0}"#), CheckedCommand.Outcome(reply: "a\nb", exitCode: 0))

        let refused = run(#"{"reply":"no","exit_code":1,"state_dir":"\#(dir.path)","refused_command":"storage-upload","refused_target":"box"}"#)
        XCTAssertEqual(refused, CheckedCommand.Outcome(reply: "no", exitCode: 1))
        let entry = try XCTUnwrap(try CommandDispatcher(vaultRoot: dir, policy: McpPolicyConfig()).policyGuard.readRecentAuditEntries(limit: 1).first)
        XCTAssertEqual([entry.tool, entry.target, entry.harness, entry.status], ["storage-upload", "box", "CLI", "Blocked (policy)"])
    }

    func testCheckedCommandEnforcesPolicyAndFailsClosed() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-plan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let mic = CheckedCommand.run(Data(#"{"state_dir":"\#(dir.path)","command":"record-start","arguments":{"mic":"true"}}"#.utf8))
        XCTAssertEqual(mic.exitCode, 1)
        XCTAssertTrue(mic.reply.contains("POLICY_AV_DISABLED"))
        for broken in ["", "{}", "garbage", #"{"command":"status","arguments":{"a":1}}"#] {
            let outcome = CheckedCommand.run(Data(broken.utf8))
            XCTAssertEqual(outcome.exitCode, 1, broken)
            XCTAssertTrue(outcome.reply.contains("INVALID_CHECKED_COMMAND"), broken)
        }
    }

}
