import FerroCaptureKit
import Foundation

private struct SourceArraySchema: Encodable {
    struct Field: Encodable {
        let type: String
        let minimum: Int?
    }
    struct Reference: Encodable {
        let type = "object"
        let required = ["id", "revision"]
        let properties = ["id": Field(type: "string", minimum: nil), "revision": Field(type: "integer", minimum: 1)]
        let additionalProperties = false
    }
    let type = "array"
    let minItems = 1
    let maxItems = VaultBrief.maxSources
    let items = Reference()
    let description: String
}

/// Thin stdio JSON-RPC 2.0 MCP server strictly delegating `tools/call` -> `CommandDispatcher`.
public final class McpServer: @unchecked Sendable {
    private let dispatcher: CommandDispatcher

    public init(dispatcher: CommandDispatcher) {
        self.dispatcher = dispatcher
    }

    /// `checkedInput` is true when the shared relay (`cli/mcp.ferro`) stands between the agent and this server.
    public func runLoop(checkedInput: Bool = false) {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let response = checkedInput ? handleCheckedLine(trimmed) : handleLine(trimmed) {
                print(response)
                fflush(stdout)
            }
        }
    }

    /// Handles one line from the relay: `=reply` to print, `!command<TAB>target<TAB>reply` for a policy
    /// refusal to audit and print, or a checked request to run.
    public func handleCheckedLine(_ line: String) -> String? {
        if line.hasPrefix("=") { return String(line.dropFirst()) }
        guard line.hasPrefix("!") else { return handleLine(line, checked: true) }
        let fields = line.dropFirst().split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count == 3 else {
            return makeError(id: NSNull(), code: -32603, message: "Internal error: malformed relay line")
        }
        dispatcher.auditRefusal(command: String(fields[0]), target: String(fields[1]), harness: "MCP")
        return String(fields[2])
    }

    /// `checked` means the shared relay has already checked every type and passes each value as text.
    public func handleLine(_ line: String, checked: Bool = false) -> String? {
        guard let data = line.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = req["method"] as? String else {
            return makeError(id: NSNull(), code: -32700, message: "Parse error")
        }
        let id = req["id"]
        if id == nil {
            // JSON-RPC notification (e.g. notifications/initialized)
            return nil
        }
        let reqId = id!

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "serverInfo": ["name": "ferro-capture", "version": BuildIdentity.version],
                "capabilities": ["tools": [String: Any]()],
            ]
            return makeResult(id: reqId, result: result)

        case "ping":
            return makeResult(id: reqId, result: [String: Any]())

        case "tools/list":
            let tools: [[String: Any]] = AiNativeHelp.commandSpecs.map { spec in
                var props: [String: Any] = [:]
                let preview = ["vault_dedupe", "vault_retention"].contains(spec.mcpTool)
                let required: [String] = switch spec.mcpTool {
                case "vault_tag": ["id", "revision", "propose", "tags"]
                case "vault_delete": ["id", "revision", "propose"]
                case "vault_diff": ["left", "right"]
                case "vault_semantic_search": ["query"]
                default: []
                }
                for (k, v) in spec.argsSchema {
                    if preview && k == "apply" { continue }
                    if k == "sources" {
                        if let data = try? JSONEncoder().encode(SourceArraySchema(description: v)) {
                            props[k] = try? JSONSerialization.jsonObject(with: data)
                        }
                    } else if spec.mcpTool.hasPrefix("vault_") && ["revision", "cursor", "limit", "max_distance", "max_age_days", "max_total_bytes"].contains(k) {
                        props[k] = ["type": "integer", "description": v]
                    } else if spec.mcpTool == "vault_tag" && k == "tags" {
                        props[k] = ["type": "array", "description": v, "minItems": 1, "maxItems": 10,
                                    "items": ["type": "string", "minLength": 1, "maxLength": 40]]
                    } else if ["apply", "uploaded_only", "protect_pinned_and_tagged", "use_trash", "offline", "propose"].contains(k) {
                        props[k] = ["type": "boolean", "description": v]
                    } else if !(spec.mcpTool == "vault_semantic_search" && k == "image") {
                        props[k] = ["type": "string", "description": v]
                    }
                }
                return [
                    "name": spec.mcpTool,
                    "description": "\(spec.summary) [side_effects=\(preview ? "read_only" : spec.sideEffects)]",
                    "inputSchema": [
                        "type": "object",
                        "properties": props,
                        "required": required,
                    ],
                ]
            }
            return makeResult(id: reqId, result: ["tools": tools])

        case "tools/call":
            guard let params = req["params"] as? [String: Any],
                  let toolName = params["name"] as? String else {
                return makeError(id: reqId, code: -32602, message: "Invalid params: missing tool name")
            }
            let rawArgs = (params["arguments"] as? [String: Any]) ?? [:]
            var strArgs: [String: String] = [:]
            for (k, v) in rawArgs {
                if checked {
                    guard let text = v as? String else {
                        return makeError(id: reqId, code: -32602, message: "Unsupported argument type.")
                    }
                    strArgs[k] = text
                } else if k == "sources" {
                    // Check the wire keys here. Codable deliberately ignores unknown keys.
                    guard let rows = v as? [NSDictionary], (1...VaultBrief.maxSources).contains(rows.count),
                          rows.allSatisfy({ $0.count == 2 && $0["id"] != nil && $0["revision"] != nil }),
                          JSONSerialization.isValidJSONObject(v),
                          let data = try? JSONSerialization.data(withJSONObject: v),
                          let refs = try? JSONDecoder().decode([VaultSourceRef].self, from: data),
                          (1...VaultBrief.maxSources).contains(refs.count),
                          refs.allSatisfy({ !$0.id.isEmpty && $0.revision > 0 }) else {
                        return makeError(id: reqId, code: -32602, message: "Expected sources with capture IDs and positive revisions.")
                    }
                    strArgs[k] = String(decoding: data, as: UTF8.self)
                } else if k == "tags", toolName == "vault_tag" {
                    guard let tags = v as? [String], (1...10).contains(tags.count),
                          tags.allSatisfy({ !$0.contains(",") }) else {
                        return makeError(id: reqId, code: -32602, message: "Expected a list of 1–10 tags.")
                    }
                    strArgs[k] = tags.joined(separator: ",")
                } else if k == "propose" {
                    guard let value = v as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else {
                        return makeError(id: reqId, code: -32602, message: "Expected a boolean proposal flag.")
                    }
                    strArgs[k] = value.boolValue ? "true" : "false"
                } else if k == "revision" {
                    guard let value = v as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                          let version = Int(value.stringValue), version > 0 else {
                        return makeError(id: reqId, code: -32602, message: "Expected a positive revision number.")
                    }
                    strArgs[k] = value.stringValue
                } else if let num = v as? NSNumber {
                    strArgs[k] = CFGetTypeID(num) == CFBooleanGetTypeID() ? (num.boolValue ? "true" : "false") : num.stringValue
                } else if let text = v as? String {
                    strArgs[k] = text
                } else {
                    return makeError(id: reqId, code: -32602, message: "Unsupported argument type.")
                }
            }
            let envelope = dispatcher.dispatch(command: toolName, args: strArgs, harness: "MCP")
            let text = envelope.toJSONString()
            var result: [String: Any] = [
                "isError": !envelope.ok,
                "content": [
                    ["type": "text", "text": text],
                ],
            ]
            if toolName.hasPrefix("vault_") || strArgs["scope"] == "vault" || strArgs["sources"] != nil {
                result["structuredContent"] = try? JSONSerialization.jsonObject(with: Data(text.utf8))
            }
            return makeResult(id: reqId, result: result)

        default:
            return makeError(id: reqId, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func makeResult(id: Any, result: [String: Any]) -> String {
        let obj: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func makeError(id: Any, code: Int, message: String) -> String {
        let obj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
