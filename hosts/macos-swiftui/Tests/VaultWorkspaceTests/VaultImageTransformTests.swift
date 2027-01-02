import FerroCaptureKit
import Foundation
import XCTest
@testable import FerroCapture

final class VaultImageTransformTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var library: URL { root.appendingPathComponent("Library", isDirectory: true) }
    private var source: URL { root.appendingPathComponent("Imported.jpg") }
    private let frame = BeautifierConfig(padding: 16, cornerRadius: 0, windowChrome: false, dropShadow: 0)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func fixture() throws -> Data {
        let sourceImage = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 900, height: 220, hex: "#ffffff"))
        let text = VectorAnnotation(kind: .text, x: 0.05, y: 0.22, width: 0.85, height: 0.35, text: "person@example.org")
        let image = try XCTUnwrap(ImageStudioRenderer.render(
            source: sourceImage, annotations: [text],
            config: BeautifierConfig(padding: 0, cornerRadius: 0, windowChrome: false, dropShadow: 0)
        ))
        let bytes = try XCTUnwrap(ImageStudioRenderer.encode(image, format: .jpeg))
        try bytes.write(to: source)
        return bytes
    }

    func testFrameProducesUniquePngFilesWithoutChangingLinkedOriginalOrCatalog() throws {
        let store = try LocalVaultStore(rootDirectory: library)
        let bytes = try fixture()
        let entry = try store.recordEntry(fileName: source.lastPathComponent, filePath: source.path, mediaType: .image,
                                          width: 900, height: 220, byteCount: bytes.count, appName: "Imported",
                                          ocrText: "person@example.org", isLinked: true)
        let first = try VaultImageTransform.render(source: source, in: store, frame: frame)
        let next = try VaultImageTransform.render(source: source, in: store, frame: frame)
        XCTAssertNotEqual(first.finalURL, next.finalURL)
        XCTAssertEqual(first.finalURL.deletingLastPathComponent().path, library.path)
        XCTAssertEqual(first.finalURL.pathExtension, "png")
        XCTAssertEqual(first.fileExtension, "png")
        XCTAssertEqual(first.data.prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertEqual(first.width, 932)
        XCTAssertEqual(first.height, 252)
        XCTAssertEqual(try Data(contentsOf: first.finalURL), first.data)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(store.allEntries(), [entry])
    }

    func testRedactionRemovesDetectedTextOnTheCopyOnly() throws {
        let store = try LocalVaultStore(rootDirectory: library)
        let original = try fixture()
        XCTAssertFalse(try CaptureEngine.detectPiiRegions(inImageURL: source).isEmpty)
        let copy = try VaultImageTransform.render(source: source, in: store, frame: nil)
        XCTAssertEqual(copy.finalURL.deletingLastPathComponent().path, library.path)
        XCTAssertEqual(copy.width, 900)
        XCTAssertEqual(copy.height, 220)
        XCTAssertTrue(try CaptureEngine.detectPiiRegions(inImageURL: copy.finalURL).isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertTrue(store.allEntries().isEmpty)
    }

    func testDecodeFailureCannotFallBackToOriginal() throws {
        let store = try LocalVaultStore(rootDirectory: library)
        let broken = Data("unreadable".utf8)
        try broken.write(to: source)
        XCTAssertThrowsError(try VaultImageTransform.render(source: source, in: store, frame: nil))
        XCTAssertThrowsError(try VaultImageTransform.render(source: source, in: store, frame: frame))
        XCTAssertEqual(try Data(contentsOf: source), broken)
        XCTAssertTrue(store.allEntries().isEmpty)
    }

    func testUnavailableDestinationPropagatesWriteFailure() throws {
        let original = try fixture()
        let alias = root.appendingPathComponent("Mount")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: library)
        let store = try LocalVaultStore(rootDirectory: alias)
        try FileManager.default.removeItem(at: alias)
        let blocker = Data("unavailable".utf8)
        try blocker.write(to: alias)
        XCTAssertThrowsError(try VaultImageTransform.render(source: source, in: store, frame: frame))
        XCTAssertEqual(try Data(contentsOf: alias), blocker)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
}
