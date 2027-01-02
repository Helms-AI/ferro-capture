import XCTest
@testable import FerroCaptureKit

/// A preview runs beside the normal app, so the two must never share files or saved sign-ins.
final class BuildIdentityTests: XCTestCase {
    private let preview = "ai.helms.ferrocapture.preview.scan"

    func testNormalAppKeepsItsFolderAndSecrets() {
        XCTAssertTrue(StorageProviderCatalog.defaultStateDirectory(dataFolder: "FerroCapture").path.hasSuffix("/Pictures/FerroCapture"))
        XCTAssertEqual(KeychainSecretStore.service(bundleID: "ai.helms.ferrocapture", isPreview: false), "ai.helms.ferro-capture.oauth")
        XCTAssertEqual(KeychainSecretStore().service, "ai.helms.ferro-capture.oauth")
    }

    func testPreviewGetsItsOwnFolderAndSecrets() {
        XCTAssertTrue(StorageProviderCatalog.defaultStateDirectory(dataFolder: preview).path.hasSuffix("/Pictures/\(preview)"))
        XCTAssertTrue(StorageProviderCatalog.icloudDriveDirectory(dataFolder: preview).path.hasSuffix("/\(preview)"))
        XCTAssertEqual(KeychainSecretStore.service(bundleID: preview, isPreview: true), "\(preview).oauth")
    }

    func testAppAndCommandLineOfOneBuildFindEachOther() {
        XCTAssertEqual(ReplaySaveIpcContract.notificationName.rawValue, "\(BuildIdentity.bundleID).saveReplay")
        XCTAssertEqual(CaptureMemoryPool.defaultBaseDirectory.lastPathComponent, BuildIdentity.bundleID)
    }
}
