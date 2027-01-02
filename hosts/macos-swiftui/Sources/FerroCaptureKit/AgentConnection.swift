import Foundation

/// The coding agents that the settings explain, and how each one connects.
public enum AgentConnection: String, Sendable, CaseIterable, Identifiable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case cursor = "Cursor"
    case antigravity = "Antigravity"

    public var id: String { rawValue }

    /// The command that installs the plugin, or nil when the agent needs the server settings instead.
    public var installCommand: String? {
        switch self {
        case .claudeCode:
            return "claude plugin marketplace add Helms-AI/ferro-marketplace && claude plugin install ferro-capture@ferro"
        case .codex:
            return "codex plugin marketplace add Helms-AI/ferro-marketplace && codex plugin add ferro-capture@ferro"
        case .cursor, .antigravity:
            return nil
        }
    }
}
