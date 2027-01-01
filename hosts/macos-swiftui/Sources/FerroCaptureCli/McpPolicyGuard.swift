import Darwin
import FerroCaptureKit
import Foundation
import os

// MARK: - Actionable JSON Envelope (AI-Native Error & Result Contract)

public struct CliErrorDetail: Codable, Sendable, Equatable {
    public let code: String
    public let message: String
    public let hint: String
    public let fixCommand: String?
    public let docsCommand: String

    enum CodingKeys: String, CodingKey {
        case code, message, hint
        case fixCommand = "fix_command"
        case docsCommand = "docs_command"
    }

    public init(
        code: String,
        message: String,
        hint: String,
        fixCommand: String? = nil,
        docsCommand: String = "ferro-capture help --llms"
    ) {
        self.code = code
        self.message = message
        self.hint = hint
        self.fixCommand = fixCommand
        self.docsCommand = docsCommand
    }
}

public struct CliEnvelope: Sendable {
    public let ok: Bool
    public let schemaVersion: Int
    public let command: String
    public let dataJSON: String?
    public let error: CliErrorDetail?

    public init(ok: Bool, command: String, dataJSON: String? = nil, error: CliErrorDetail? = nil) {
        self.ok = ok
        self.schemaVersion = 1
        self.command = command
        self.dataJSON = dataJSON
        self.error = error
    }

    public static func success(command: String, encodable: some Encodable) -> CliEnvelope {
        let raw = (try? JSONEncoder().encode(encodable)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return CliEnvelope(ok: true, command: command, dataJSON: raw, error: nil)
    }

    public static func failure(command: String, error: CliErrorDetail) -> CliEnvelope {
        CliEnvelope(ok: false, command: command, dataJSON: nil, error: error)
    }

    public func toJSONString() -> String {
        if ok {
            let body = dataJSON ?? "null"
            return #"{"ok":true,"schema_version":1,"command":"\#(jsonEsc(command))","data":\#(body)}"#
        }
        let err = error ?? CliErrorDetail(code: "UNKNOWN", message: "Unknown error", hint: "Run help --json.")
        let errData = (try? JSONEncoder().encode(err)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return #"{"ok":false,"schema_version":1,"command":"\#(jsonEsc(command))","error":\#(errData)}"#
    }

    private func jsonEsc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\\": out.append("\\\\")
            case "\"": out.append("\\\"")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default:
                if scalar.value < 0x20 {
                    out.append(String(format: "\\u%04x", scalar.value))
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }
}

// MARK: - Boolean Arguments

/// The only parser for boolean CLI/MCP arguments. The policy guard and the command handlers
/// must share it: a spelling that only a handler accepts would bypass the policy.
enum BooleanArgument {
    /// Returns `nil` when the value is not a recognized boolean.
    static func parse(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default: return nil
        }
    }
}

// MARK: - Process-Level Policy Guard + Low-Overhead Append-Only JSONL Audit Log

private struct PersistedMcpPolicy: Decodable {
    let autoRedactPii: Bool?
    let pulseTrayOnActivity: Bool?
    let allowUpload: Bool?
    let allowAv: Bool?
}

public final class McpPolicyGuard: @unchecked Sendable {
    public static let policyFilename = "mcp-policy.json"

    public let policy: McpPolicyConfig
    public let auditURL: URL
    private let lock = OSAllocatedUnfairLock()

    public init(policy: McpPolicyConfig, stateDirectory: URL) {
        self.policy = policy
        self.auditURL = stateDirectory.appendingPathComponent("audit.jsonl")
    }

    public static func policyURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent(policyFilename)
    }

