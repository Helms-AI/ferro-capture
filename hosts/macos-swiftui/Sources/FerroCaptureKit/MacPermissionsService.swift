import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import Security
import Speech

// MARK: - macOS Privacy & Security Permissions Service

public enum MacPermissionKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case screenRecording
    case accessibility
    case microphone
    case camera
    case speechRecognition

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenRecording: return "Screen Recording"
        case .accessibility: return "Accessibility"
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .speechRecognition: return "Speech Recognition"
        }
    }

    public var purpose: String {
        switch self {
        case .screenRecording: return "Required to capture screenshots, scrolling frames, and video."
        case .accessibility: return "Window snapping, cursor telemetry, and auto-zoom."
        case .microphone: return "Records optional voiceover track alongside screen video."
        case .camera: return "Shows optional webcam bubble overlay during recordings."
        case .speechRecognition: return "Generates optional captions strictly on-device."
        }
    }

    public var tccServiceName: String {
        switch self {
        case .screenRecording: return "ScreenCapture"
        case .accessibility: return "Accessibility"
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .speechRecognition: return "SpeechRecognition"
        }
    }

    public var isRequired: Bool {
        self == .screenRecording
    }

    public var supportsDragAndDrop: Bool {
        self == .screenRecording || self == .accessibility
    }

    public var settingsURL: URL {
        switch self {
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        case .camera:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
        case .speechRecognition:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")!
        }
    }
}

public enum MacPermissionState: String, Codable, Sendable, Equatable {
    case granted
    case notDetermined
    case denied
    case restricted
}

public struct MacPermissionStatus: Codable, Sendable, Identifiable, Equatable {
    public let kind: MacPermissionKind
    public let title: String
    public let purpose: String
    public let state: MacPermissionState
    public let isRequired: Bool
    public let settingsURL: URL
    public let supportsDragAndDrop: Bool

    public var id: MacPermissionKind { kind }

    public init(kind: MacPermissionKind, state: MacPermissionState) {
        self.kind = kind
        self.title = kind.title
        self.purpose = kind.purpose
        self.state = state
        self.isRequired = kind.isRequired
        self.settingsURL = kind.settingsURL
        self.supportsDragAndDrop = kind.supportsDragAndDrop
    }
}

public enum CaptureOperationKind: Equatable, Hashable, Sendable {
    case stillCapture
    case scrollCapture
    case videoRecord(includeMic: Bool)
    case gifCapture
    case rollingReplay
    case pixelRuler
    case pipelineCapture
    case microphoneAudio
    case webcamOverlay
    case speechCaptions
    case windowSnapAndTelemetry

    public var requiredPermissions: [MacPermissionKind] {
        switch self {
        case .stillCapture, .scrollCapture, .gifCapture, .rollingReplay, .pixelRuler, .pipelineCapture:
            return [.screenRecording]
        case .videoRecord(let includeMic):
            return includeMic ? [.screenRecording, .microphone] : [.screenRecording]
        case .microphoneAudio:
            return [.microphone]
        case .webcamOverlay:
            return [.camera]
        case .speechCaptions:
            return [.speechRecognition]
        case .windowSnapAndTelemetry:
            return []
        }
    }

    public var recommendedPermissions: [MacPermissionKind] {
        switch self {
        case .windowSnapAndTelemetry:
            return [.accessibility]
        default:
            return []
        }
    }

    public var displayName: String {
        switch self {
        case .stillCapture: return "Screen Capture"
        case .scrollCapture: return "Scrolling 2D Capture"
        case .videoRecord(let includeMic): return includeMic ? "Video Recording (with Microphone)" : "Video Recording"
        case .gifCapture: return "GIF / Animated WebP"
        case .rollingReplay: return "Rolling Replay Buffer"
        case .pixelRuler: return "Ruler & Eyedropper"
        case .pipelineCapture: return "Pipeline Capture"
        case .microphoneAudio: return "Microphone"
        case .webcamOverlay: return "Webcam Bubble"
        case .speechCaptions: return "On-Device Captions"
        case .windowSnapAndTelemetry: return "Window Snapping & Cursor Telemetry"
        }
    }
}

public struct PermissionGateDecision: Sendable, Equatable {
    public let operation: CaptureOperationKind
    public let isAllowed: Bool
    public let missingRequired: [MacPermissionKind]
    public let missingRecommended: [MacPermissionKind]
    public let requiresRelaunchHint: Bool
    public let message: String

    public init(
        operation: CaptureOperationKind,
        isAllowed: Bool,
        missingRequired: [MacPermissionKind],
        missingRecommended: [MacPermissionKind],
        requiresRelaunchHint: Bool,
        message: String
    ) {
        self.operation = operation
        self.isAllowed = isAllowed
        self.missingRequired = missingRequired
        self.missingRecommended = missingRecommended
        self.requiresRelaunchHint = requiresRelaunchHint
        self.message = message
    }
}

public enum CodeSigningKind: String, Codable, Sendable, Equatable {
    case developerId
    case appleDevelopment
    case adHoc
    case unsigned
    case unknown
}

