import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class CaptureMemoryPoolTests: XCTestCase {

    private func makeTestImage(width: Int, height: Int, r: CGFloat = 0.2, g: CGFloat = 0.4, b: CGFloat = 0.8) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func makeTempBaseDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-pool-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testDefaultBudgetConstants() {
        let budget = CaptureMemoryBudget.default
        XCTAssertEqual(budget.maxSingleCaptureBytes, 96 * 1024 * 1024)
        XCTAssertEqual(budget.maxWorkingSetBytes, 192 * 1024 * 1024)
        XCTAssertEqual(budget.maxReplayBufferBytes, 128 * 1024 * 1024)
        XCTAssertEqual(budget.orphanAgeSeconds, 3600)
    }

    func testInMemoryFastPathZeroSpillFilesAndReleasesBudget() throws {
        let baseDir = makeTempBaseDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let pool = CaptureMemoryPool(budget: .default, baseDirectory: baseDir)
        let img = try makeTestImage(width: 64, height: 64)
        let expectedBytes = img.bytesPerRow * img.height

        let buf = pool.store(img)
        XCTAssertFalse(buf.isSpilled)
        XCTAssertNil(buf.spillFileURL)
        XCTAssertEqual(pool.usedMemoryBytes, expectedBytes)
        XCTAssertEqual(pool.activeBufferCount, 1)

        let materialized = try XCTUnwrap(buf.materializeImage())
        XCTAssertEqual(materialized.width, 64)
        XCTAssertEqual(materialized.height, 64)

        // Zero spill files created in session directory on memory fast path
        let files = (try? FileManager.default.contentsOfDirectory(atPath: pool.sessionDirectory.path)) ?? []
        XCTAssertTrue(files.isEmpty)

        buf.release()
        XCTAssertEqual(pool.usedMemoryBytes, 0)
        XCTAssertEqual(pool.activeBufferCount, 0)
    }

    func testSingleCaptureExceedingBudgetSpillsToDiskAndDeletesOnRelease() throws {
        let baseDir = makeTempBaseDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let tightBudget = CaptureMemoryBudget(
            maxSingleCaptureBytes: 1024,
            maxWorkingSetBytes: 4096,
            maxReplayBufferBytes: 4096,
            orphanAgeSeconds: 3600
        )
        let pool = CaptureMemoryPool(budget: tightBudget, baseDirectory: baseDir)
        let img = try makeTestImage(width: 64, height: 64)

        let buf = pool.store(img)
        XCTAssertTrue(buf.isSpilled)
        XCTAssertEqual(pool.usedMemoryBytes, 0)
        let spillURL = try XCTUnwrap(buf.spillFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: spillURL.path))
        XCTAssertTrue(spillURL.path.hasPrefix(pool.sessionDirectory.path))

        let materialized = try XCTUnwrap(buf.materializeImage())
        XCTAssertEqual(materialized.width, 64)
        XCTAssertEqual(materialized.height, 64)

        buf.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: spillURL.path))
        XCTAssertEqual(pool.activeBufferCount, 0)
    }

    func testWorkingSetSpillAndMemoryPressureEviction() throws {
        let baseDir = makeTempBaseDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        // 32x32 RGBA = 4,096 bytes each. Allow 2 in RAM (8,192 bytes).
        let img1 = try makeTestImage(width: 32, height: 32, r: 1, g: 0, b: 0)
        let img2 = try makeTestImage(width: 32, height: 32, r: 0, g: 1, b: 0)
        let img3 = try makeTestImage(width: 32, height: 32, r: 0, g: 0, b: 1)
        let singleBytes = img1.bytesPerRow * img1.height

        let pool = CaptureMemoryPool(
            budget: CaptureMemoryBudget(
                maxSingleCaptureBytes: singleBytes,
                maxWorkingSetBytes: singleBytes * 2,
                maxReplayBufferBytes: 4096,
                orphanAgeSeconds: 3600
            ),
            baseDirectory: baseDir
        )

        let b1 = pool.store(img1)
        let b2 = pool.store(img2)
        let b3 = pool.store(img3)
        XCTAssertFalse(b1.isSpilled)
        XCTAssertFalse(b2.isSpilled)
        XCTAssertTrue(b3.isSpilled)
        XCTAssertEqual(pool.usedMemoryBytes, singleBytes * 2)

        pool.evictForMemoryPressure()
        XCTAssertTrue(b1.isSpilled)
        XCTAssertTrue(b2.isSpilled)
        XCTAssertEqual(pool.usedMemoryBytes, 0)

        XCTAssertEqual(b1.materializeImage()?.width, 32)
        XCTAssertEqual(b2.materializeImage()?.width, 32)
        XCTAssertEqual(b3.materializeImage()?.width, 32)

        let u1 = try XCTUnwrap(b1.spillFileURL)
        let u2 = try XCTUnwrap(b2.spillFileURL)
        let u3 = try XCTUnwrap(b3.spillFileURL)
        b1.release()
        b2.release()
        b3.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: u1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: u2.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: u3.path))
    }

    func testOrphanSweeperCleansDeadPidStaleDirsAndLegacyVaultTempFiles() throws {
        let baseDir = makeTempBaseDir()
        let vaultDir = makeTempBaseDir()
        defer {
            try? FileManager.default.removeItem(at: baseDir)
            try? FileManager.default.removeItem(at: vaultDir)
        }
        let fm = FileManager.default

        let deadDir = baseDir.appendingPathComponent("spill-999999-dead", isDirectory: true)
        let activeDir = baseDir.appendingPathComponent("spill-\(getpid())-live", isDirectory: true)
        let staleDir = baseDir.appendingPathComponent("spill-1-stale", isDirectory: true)
        try fm.createDirectory(at: deadDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: activeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: staleDir.path)

        let legacy1 = vaultDir.appendingPathComponent(".ferro-capture-abc.png")
        let legacy2 = vaultDir.appendingPathComponent(".ferro-region-def.png")
        let legacy3 = vaultDir.appendingPathComponent(".ferro-pipe-ghi.png")
        let realShot = vaultDir.appendingPathComponent("2026-12-30_12-00-00_region.png")
        for file in [legacy1, legacy2, legacy3, realShot] {
            try Data("png".utf8).write(to: file)
        }

        let report = CaptureMemoryPool.sweepOrphanedSpills(
            in: baseDir,
            legacyVaultDirectory: vaultDir,
            currentPid: getpid(),
            orphanAgeSeconds: 3600,
            now: Date()
        )
        XCTAssertEqual(report.removedSpillDirectories, 2)
        XCTAssertEqual(report.removedLegacyTempFiles, 3)

        XCTAssertFalse(fm.fileExists(atPath: deadDir.path))
        XCTAssertFalse(fm.fileExists(atPath: staleDir.path))
        XCTAssertTrue(fm.fileExists(atPath: activeDir.path))
        XCTAssertFalse(fm.fileExists(atPath: legacy1.path))
        XCTAssertFalse(fm.fileExists(atPath: legacy2.path))
        XCTAssertFalse(fm.fileExists(atPath: legacy3.path))
        XCTAssertTrue(fm.fileExists(atPath: realShot.path))
    }

    func testScrollStitchSessionSpillsAndCleansUpOnReset() throws {
        let baseDir = makeTempBaseDir()
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let pool = CaptureMemoryPool(
            budget: CaptureMemoryBudget(
                maxSingleCaptureBytes: 512,
                maxWorkingSetBytes: 1024,
                maxReplayBufferBytes: 1024,
                orphanAgeSeconds: 3600
            ),
            baseDirectory: baseDir
        )
        let session = ScrollStitchSession(
            options: StitchOptions(direction: .vertical, minOverlap: 4, maxStickyHeaderSize: 0, sampleStride: 16),
            memoryPool: pool
        )

        let f1 = try makeTestImage(width: 64, height: 48, r: 0.1, g: 0.2, b: 0.8)
        let f2 = try makeTestImage(width: 64, height: 48, r: 0.9, g: 0.3, b: 0.1)
        XCTAssertTrue(session.appendFrame(f1))
        XCTAssertTrue(session.appendFrame(f2))
        XCTAssertEqual(pool.usedMemoryBytes, 0)
        XCTAssertEqual(pool.activeBufferCount, 2)

        let result = try XCTUnwrap(session.finish())
        XCTAssertEqual(result.image.width, 64)
        XCTAssertGreaterThanOrEqual(result.image.height, 48)

        session.reset()
        XCTAssertEqual(pool.activeBufferCount, 0)
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: pool.sessionDirectory.path)) ?? []
        XCTAssertTrue(remaining.isEmpty)
    }

    func testCaptureDefaultsProcessorFinalizeImageEncodesWithoutTempFile() throws {
        let vaultDir = makeTempBaseDir()
        let poolDir = makeTempBaseDir()
        defer {
            try? FileManager.default.removeItem(at: vaultDir)
            try? FileManager.default.removeItem(at: poolDir)
        }
        let pool = CaptureMemoryPool(budget: .default, baseDirectory: poolDir)
        let src = try makeTestImage(width: 300, height: 150, r: 0.15, g: 0.25, b: 0.45)
        let fixedDate = Date(timeIntervalSince1970: 1_798_560_000)

        let finalized = try CaptureDefaultsProcessor.finalizeImage(
            src,
            targetDirectory: vaultDir,
            filenameTemplate: "{date}_{time}_{app}.{ext}",
            appSlug: "region",
            formatLabel: "JPEG",
            retinaScaleLabel: "1×",
            sourceBackingScale: 2.0,
            date: fixedDate,
            memoryPool: pool
        )

        XCTAssertEqual(finalized.width, 150)
        XCTAssertEqual(finalized.height, 75)
        XCTAssertEqual(finalized.fileExtension, "jpg")
        XCTAssertFalse(finalized.data.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalized.finalURL.path))
        XCTAssertEqual(pool.usedMemoryBytes, 0)
        XCTAssertEqual(pool.activeBufferCount, 0)
    }
}
