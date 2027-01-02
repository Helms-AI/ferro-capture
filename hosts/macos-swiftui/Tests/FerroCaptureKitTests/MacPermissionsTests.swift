import Foundation
import XCTest
@testable import FerroCaptureKit

final class MacPermissionsTests: XCTestCase {

    func testAllFivePermissionsHaveExactSystemSettingsDeepLinks() {
        let expected: [(MacPermissionKind, String)] = [
            (.screenRecording, "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"),
            (.accessibility, "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
            (.microphone, "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"),
            (.camera, "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"),
            (.speechRecognition, "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"),
        ]
        XCTAssertEqual(MacPermissionKind.allCases.count, 5)
        for (kind, rawURL) in expected {
            XCTAssertEqual(kind.settingsURL.absoluteString, rawURL)
        }
    }

    func testSupportsDragAndDropFlagsAndRequiredClassification() {
        XCTAssertTrue(MacPermissionKind.screenRecording.supportsDragAndDrop)
        XCTAssertTrue(MacPermissionKind.accessibility.supportsDragAndDrop)
        XCTAssertFalse(MacPermissionKind.microphone.supportsDragAndDrop)
        XCTAssertFalse(MacPermissionKind.camera.supportsDragAndDrop)
        XCTAssertFalse(MacPermissionKind.speechRecognition.supportsDragAndDrop)

        XCTAssertTrue(MacPermissionKind.screenRecording.isRequired)
        XCTAssertFalse(MacPermissionKind.accessibility.isRequired)
        XCTAssertFalse(MacPermissionKind.microphone.isRequired)
        XCTAssertFalse(MacPermissionKind.camera.isRequired)
        XCTAssertFalse(MacPermissionKind.speechRecognition.isRequired)
    }

    func testResolveDraggableAppBundleURL() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-dnd-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let appURL = tmpDir.appendingPathComponent("FerroCapture.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)

        XCTAssertEqual(
            MacPermissionsService.resolveDraggableAppBundleURL(bundleURL: appURL)?.standardizedFileURL,
            appURL.standardizedFileURL
        )

        // Bare non-.app directory returns nil
        let bareDir = tmpDir.appendingPathComponent("build-out", isDirectory: true)
        try FileManager.default.createDirectory(at: bareDir, withIntermediateDirectories: true)
        XCTAssertNil(MacPermissionsService.resolveDraggableAppBundleURL(bundleURL: bareDir))

        // Non-existent .app returns nil
        let missingApp = tmpDir.appendingPathComponent("Missing.app", isDirectory: true)
        XCTAssertNil(MacPermissionsService.resolveDraggableAppBundleURL(bundleURL: missingApp))
    }

    func testStatusLabelsAndSummaryLogic() {
        let grantedAll: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: .granted)
        }
        XCTAssertEqual(MacPermissionsService.summaryLine(for: grantedAll), "All 5 permissions granted")
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: grantedAll[0]), "Granted")

        let missingScreen: [MacPermissionStatus] = [
            MacPermissionStatus(kind: .screenRecording, state: .notDetermined),
            MacPermissionStatus(kind: .accessibility, state: .granted),
            MacPermissionStatus(kind: .microphone, state: .notDetermined),
            MacPermissionStatus(kind: .camera, state: .denied),
            MacPermissionStatus(kind: .speechRecognition, state: .restricted),
        ]
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: missingScreen[0]), "Action Needed")
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: missingScreen[1]), "Granted")
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: missingScreen[2]), "Optional")
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: missingScreen[3]), "Action Needed")
        XCTAssertEqual(MacPermissionsService.badgeLabel(for: missingScreen[4]), "Action Needed")
        XCTAssertTrue(MacPermissionsService.summaryLine(for: missingScreen).contains("Screen Recording required"))

        let screenGrantedOnly: [MacPermissionStatus] = [
            MacPermissionStatus(kind: .screenRecording, state: .granted),
            MacPermissionStatus(kind: .accessibility, state: .notDetermined),
            MacPermissionStatus(kind: .microphone, state: .notDetermined),
            MacPermissionStatus(kind: .camera, state: .notDetermined),
            MacPermissionStatus(kind: .speechRecognition, state: .notDetermined),
        ]
        XCTAssertEqual(MacPermissionsService.summaryLine(for: screenGrantedOnly), "1/5 granted · Screen Recording active")
    }

    func testEvaluatePermissionGateForScreenCaptureOperations() {
        let missingScreen: [MacPermissionStatus] = [
            MacPermissionStatus(kind: .screenRecording, state: .notDetermined),
            MacPermissionStatus(kind: .accessibility, state: .notDetermined),
            MacPermissionStatus(kind: .microphone, state: .granted),
            MacPermissionStatus(kind: .camera, state: .granted),
            MacPermissionStatus(kind: .speechRecognition, state: .granted),
        ]
        let screenOnly: [MacPermissionStatus] = [
            MacPermissionStatus(kind: .screenRecording, state: .granted),
            MacPermissionStatus(kind: .accessibility, state: .notDetermined),
            MacPermissionStatus(kind: .microphone, state: .notDetermined),
            MacPermissionStatus(kind: .camera, state: .notDetermined),
            MacPermissionStatus(kind: .speechRecognition, state: .notDetermined),
        ]

        let screenOps: [CaptureOperationKind] = [
            .stillCapture,
            .scrollCapture,
            .gifCapture,
            .rollingReplay,
            .pixelRuler,
            .pipelineCapture,
            .videoRecord(includeMic: false),
        ]
        for op in screenOps {
            let blocked = MacPermissionsService.evaluate(operation: op, statuses: missingScreen)
            XCTAssertFalse(blocked.isAllowed, "\(op) must be blocked when Screen Recording is missing")
            XCTAssertEqual(blocked.missingRequired, [.screenRecording])
            XCTAssertFalse(blocked.requiresRelaunchHint)

            let allowed = MacPermissionsService.evaluate(operation: op, statuses: screenOnly)
            XCTAssertTrue(allowed.isAllowed, "\(op) must be allowed when Screen Recording is granted")
            XCTAssertTrue(allowed.missingRequired.isEmpty)
        }

        let relaunchDecision = MacPermissionsService.evaluate(
            operation: .stillCapture,
            statuses: missingScreen,
            hasRequestedScreenRecordingThisSession: true
        )
        XCTAssertFalse(relaunchDecision.isAllowed)
        XCTAssertTrue(relaunchDecision.requiresRelaunchHint)
    }

    func testEvaluatePermissionGateForVideoMicCameraSpeechAndAccessibility() {
        let missingBoth: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: .notDetermined)
        }
        let screenOnly: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: $0 == .screenRecording ? .granted : .denied)
        }
        let micOnly: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: $0 == .microphone ? .granted : .notDetermined)
        }
        let screenAndMic: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: ($0 == .screenRecording || $0 == .microphone) ? .granted : .notDetermined)
        }
        let allGranted: [MacPermissionStatus] = MacPermissionKind.allCases.map {
            MacPermissionStatus(kind: $0, state: .granted)
        }

        let blockedBoth = MacPermissionsService.evaluate(operation: .videoRecord(includeMic: true), statuses: missingBoth)
        XCTAssertFalse(blockedBoth.isAllowed)
        XCTAssertEqual(blockedBoth.missingRequired, [.screenRecording, .microphone])

        let blockedMic = MacPermissionsService.evaluate(operation: .videoRecord(includeMic: true), statuses: screenOnly)
        XCTAssertFalse(blockedMic.isAllowed)
        XCTAssertEqual(blockedMic.missingRequired, [.microphone])

        let blockedScreen = MacPermissionsService.evaluate(operation: .videoRecord(includeMic: true), statuses: micOnly)
        XCTAssertFalse(blockedScreen.isAllowed)
        XCTAssertEqual(blockedScreen.missingRequired, [.screenRecording])

        let allowedVideoMic = MacPermissionsService.evaluate(operation: .videoRecord(includeMic: true), statuses: screenAndMic)
        XCTAssertTrue(allowedVideoMic.isAllowed)
        XCTAssertTrue(allowedVideoMic.missingRequired.isEmpty)

        XCTAssertFalse(MacPermissionsService.evaluate(operation: .microphoneAudio, statuses: screenOnly).isAllowed)
        XCTAssertTrue(MacPermissionsService.evaluate(operation: .microphoneAudio, statuses: micOnly).isAllowed)

        XCTAssertFalse(MacPermissionsService.evaluate(operation: .webcamOverlay, statuses: screenAndMic).isAllowed)
        XCTAssertTrue(MacPermissionsService.evaluate(operation: .webcamOverlay, statuses: allGranted).isAllowed)

        XCTAssertFalse(MacPermissionsService.evaluate(operation: .speechCaptions, statuses: screenAndMic).isAllowed)
        XCTAssertTrue(MacPermissionsService.evaluate(operation: .speechCaptions, statuses: allGranted).isAllowed)

        let axDecision = MacPermissionsService.evaluate(operation: .windowSnapAndTelemetry, statuses: screenOnly)
        XCTAssertTrue(axDecision.isAllowed)
        XCTAssertTrue(axDecision.missingRequired.isEmpty)
        XCTAssertEqual(axDecision.missingRecommended, [.accessibility])
    }

    func testSigningTargetIsTheExecutableOutsideAnAppBundle() {
        let folder = URL(fileURLWithPath: "/opt/plugin/runtime", isDirectory: true)
        let cli = folder.appendingPathComponent("ferro-capture-macos-arm64")
        XCTAssertEqual(MacPermissionsService.signingTarget(bundleURL: folder, executableURL: cli), cli)
        XCTAssertEqual(MacPermissionsService.signingTarget(bundleURL: folder, executableURL: nil), folder)
        let app = URL(fileURLWithPath: "/Applications/FerroCapture.app", isDirectory: true)
        let inner = app.appendingPathComponent("Contents/MacOS/FerroCapture")
        XCTAssertEqual(MacPermissionsService.signingTarget(bundleURL: app, executableURL: inner), app)
    }

    func testInspectCodeSigningHandlesMissingAndSystemBinary() {
        let missing = URL(fileURLWithPath: "/nonexistent/ferro-capture-missing-\(UUID().uuidString).app")
        let missingInfo = MacPermissionsService.inspectCodeSigning(bundleURL: missing)
        XCTAssertEqual(missingInfo.kind, .unsigned)
        XCTAssertFalse(missingInfo.isTccStableAcrossRebuilds)
        XCTAssertFalse(missingInfo.summary.isEmpty)

        let systemURL = URL(fileURLWithPath: "/usr/bin/true")
        if FileManager.default.fileExists(atPath: systemURL.path) {
            let sysInfo = MacPermissionsService.inspectCodeSigning(bundleURL: systemURL)
            XCTAssertFalse(sysInfo.summary.isEmpty)
        }
    }

    func testTrayMenuReflectsScreenRecordingPermissionState() {
        let registry = HotkeyRegistry(preset: .ferro)

        let blockedSections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: true,
            recentCount: 0,
            screenRecordingGranted: false
        )
        let appSectionBlocked = blockedSections.first { $0.id == "app" }
        XCTAssertNotNil(appSectionBlocked)
        XCTAssertEqual(appSectionBlocked?.items.first(where: { $0.id == "open_main_app" })?.statusSuffix, "Permissions needed")
        XCTAssertNotNil(appSectionBlocked?.items.first(where: { $0.id == "open_permissions" }))
        let stillBlocked = blockedSections.first { $0.id == "still" }
        XCTAssertEqual(stillBlocked?.items.first(where: { $0.id == "capture_region" })?.statusSuffix, "Permissions needed")
        let videoBlocked = blockedSections.first { $0.id == "video" }
        XCTAssertEqual(videoBlocked?.items.first(where: { $0.id == "record_video" })?.statusSuffix, "Permissions needed")
        XCTAssertEqual(videoBlocked?.items.first(where: { $0.id == "record_gif" })?.statusSuffix, "Permissions needed")
        XCTAssertEqual(videoBlocked?.items.first(where: { $0.id == "save_replay" })?.statusSuffix, "Permissions needed")
        let toolsBlocked = blockedSections.first { $0.id == "tools" }
        XCTAssertEqual(toolsBlocked?.items.first(where: { $0.id == "grab_text_ocr" })?.statusSuffix, "Permissions needed")
        XCTAssertEqual(toolsBlocked?.items.first(where: { $0.id == "ruler_color_picker" })?.statusSuffix, "Permissions needed")

        let grantedSections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: true,
            recentCount: 0,
            screenRecordingGranted: true
        )
        let appSectionGranted = grantedSections.first { $0.id == "app" }
        XCTAssertEqual(appSectionGranted?.items.first(where: { $0.id == "open_main_app" })?.statusSuffix, "Replay 60s · Ready")
        XCTAssertNil(appSectionGranted?.items.first(where: { $0.id == "open_permissions" }))
        let footerGranted = grantedSections.first { $0.id == "footer" }
        XCTAssertNotNil(footerGranted?.items.first(where: { $0.id == "open_permissions" }))
    }

    func testTccServiceNameMappingForAllPermissions() {
        let expected: [(MacPermissionKind, String)] = [
            (.screenRecording, "ScreenCapture"),
            (.accessibility, "Accessibility"),
            (.microphone, "Microphone"),
            (.camera, "Camera"),
            (.speechRecognition, "SpeechRecognition"),
        ]
        for (kind, serviceName) in expected {
            XCTAssertEqual(kind.tccServiceName, serviceName)
        }
    }

    func testRelaunchHelperArgumentsContainPidAndBundlePath() {
        let appURL = URL(fileURLWithPath: "/tmp/Test App With Spaces/FerroCapture.app")
        let args = MacPermissionsService.buildRelaunchHelperArguments(appURL: appURL, waitingForPid: 4242)
        XCTAssertEqual(args.count, 5)
        XCTAssertEqual(args[0], "-c")
        XCTAssertTrue(args[1].contains("/usr/bin/open -n \"$app\""))
        XCTAssertFalse(args[1].contains(appURL.path), "App path must be passed as positional arg, never shell-interpolated")
        XCTAssertEqual(args[2], "ferro-relaunch")
        XCTAssertEqual(args[3], "4242")
        XCTAssertEqual(args[4], appURL.path)
    }
}