public struct CodeSigningInfo: Codable, Sendable, Equatable {
    public let kind: CodeSigningKind
    public let signingAuthority: String?
    public let teamIdentifier: String?
    public let isTccStableAcrossRebuilds: Bool
    public let summary: String

    public init(
        kind: CodeSigningKind,
        signingAuthority: String?,
        teamIdentifier: String?,
        isTccStableAcrossRebuilds: Bool,
        summary: String
    ) {
        self.kind = kind
        self.signingAuthority = signingAuthority
        self.teamIdentifier = teamIdentifier
        self.isTccStableAcrossRebuilds = isTccStableAcrossRebuilds
        self.summary = summary
    }
}

public enum MacPermissionsService {
    /// Evaluates whether a capture/media operation is allowed to proceed under the provided permission snapshot.
    public static func evaluate(
        operation: CaptureOperationKind,
        statuses: [MacPermissionStatus] = allStatuses(),
        hasRequestedScreenRecordingThisSession: Bool = false
    ) -> PermissionGateDecision {
        var stateByKind: [MacPermissionKind: MacPermissionState] = [:]
        for status in statuses {
            stateByKind[status.kind] = status.state
        }

        let missingRequired = operation.requiredPermissions.filter { stateByKind[$0] != .granted }
        let missingRecommended = operation.recommendedPermissions.filter { stateByKind[$0] != .granted }
        let isAllowed = missingRequired.isEmpty
        let needsRelaunch = hasRequestedScreenRecordingThisSession && missingRequired.contains(.screenRecording)

        let message: String
        if isAllowed {
            if missingRecommended.isEmpty {
                message = "\(operation.displayName) ready."
            } else {
                let recNames = missingRecommended.map(\.title).joined(separator: ", ")
                message = "\(operation.displayName) ready (optional: \(recNames))."
            }
        } else {
            let reqNames = missingRequired.map(\.title).joined(separator: " and ")
            if needsRelaunch {
                message = "\(operation.displayName) requires \(reqNames). If already enabled in System Settings, relaunch FerroCapture."
            } else {
                message = "\(operation.displayName) cannot start until \(reqNames) is granted."
            }
        }

        return PermissionGateDecision(
            operation: operation,
            isAllowed: isAllowed,
            missingRequired: missingRequired,
            missingRecommended: missingRecommended,
            requiresRelaunchHint: needsRelaunch,
            message: message
        )
    }

    /// A bare CLI reports its folder as the main bundle, so its signature is on the executable instead.
    public static func signingTarget(
        bundleURL: URL = Bundle.main.bundleURL,
        executableURL: URL? = Bundle.main.executableURL
    ) -> URL {
        bundleURL.pathExtension.lowercased() == "app" ? bundleURL : executableURL ?? bundleURL
    }

    /// Inspects the bundle's macOS code signature to report whether TCC permissions will persist across rebuilds.
    public static func inspectCodeSigning(bundleURL: URL = signingTarget()) -> CodeSigningInfo {
        let standardized = bundleURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            return CodeSigningInfo(
                kind: .unsigned,
                signingAuthority: nil,
                teamIdentifier: nil,
                isTccStableAcrossRebuilds: false,
                summary: "Unsigned binary · macOS may not persist privacy permissions."
            )
        }

        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(standardized as CFURL, [], &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return CodeSigningInfo(
                kind: .unsigned,
                signingAuthority: nil,
                teamIdentifier: nil,
                isTccStableAcrossRebuilds: false,
                summary: "Unsigned binary · macOS may not persist privacy permissions."
            )
        }

        var infoCF: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(
            code,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard infoStatus == errSecSuccess, let info = infoCF as? [String: Any] else {
            return CodeSigningInfo(
                kind: .unknown,
                signingAuthority: nil,
                teamIdentifier: nil,
                isTccStableAcrossRebuilds: false,
                summary: "Unable to verify code signature · permissions may reset after updates."
            )
        }

        let rawFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let flags = SecCodeSignatureFlags(rawValue: rawFlags)
        let teamId = info[kSecCodeInfoTeamIdentifier as String] as? String

        var authority: String?
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let leaf = certs.first,
           let subject = SecCertificateCopySubjectSummary(leaf) as String? {
            authority = subject
        }

        if flags.contains(.adhoc) {
            return CodeSigningInfo(
                kind: .adHoc,
                signingAuthority: authority,
                teamIdentifier: nil,
                isTccStableAcrossRebuilds: false,
                summary: "Ad-hoc dev build · macOS resets Screen Recording after each rebuild unless signed with a certificate."
            )
        }

        if let auth = authority {
            if auth.contains("Developer ID Application") {
                return CodeSigningInfo(
                    kind: .developerId,
                    signingAuthority: auth,
                    teamIdentifier: teamId,
                    isTccStableAcrossRebuilds: true,
                    summary: "Signed build (\(auth)) · macOS permissions persist across updates."
                )
            }
            if auth.contains("Apple Development") {
                return CodeSigningInfo(
                    kind: .appleDevelopment,
                    signingAuthority: auth,
                    teamIdentifier: teamId,
                    isTccStableAcrossRebuilds: true,
                    summary: "Signed build (\(auth)) · macOS permissions persist across updates."
                )
            }
            return CodeSigningInfo(
                kind: .unknown,
                signingAuthority: auth,
                teamIdentifier: teamId,
                isTccStableAcrossRebuilds: teamId != nil && !(teamId?.isEmpty ?? true),
                summary: "Signed build (\(auth)) · macOS permissions persist across updates."
            )
        }

        return CodeSigningInfo(
            kind: .unsigned,
            signingAuthority: nil,
            teamIdentifier: nil,
            isTccStableAcrossRebuilds: false,
            summary: "Unsigned binary · macOS may not persist privacy permissions."
        )
    }
    /// Non-prompting live probe of a single macOS permission.
    public static func currentState(for kind: MacPermissionKind) -> MacPermissionState {
        switch kind {
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .notDetermined
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .notDetermined
        case .microphone:
            return mapAVStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera:
            return mapAVStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .speechRecognition:
            return mapSpeechStatus(SFSpeechRecognizer.authorizationStatus())
        }
    }

