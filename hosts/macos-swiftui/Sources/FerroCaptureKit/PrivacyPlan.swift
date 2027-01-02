import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A program whose windows could show in a capture.
public struct ShownApp: Equatable, Sendable {
    public let processID: pid_t
    public let name: String
    public let bundleID: String

    public init(processID: pid_t, name: String, bundleID: String) {
        self.processID = processID
        self.name = name
        self.bundleID = bundleID
    }
}

/// A window that could show in a capture.
public struct ShownWindow: Equatable, Sendable {
    public let id: CGWindowID
    public let processID: pid_t
    public let title: String
    public let layer: Int

    public init(id: CGWindowID, processID: pid_t, title: String, layer: Int = 0) {
        self.id = id
        self.processID = processID
        self.title = title
        self.layer = layer
    }
}

/// What a capture leaves out.
///
/// A hidden app stays hidden when it opens another window. An exception turns the choice for its app around:
/// a window of a shown app is left out, and a window of a hidden app is shown.
public struct PrivacyPlan: Equatable, Sendable {
    public let hiddenApps: Set<pid_t>
    public let exceptions: Set<CGWindowID>

    public init(apps: [ShownApp], windows: [ShownWindow], rules: [LivePrivacyRule], alsoHidden: Set<CGWindowID> = []) {
        let hidden = Set(apps.filter { LivePrivacyEngine.hides($0, rules: rules) }.map(\.processID))
        hiddenApps = hidden
        exceptions = Set(windows.filter { window in
            // Widgets belong to Notification Center, but they are part of the desktop.
            if hidden.contains(window.processID) { return window.layer < 0 }
            return alsoHidden.contains(window.id) || LivePrivacyEngine.hides(windowTitle: window.title, rules: rules)
        }.map(\.id))
    }

    /// Windows that are not on screen yet count too, so a notification is left out from its first moment.
    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    }

    init(content: SCShareableContent, rules: [LivePrivacyRule], alsoHidden: [CGWindowID]) {
        self.init(
            apps: content.applications.map { ShownApp(processID: $0.processID, name: $0.applicationName, bundleID: $0.bundleIdentifier) },
            windows: content.windows.map {
                ShownWindow(id: $0.windowID, processID: $0.owningApplication?.processID ?? -1, title: $0.title ?? "", layer: $0.windowLayer)
            },
            rules: rules,
            alsoHidden: Set(alsoHidden)
        )
    }

    func filter(display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        SCContentFilter(
            display: display,
            excludingApplications: content.applications.filter { hiddenApps.contains($0.processID) },
            exceptingWindows: content.windows.filter { exceptions.contains($0.windowID) }
        )
    }
}
