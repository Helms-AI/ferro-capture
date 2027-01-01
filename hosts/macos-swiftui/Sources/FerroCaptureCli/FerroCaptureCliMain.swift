import FerroCaptureKit
import Foundation

public struct FerroCaptureCliArgs: Sendable, Equatable {
    public let positional: [String]
    public let flags: [String: String]
    public let allowUploadFlag: Bool
    public let allowAvFlag: Bool
    public let noAutoRedactPiiFlag: Bool

    public static func parse(_ rawArgs: [String]) -> FerroCaptureCliArgs {
        var allowUploadFlag = false
        var allowAvFlag = false
        var noAutoRedactPiiFlag = false
        var positional: [String] = []
        var flags: [String: String] = [:]

        var i = 0
        while i < rawArgs.count {
            let arg = rawArgs[i]
            switch arg {
            case "--allow-upload":
                allowUploadFlag = true
                i += 1
            case "--allow-av":
                allowAvFlag = true
                i += 1
            case "--no-auto-redact-pii":
                noAutoRedactPiiFlag = true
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

        return FerroCaptureCliArgs(
            positional: positional,
            flags: flags,
            allowUploadFlag: allowUploadFlag,
            allowAvFlag: allowAvFlag,
            noAutoRedactPiiFlag: noAutoRedactPiiFlag
        )
    }

    public func resolvedStateDirectory() -> URL {
        if let raw = flags["vault-root"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           raw != "true" {
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return StorageProviderCatalog.defaultStateDirectory()
    }
}

@main
enum FerroCaptureCliMain {
    static func main() {
        let parsed = FerroCaptureCliArgs.parse(Array(CommandLine.arguments.dropFirst()))
        let positional = parsed.positional
        let flags = parsed.flags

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

        if cmd == "run-checked" {
            let outcome = CheckedCommand.run(FileHandle.standardInput.readDataToEndOfFile())
            print(outcome.reply)
            exit(outcome.exitCode)
        }

        do {
            let stateDir = parsed.resolvedStateDirectory()
            let policy = McpPolicyGuard.resolveProcessPolicy(
                stateDirectory: stateDir,
                allowUploadFlag: parsed.allowUploadFlag,
                allowAvFlag: parsed.allowAvFlag,
                noAutoRedactPiiFlag: parsed.noAutoRedactPiiFlag
            )
            let dispatcher = try CommandDispatcher(vaultRoot: stateDir, policy: policy)
            if cmd == "__record-worker" {
                let code = dispatcher.runRecordWorker(args: flags)
                exit(code)
            }
            if cmd == "mcp" {
                let server = McpServer(dispatcher: dispatcher)
                server.runLoop(checkedInput: flags["checked-input"] != nil)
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
