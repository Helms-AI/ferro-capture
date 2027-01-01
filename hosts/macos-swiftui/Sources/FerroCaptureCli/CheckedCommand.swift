import FerroCaptureKit
import Foundation

/// One typed command, already checked by the shared front end (`cli/command_line.ferro`).
///
/// The platform still checks policy itself. Anything it cannot read exactly is refused.
enum CheckedCommand {
    struct Outcome: Equatable {
        let reply: String
        let exitCode: Int32
    }

    private struct Plan: Decodable {
        let reply: String?
        let exitCode: Int32?
        let stateDirectory: String?
        let refusedCommand: String?
        let refusedTarget: String?
        let command: String?
        let arguments: [String: String]?
        let allowUpload: Bool?
        let allowAv: Bool?
        let redactPii: Bool?

        enum CodingKeys: String, CodingKey {
            case reply, command, arguments
            case exitCode = "exit_code"
            case stateDirectory = "state_dir"
            case refusedCommand = "refused_command"
            case refusedTarget = "refused_target"
            case allowUpload = "allow_upload"
            case allowAv = "allow_av"
            case redactPii = "redact_pii"
        }

        func makeDispatcher() throws -> CommandDispatcher {
            let named = stateDirectory ?? ""
            let directory = named.isEmpty ? StorageProviderCatalog.defaultStateDirectory() : URL(fileURLWithPath: named, isDirectory: true)
            let policy = McpPolicyGuard.resolveProcessPolicy(
                stateDirectory: directory,
                allowUploadFlag: allowUpload ?? false,
                allowAvFlag: allowAv ?? false,
                noAutoRedactPiiFlag: redactPii == false
            )
            return try CommandDispatcher(vaultRoot: directory, policy: policy)
        }
    }

    static func run(_ input: Data) -> Outcome {
        guard let plan = try? JSONDecoder().decode(Plan.self, from: input) else { return unreadable }
        do {
            if let reply = plan.reply, let exitCode = plan.exitCode {
                if let refused = plan.refusedCommand {
                    try plan.makeDispatcher().auditRefusal(command: refused, target: plan.refusedTarget ?? "", harness: "CLI")
                }
                return Outcome(reply: reply, exitCode: exitCode)
            }
            guard let command = plan.command, let arguments = plan.arguments else { return unreadable }
            // Root help describes what this platform can do, so the platform answers it.
            if command == "help" { return Outcome(reply: AiNativeHelp.rootHelpJSON(), exitCode: 0) }
            let envelope = try plan.makeDispatcher().dispatch(command: command, args: arguments, harness: "CLI")
            return Outcome(reply: envelope.toJSONString(), exitCode: envelope.ok ? 0 : 1)
        } catch {
            return failure(code: "INIT_FAILED", message: error.localizedDescription, hint: "Check that the capture folder is writable.")
        }
    }

    private static let unreadable = failure(
        code: "INVALID_CHECKED_COMMAND",
        message: "The checked command could not be read.",
        hint: "Run `ferro-capture`, not its internal programs."
    )

    private static func failure(code: String, message: String, hint: String) -> Outcome {
        let detail = CliErrorDetail(code: code, message: message, hint: hint)
        return Outcome(reply: CliEnvelope.failure(command: "run-checked", error: detail).toJSONString(), exitCode: 1)
    }
}