    public static func currentStatus(for kind: MacPermissionKind) -> MacPermissionStatus {
        MacPermissionStatus(kind: kind, state: currentState(for: kind))
    }

    public static func allStatuses() -> [MacPermissionStatus] {
        MacPermissionKind.allCases.map { currentStatus(for: $0) }
    }

    /// Explicit user-triggered permission request.
    public static func requestAccess(for kind: MacPermissionKind) async -> MacPermissionState {
        switch kind {
        case .screenRecording:
            return CGRequestScreenCaptureAccess() ? .granted : .denied
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options) ? .granted : .notDetermined
        case .microphone:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            return granted ? .granted : currentState(for: .microphone)
        case .camera:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .granted : currentState(for: .camera)
        case .speechRecognition:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: mapSpeechStatus(status))
                }
            }
        }
    }

    /// Resets this app's stale macOS TCC entry for `kind` via `/usr/bin/tccutil`.
    @discardableResult
    public static func resetTccEntry(
        for kind: MacPermissionKind,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        let trimmed = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetId: String
        if !trimmed.isEmpty {
            targetId = trimmed
        } else if resolveDraggableAppBundleURL() != nil {
            targetId = "ai.helms.ferrocapture"
        } else {
            return false
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        proc.arguments = ["reset", kind.tccServiceName, targetId]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Builds safe positional `/bin/sh` arguments that wait for `pid` to exit, then relaunch `appURL`.
    public static func buildRelaunchHelperArguments(appURL: URL, waitingForPid pid: Int32) -> [String] {
        let script = "pid=\"$1\"; app=\"$2\"; i=0; while kill -0 \"$pid\" 2>/dev/null && [ \"$i\" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; /usr/bin/open -n \"$app\""
        return ["-c", script, "ferro-relaunch", "\(pid)", appURL.path]
    }

    /// Spawns a detached relaunch helper that reopens `appURL` cleanly once `pid` exits.
    public static func spawnRelaunchHelper(
        appURL: URL,
        waitingForPid pid: Int32 = ProcessInfo.processInfo.processIdentifier
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = buildRelaunchHelperArguments(appURL: appURL, waitingForPid: pid)
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    public static func openSystemSettings(for kind: MacPermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }

    public static func revealAppInFinder(bundleURL: URL = Bundle.main.bundleURL) {
        let target = resolveDraggableAppBundleURL(bundleURL: bundleURL) ?? bundleURL.standardizedFileURL
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    /// Returns the `.app` bundle URL if running inside a real macOS app bundle on disk, or `nil` otherwise.
    public static func resolveDraggableAppBundleURL(bundleURL: URL = Bundle.main.bundleURL) -> URL? {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: standardized.path) else {
            return nil
        }
        return standardized
    }

    public static func badgeLabel(for status: MacPermissionStatus) -> String {
        switch status.state {
        case .granted:
            return "Granted"
        case .denied, .restricted:
            return "Action Needed"
        case .notDetermined:
            return status.isRequired ? "Action Needed" : "Optional"
        }
    }

    public static func summaryLine(for statuses: [MacPermissionStatus]) -> String {
        let total = statuses.count
        let granted = statuses.filter { $0.state == .granted }.count
        if granted == total && total > 0 {
            return "All \(total) permissions granted"
        }
        if let screen = statuses.first(where: { $0.kind == .screenRecording }), screen.state != .granted {
            return "Screen Recording required · \(granted)/\(total) granted"
        }
        return "\(granted)/\(total) granted · Screen Recording active"
    }

    private static func mapAVStatus(_ status: AVAuthorizationStatus) -> MacPermissionState {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .notDetermined
        }
    }

    private static func mapSpeechStatus(_ status: SFSpeechRecognizerAuthorizationStatus) -> MacPermissionState {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .notDetermined
        }
    }
}