    /// Loads `<stateDir>/mcp-policy.json` fail-closed.
    /// Missing, unreadable, corrupt, or wrong-typed payloads fall back to safe defaults
    /// (`autoRedactPii: true, pulseTrayOnActivity: true, allowUpload: false, allowAv: false`).
    /// Omitted fields in an otherwise valid JSON object default fail-closed.
    public static func loadPolicy(from stateDirectory: URL) -> McpPolicyConfig {
        let defaults = McpPolicyConfig(
            autoRedactPii: true,
            pulseTrayOnActivity: true,
            allowUpload: false,
            allowAv: false
        )
        let url = policyURL(in: stateDirectory)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PersistedMcpPolicy.self, from: data) else {
            return defaults
        }
        return McpPolicyConfig(
            autoRedactPii: decoded.autoRedactPii ?? defaults.autoRedactPii,
            pulseTrayOnActivity: decoded.pulseTrayOnActivity ?? defaults.pulseTrayOnActivity,
            allowUpload: decoded.allowUpload ?? defaults.allowUpload,
            allowAv: decoded.allowAv ?? defaults.allowAv
        )
    }

    /// Resolves the effective process-level policy by loading `<stateDir>/mcp-policy.json`
    /// as the baseline and applying explicit process CLI override flags on top.
    /// Absent flags preserve persisted policy values.
    public static func resolveProcessPolicy(
        stateDirectory: URL,
        allowUploadFlag: Bool = false,
        allowAvFlag: Bool = false,
        noAutoRedactPiiFlag: Bool = false
    ) -> McpPolicyConfig {
        var policy = loadPolicy(from: stateDirectory)
        if allowUploadFlag {
            policy.allowUpload = true
        }
        if allowAvFlag {
            policy.allowAv = true
        }
        if noAutoRedactPiiFlag {
            policy.autoRedactPii = false
        }
        return policy
    }

    public func check(command: String, args: [String: String]) -> CliErrorDetail? {
        if (command == "storage-upload" || command == "storage-retry-dlq") && !policy.allowUpload {
            return CliErrorDetail(
                code: "POLICY_UPLOAD_DISABLED",
                message: "Cloud uploads are disabled for CLI/MCP by host policy.",
                hint: "Enable 'Allow MCP cloud uploads' in Settings -> Advanced & CLI/MCP, or pass --allow-upload for interactive CLI runs.",
                fixCommand: "ferro-capture storage-upload --help --json"
            )
        }
        let wantsAv = command == "record-start" && (Self.isTruthy(args["mic"]) || Self.isTruthy(args["camera"]) || Self.isTruthy(args["webcam"]))
        if wantsAv && !policy.allowAv {
            return CliErrorDetail(
                code: "POLICY_AV_DISABLED",
                message: "Microphone and camera capture are disabled for CLI/MCP by host policy.",
                hint: "Enable 'Allow MCP mic & camera' in Settings -> Advanced & CLI/MCP, or pass --allow-av for interactive CLI runs.",
                fixCommand: "ferro-capture record-start --help --json"
            )
        }
        return nil
    }

    private static func isTruthy(_ value: String?) -> Bool {
        value.flatMap(BooleanArgument.parse) ?? false
    }

    public func appendAudit(harness: String, tool: String, target: String, status: String, isWarning: Bool) {
        let safeTarget = PiiScanner.scan(text: target).redactedText
        let entry = AuditLogEntry(
            timeLabel: FastTimestamp.clockTimeLocal(),
            harness: harness,
            tool: tool,
            target: safeTarget,
            status: status,
            isWarning: isWarning
        )
        guard var mutableData = try? JSONEncoder().encode(entry) else { return }
        mutableData.append(0x0A) // '\n'
        let lineData = mutableData
        lock.withLock {
            let path = auditURL.path
            let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            lineData.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = write(fd, base.advanced(by: written), raw.count - written)
                    if n <= 0 { break }
                    written += n
                }
            }
        }
    }

    /// Reads the most recent persisted JSONL audit log entries (newest first).
    public func readRecentAuditEntries(limit: Int = 50) -> [AuditLogEntry] {
        Self.readAuditLog(from: auditURL, limit: limit)
    }

    public static func readAuditLog(inDirectory stateDirectory: URL, limit: Int = 50) -> [AuditLogEntry] {
        readAuditLog(from: stateDirectory.appendingPathComponent("audit.jsonl"), limit: limit)
    }

    public static func readAuditLog(from url: URL, limit: Int = 50) -> [AuditLogEntry] {
        guard limit > 0,
              let data = try? Data(contentsOf: url),
              !data.isEmpty else {
            return []
        }
        let decoder = JSONDecoder()
        let lines = data.split(separator: 0x0A)
        var out: [AuditLogEntry] = []
        out.reserveCapacity(min(limit, lines.count))
        for rawLine in lines.reversed() {
            if out.count >= limit { break }
            if let entry = try? decoder.decode(AuditLogEntry.self, from: Data(rawLine)) {
                out.append(entry)
            }
        }
        return out
    }
}
