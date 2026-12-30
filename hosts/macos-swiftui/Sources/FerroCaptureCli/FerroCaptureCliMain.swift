import FerroCaptureKit
import Foundation

@main
enum FerroCaptureCliMain {
    static func main() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        var policy = McpPolicyConfig()
        var positional: [String] = []
        var flags: [String: String] = [:]

        var i = 0
        while i < rawArgs.count {
            let arg = rawArgs[i]
            switch arg {
            case "--allow-upload":
                policy.allowUpload = true
                i += 1
            case "--allow-av":
                policy.allowAv = true
                i += 1
            case "--no-auto-redact-pii":
                policy.autoRedactPii = false
                i += 1
            case "--json":
                flags["json"] = "true"
                i += 1
            case "--llms":
                flags["llms"] = "true"
                i += 1
            case "--help", "-h":
                flags["help"] = "true"
                i += 1
            default:
                if arg.hasPrefix("--") {
                    let key = String(arg.dropFirst(2))
                    if i + 1 < rawArgs.count && !rawArgs[i + 1].hasPrefix("--") {
                        flags[key] = rawArgs[i + 1]
                        i += 2
                    } else {
                        flags[key] = "true"
                        i += 1
                    }
                } else {
                    positional.append(arg)
                    i += 1
                }
            }
        }

        // Handle AI-native root help
        if positional.isEmpty || positional[0] == "help" {
            if flags["llms"] == "true" {
                print(AiNativeHelp.llmsCheatSheet())
            } else {
                print(AiNativeHelp.rootHelpJSON())
            }
            return
        }

        let cmd = positional[0]

        // Per-command AI-native help (`ferro-capture <cmd> --help --json`)
        if flags["help"] == "true" {
            print(AiNativeHelp.commandHelpJSON(command: cmd))
            return
        }

        // Built-in skill introspection
        if cmd == "skills" {
            let sub = positional.count > 1 ? positional[1] : "list"
            switch sub {
            case "path":
                print(FileManager.default.currentDirectoryPath + "/plugin/skills/ferro-capture/SKILL.md")
            case "get":
                let skillPath = FileManager.default.currentDirectoryPath + "/plugin/skills/ferro-capture/SKILL.md"
                let text = (try? String(contentsOfFile: skillPath, encoding: .utf8)) ?? "Skill not found at \(skillPath)"
                print(text)
            default:
                let list = (try? JSONEncoder().encode(AiNativeHelp.skillsList())).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                print(list)
            }
            return
        }

        do {
            let vaultRoot = flags["vault-root"].map { URL(fileURLWithPath: $0) }
            let dispatcher = try CommandDispatcher(vaultRoot: vaultRoot, policy: policy)
            if cmd == "__record-worker" {
                let code = dispatcher.runRecordWorker(args: flags)
                exit(code)
            }
            if cmd == "mcp" {
                let server = McpServer(dispatcher: dispatcher)
                server.runLoop()
                return
            }

            let envelope = dispatcher.dispatch(command: cmd, args: flags, harness: "CLI")
            print(envelope.toJSONString())
            if !envelope.ok {
                exit(1)
            }
        } catch {
            let escaped = error.localizedDescription
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ")
            print(#"{"ok":false,"schema_version":1,"error":{"code":"INIT_FAILED","message":"\#(escaped)","hint":"Check ~/Pictures/FerroCapture write permissions.","docs_command":"ferro-capture help --llms"}}"#)
            exit(1)
        }
    }
}
