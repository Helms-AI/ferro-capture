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
}
