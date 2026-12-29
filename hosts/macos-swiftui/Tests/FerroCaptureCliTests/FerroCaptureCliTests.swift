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
        let commands = try XCTUnwrap(root["commands"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(commands.count, 20)
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "capture_region" })
        XCTAssertTrue(commands.contains { ($0["mcp_tool"] as? String) == "storage_upload" })

        let workflows = try XCTUnwrap(root["workflows"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(workflows.count, 3)

        let llms = AiNativeHelp.llmsCheatSheet()
        XCTAssertLessThan(llms.utf8.count, 2500)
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

        let avResp = dispatcher.dispatch(command: "record-start", args: ["mic": "true"])
        XCTAssertFalse(avResp.ok)
        XCTAssertEqual(avResp.error?.code, "POLICY_AV_DISABLED")

        let piiResp = dispatcher.dispatch(command: "redact-scan-pii", args: ["text": "key=sk-live-abcdef1234567890"])
        XCTAssertTrue(piiResp.ok)
        let encoded = piiResp.toJSONString()
        XCTAssertTrue(encoded.contains("REDACTED"))
    }

    func testMcpJsonRpcInitializeListAndCall() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-mcp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dispatcher = try CommandDispatcher(vaultRoot: tmpDir, policy: McpPolicyConfig())
        let server = McpServer(dispatcher: dispatcher)

        let initOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        XCTAssertTrue(initOut.contains("ferro-capture"))

        let listOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        XCTAssertTrue(listOut.contains("capture_region"))
        XCTAssertTrue(listOut.contains("storage_list_providers"))

        let callOut = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"storage_list_providers","arguments":{}}}"#))
        XCTAssertTrue(callOut.contains("google-photos"))
        XCTAssertTrue(callOut.contains("onedrive"))
    }
}
