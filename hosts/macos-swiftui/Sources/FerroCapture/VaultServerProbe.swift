import Foundation
import FerroCaptureKit

struct VaultServerProbe: Sendable {
    let count: Int
    let shared: Int

    struct Configuration: Codable {
        struct Server: Codable {
            let command: String
            let args: [String]
        }
        let mcpServers: [String: Server]
    }

    static func configuration(executable: String) throws -> String {
        let server = Configuration.Server(command: executable, args: ["mcp"])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Configuration(mcpServers: ["ferro-capture": server]))
        return String(decoding: data, as: UTF8.self)
    }

    private struct Reply: Decodable {
        struct Body: Decodable {
            struct Tool: Decodable { let name: String }
            struct Envelope: Decodable {
                struct Status: Decodable { let vaultIdentity: String; let access: String; let sourceCount: Int }
                let ok: Bool
                let data: Status
            }
            let protocolVersion: String?
            let tools: [Tool]?
            let structuredContent: Envelope?
        }
        let jsonrpc: String
        let id: Int
        let result: Body
    }

    static func read(_ text: String, identity: String) -> VaultServerProbe? {
        let decoder = JSONDecoder()
        let replies = text.split(separator: "\n").compactMap { try? decoder.decode(Reply.self, from: Data($0.utf8)) }
        guard replies.map(\.id) == [1, 2, 3], replies.allSatisfy({ $0.jsonrpc == "2.0" }),
              replies[0].result.protocolVersion == "2024-11-05",
              let tools = replies[1].result.tools, Set(tools.map(\.name)).isSuperset(of: ["vault_search", "vault_get"]),
              let response = replies[2].result.structuredContent, response.ok, response.data.vaultIdentity == identity,
              ["none", "selection"].contains(response.data.access) else { return nil }
        return VaultServerProbe(count: tools.count, shared: response.data.sourceCount)
    }

    static func run(binary: String, root: URL) -> VaultServerProbe? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = ["mcp"]
        let input = Pipe(), output = Pipe()
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        let lines = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"FerroCapture","version":"1"}}}
        {"jsonrpc":"2.0","method":"notifications/initialized"}
        {"jsonrpc":"2.0","id":2,"method":"tools/list"}
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capture_status","arguments":{"scope":"vault"}}}
        """
        do {
            try proc.run()
            defer { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if proc.isRunning { proc.terminate() } }
            try input.fileHandleForWriting.write(contentsOf: Data((lines + "\n").utf8))
            try input.fileHandleForWriting.close()
            guard let data = try output.fileHandleForReading.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return read(text, identity: VaultGrantStore(rootDirectory: root).identity)
        } catch { return nil }
    }
}
