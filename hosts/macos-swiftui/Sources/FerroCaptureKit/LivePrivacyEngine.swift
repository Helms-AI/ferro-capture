import Foundation

public struct LivePrivacyRule: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let label: String
    public let matchPattern: String
    public var enabled: Bool

    /// The words on screen. The stored label stays as it was in older versions.
    public var title: String {
        switch id {
        case "env-secrets": return "Windows with .env in the title"
        case "slack-dms": return "Slack"
        case "os-toasts": return "Notifications"
        default: return label
        }
    }

    public init(id: String, label: String, matchPattern: String, enabled: Bool = true) {
        self.id = id
        self.label = label
        self.matchPattern = matchPattern
        self.enabled = enabled
    }
}

public enum LivePrivacyEngine {
    public static let defaultRules: [LivePrivacyRule] = [
        LivePrivacyRule(id: "env-secrets", label: ".env & API key buffers", matchPattern: ".env", enabled: true),
        LivePrivacyRule(id: "slack-dms", label: "Slack DM windows & toasts", matchPattern: "slack", enabled: true),
        LivePrivacyRule(id: "os-toasts", label: "Incoming OS notification banners", matchPattern: "notification", enabled: true),
    ]

    private static let notificationCenter = "com.apple.notificationcenterui"

    /// A whole app, with every window it opens later.
    public static func hides(_ app: ShownApp, rules: [LivePrivacyRule]) -> Bool {
        rules.contains { rule in
            guard rule.enabled, !rule.matchPattern.isEmpty else { return false }
            // The name of Notification Center differs in each language.
            if rule.id == "os-toasts" { return app.bundleID == notificationCenter }
            return app.name.localizedCaseInsensitiveContains(rule.matchPattern)
        }
    }

    /// One window of an app that is otherwise shown.
    public static func hides(windowTitle: String, rules: [LivePrivacyRule]) -> Bool {
        rules.contains { rule in
            rule.enabled && rule.id != "os-toasts" && !rule.matchPattern.isEmpty
                && windowTitle.localizedCaseInsensitiveContains(rule.matchPattern)
        }
    }
}

/// Natural-language pipeline builder emitting a validated `PipelineDefinition`.
public enum PipelineBuilder {
    public static func build(from prompt: String, existingShortcuts: Set<String> = []) -> PipelineDefinition {
        let lower = prompt.lowercased()
        var steps: [String] = []
        if lower.contains("window") {
            steps.append("Capture Window")
        } else {
            steps.append("Capture Region")
        }
        if lower.contains("redact") || lower.contains("secret") || lower.contains("pii") {
            steps.append("Auto-Redact Secrets")
        }
        if lower.contains("frame") || lower.contains("beautif") {
            steps.append("Apply Dark Frame")
        }
        if lower.contains("ocr") || lower.contains("text") {
            steps.append("Offline Vision OCR")
        }
        steps.append("Save Local Vault")
        if lower.contains("onedrive") {
            steps.append("Upload to OneDrive")
        } else if lower.contains("google drive") || lower.contains("drive") {
            steps.append("Upload to Google Drive")
        } else if lower.contains("dropbox") {
            steps.append("Upload to Dropbox")
        } else if lower.contains("s3") || lower.contains("r2") {
            steps.append("Upload to S3 / R2")
        }
        if lower.contains("link") || lower.contains("copy") {
            steps.append("Copy Share Link")
        }

        let candidates = ["⇧⌘2", "⇧⌘6", "⇧⌘7", "⇧⌘8", "⇧⌘9"]
        let shortcut = candidates.first { !existingShortcuts.contains($0) } ?? "⇧⌘9"
        return PipelineDefinition(
            id: "ai-pipe-\(UUID().uuidString.prefix(6).lowercased())",
            name: "AI Custom Pipeline",
            enabled: true,
            steps: steps,
            shortcut: shortcut
        )
    }
}
