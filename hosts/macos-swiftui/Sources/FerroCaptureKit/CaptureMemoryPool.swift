import CoreGraphics
import Darwin
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

// MARK: - Memory Budget & Sweep Report Contracts

public struct CaptureMemoryBudget: Sendable, Equatable {
    /// Maximum raw RGBA size for a single in-memory still capture (`96 MB`).
    public let maxSingleCaptureBytes: Int
    /// Maximum aggregate raw RGBA bytes held in memory across active captures and stitch frames (`192 MB`).
    public let maxWorkingSetBytes: Int
    /// Maximum compressed bytes held in the rolling replay ring buffer (`128 MB`).
    public let maxReplayBufferBytes: Int
    /// Maximum age for stale spill directories before startup sweep removes them (`1 hour`).
    public let orphanAgeSeconds: TimeInterval

    public static let `default` = CaptureMemoryBudget(
        maxSingleCaptureBytes: 96 * 1024 * 1024,
        maxWorkingSetBytes: 192 * 1024 * 1024,
        maxReplayBufferBytes: 128 * 1024 * 1024,
        orphanAgeSeconds: 3600
    )

    public init(
        maxSingleCaptureBytes: Int,
        maxWorkingSetBytes: Int,
        maxReplayBufferBytes: Int,
        orphanAgeSeconds: TimeInterval = 3600
    ) {
        self.maxSingleCaptureBytes = max(0, maxSingleCaptureBytes)
        self.maxWorkingSetBytes = max(0, maxWorkingSetBytes)
        self.maxReplayBufferBytes = max(0, maxReplayBufferBytes)
        self.orphanAgeSeconds = max(0, orphanAgeSeconds)
    }
}

public struct OrphanSweepReport: Sendable, Equatable {
    public let removedSpillDirectories: Int
    public let removedLegacyTempFiles: Int

    public init(removedSpillDirectories: Int, removedLegacyTempFiles: Int) {
        self.removedSpillDirectories = removedSpillDirectories
        self.removedLegacyTempFiles = removedLegacyTempFiles
    }
}

public struct MemoryPressurePurgeReport: Sendable, Equatable {
    public let evictedBufferCount: Int
    public let clearedDirectImageCount: Int
    public let releasedTrackedBytes: Int
    public let residentBytesBefore: UInt64
    public let residentBytesAfter: UInt64
    public let timestampISO: String

    public init(
        evictedBufferCount: Int,
        clearedDirectImageCount: Int,
        releasedTrackedBytes: Int,
        residentBytesBefore: UInt64,
        residentBytesAfter: UInt64,
        timestampISO: String
    ) {
        self.evictedBufferCount = evictedBufferCount
        self.clearedDirectImageCount = clearedDirectImageCount
        self.releasedTrackedBytes = releasedTrackedBytes
        self.residentBytesBefore = residentBytesBefore
        self.residentBytesAfter = residentBytesAfter
        self.timestampISO = timestampISO
    }
}

/// Reports live resident footprint (`phys_footprint`) and purges idle caches when returning to tray mode.
public enum TrayMemoryPurger {
    public static func currentResidentBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return info.phys_footprint
    }

    @discardableResult
    public static func purge(pool: CaptureMemoryPool = .shared) -> MemoryPressurePurgeReport {
        pool.purgeForTrayIdle()
    }
}

// MARK: - RAII Spill File Handle

public final class SpillFileHandle: @unchecked Sendable {
    public let url: URL
    private let lock = OSAllocatedUnfairLock(initialState: false)

    public init(url: URL) {
        self.url = url
    }

    public func cleanup() {
        let shouldRemove = lock.withLock { cleaned -> Bool in
            guard !cleaned else { return false }
            cleaned = true
            return true
        }
        guard shouldRemove else { return }
        try? FileManager.default.removeItem(at: url)
    }

    deinit {
        cleanup()
    }
}

// MARK: - Spillable Image Buffer

public final class SpillableImageBuffer: @unchecked Sendable {
    private enum Backing {
        case memory(CGImage, estimatedBytes: Int)
        case spilled(SpillFileHandle, width: Int, height: Int)
        case released
    }

    private struct State {
        var backing: Backing
    }

    public let id: UUID
    public let width: Int
    public let height: Int
    public let estimatedRawBytes: Int

    private weak var pool: CaptureMemoryPool?
    private let stateLock: OSAllocatedUnfairLock<State>

    fileprivate init(
        id: UUID = UUID(),
        image: CGImage,
        estimatedRawBytes: Int,
        pool: CaptureMemoryPool
    ) {
        self.id = id
        self.width = image.width
        self.height = image.height
        self.estimatedRawBytes = estimatedRawBytes
        self.pool = pool
        self.stateLock = OSAllocatedUnfairLock(
            initialState: State(backing: .memory(image, estimatedBytes: estimatedRawBytes))
        )
    }

    fileprivate init(
        id: UUID = UUID(),
        spillHandle: SpillFileHandle,
        width: Int,
        height: Int,
        estimatedRawBytes: Int,
        pool: CaptureMemoryPool
    ) {
        self.id = id
        self.width = width
        self.height = height
        self.estimatedRawBytes = estimatedRawBytes
        self.pool = pool
        self.stateLock = OSAllocatedUnfairLock(
            initialState: State(backing: .spilled(spillHandle, width: width, height: height))
        )
    }

    public var isSpilled: Bool {
        stateLock.withLock { state in
            if case .spilled = state.backing { return true }
            return false
        }
    }

    public var isReleased: Bool {
        stateLock.withLock { state in
            if case .released = state.backing { return true }
            return false
        }
    }

    public var spillFileURL: URL? {
        stateLock.withLock { state in
            if case .spilled(let handle, _, _) = state.backing { return handle.url }
            return nil
        }
    }

    public func materializeImage() -> CGImage? {
        enum Snapshot {
            case image(CGImage)
            case file(URL)
            case none
        }
        let snap = stateLock.withLock { state -> Snapshot in
            switch state.backing {
            case .memory(let cg, _): return .image(cg)
            case .spilled(let handle, _, _): return .file(handle.url)
            case .released: return .none
            }
        }
        switch snap {
        case .image(let cg):
            return cg
        case .file(let url):
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        case .none:
            return nil
        }
    }

    @discardableResult
    public func spillToDisk() -> Bool {
        guard let pool else { return false }
        let memSnapshot: (CGImage, Int)? = stateLock.withLock { state in
            if case .memory(let cg, let bytes) = state.backing {
                return (cg, bytes)
            }
            return nil
        }
        guard let (cg, bytes) = memSnapshot else {
            return isSpilled
        }
        guard let handle = pool.writeSpillFile(for: cg) else {
            return false
        }
        let transitioned = stateLock.withLock { state -> Bool in
            if case .memory = state.backing {
                state.backing = .spilled(handle, width: width, height: height)
                return true
            }
            return false
        }
        if transitioned {
            pool.didReleaseMemory(bytes: bytes)
            return true
        } else {
            handle.cleanup()
            return false
        }
    }

    public func release() {
        let oldBacking = stateLock.withLock { state -> Backing in
            let prev = state.backing
            state.backing = .released
            return prev
        }
        switch oldBacking {
        case .memory(_, let bytes):
            pool?.didReleaseMemory(bytes: bytes)
            pool?.unregister(id: id)
        case .spilled(let handle, _, _):
            handle.cleanup()
            pool?.unregister(id: id)
        case .released:
            break
        }
    }

    deinit {
        release()
    }
}

// MARK: - Bounded Capture Memory Pool with Automatic Spill & 3-Layer Cleanup

public final class CaptureMemoryPool: @unchecked Sendable {
    public static let shared = CaptureMemoryPool()

    public static var defaultBaseDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ai.helms.ferrocapture", isDirectory: true)
    }

    private struct WeakBufferBox {
        weak var buffer: SpillableImageBuffer?
    }

    private struct State {
        var usedMemoryBytes: Int = 0
        var buffers: [UUID: WeakBufferBox] = [:]
        var directImages: [String: CGImage] = [:]
        var directImageOrder: [String] = []
        var isUnderPressure: Bool = false
        var pressureSource: (any DispatchSourceMemoryPressure)?
        var pressureHandler: (@Sendable () -> Void)?
        var didCreateSessionDir: Bool = false
    }

    private static let maxDirectImages = 8

    public let budget: CaptureMemoryBudget
    public let baseDirectory: URL
    public let sessionDirectory: URL

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let pressureQueue = DispatchQueue(label: "ai.helms.ferrocapture.memory-pressure", qos: .utility)

    public init(
        budget: CaptureMemoryBudget = .default,
        baseDirectory: URL? = nil
    ) {
        let resolvedBase = baseDirectory ?? Self.defaultBaseDirectory
        self.budget = budget
        self.baseDirectory = resolvedBase
        self.sessionDirectory = resolvedBase.appendingPathComponent(
            "spill-\(getpid())-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
    }

    public var usedMemoryBytes: Int {
        lock.withLock { $0.usedMemoryBytes }
    }

    public var activeBufferCount: Int {
        lock.withLock { state in
            state.buffers = state.buffers.filter { $0.value.buffer != nil }
            return state.buffers.count
        }
    }

    public var directImageCount: Int {
        lock.withLock { $0.directImages.count }
    }

    /// Zero-copy handoff slot storing a `CGImage` reference directly in memory (zero PNG encode/decode).
    public func storeDirectImage(_ image: CGImage, key: String) {
        lock.withLock { state in
            state.directImages[key] = image
            state.directImageOrder.removeAll { $0 == key }
            state.directImageOrder.append(key)
            while state.directImageOrder.count > Self.maxDirectImages {
                let oldest = state.directImageOrder.removeFirst()
                state.directImages.removeValue(forKey: oldest)
            }
        }
    }

    public func fetchDirectImage(key: String) -> CGImage? {
        lock.withLock { $0.directImages[key] }
    }

    public func removeDirectImage(key: String) {
        lock.withLock { state in
            state.directImages.removeValue(forKey: key)
            state.directImageOrder.removeAll { $0 == key }
        }
    }

    /// Spills live in-memory buffers to disk, clears zero-copy direct images, and releases allocator pages.
    @discardableResult
    public func purgeForTrayIdle() -> MemoryPressurePurgeReport {
        let before = TrayMemoryPurger.currentResidentBytes()
        let (liveBuffers, trackedBefore, clearedDirect, callback) = lock.withLock { state -> ([SpillableImageBuffer], Int, Int, (@Sendable () -> Void)?) in
            let alive = state.buffers.values.compactMap(\.buffer)
            state.buffers = state.buffers.filter { $0.value.buffer != nil }
            let directCount = state.directImages.count
            state.directImages.removeAll()
            state.directImageOrder.removeAll()
            return (alive, state.usedMemoryBytes, directCount, state.pressureHandler)
        }
        var evicted = 0
        for buffer in liveBuffers where !buffer.isSpilled {
            if buffer.spillToDisk() {
                evicted += 1
            }
        }
        callback?()
        _ = malloc_zone_pressure_relief(nil, 0)
        let after = TrayMemoryPurger.currentResidentBytes()
        let trackedAfter = usedMemoryBytes
        return MemoryPressurePurgeReport(
            evictedBufferCount: evicted,
            clearedDirectImageCount: clearedDirect,
            releasedTrackedBytes: max(0, trackedBefore - trackedAfter),
            residentBytesBefore: before,
            residentBytesAfter: after,
            timestampISO: ISO8601DateFormatter().string(from: Date())
        )
    }

    public func store(_ image: CGImage) -> SpillableImageBuffer {
        let estimated = max(0, image.bytesPerRow * image.height)
        let shouldKeepInMemory = lock.withLock { state -> Bool in
            guard !state.isUnderPressure else { return false }
            guard estimated <= budget.maxSingleCaptureBytes else { return false }
            guard state.usedMemoryBytes + estimated <= budget.maxWorkingSetBytes else { return false }
            state.usedMemoryBytes += estimated
            return true
        }

        if shouldKeepInMemory {
            let buffer = SpillableImageBuffer(image: image, estimatedRawBytes: estimated, pool: self)
            lock.withLock { state in
                state.buffers[buffer.id] = WeakBufferBox(buffer: buffer)
            }
            return buffer
        }

        if let handle = writeSpillFile(for: image) {
            let buffer = SpillableImageBuffer(
                spillHandle: handle,
                width: image.width,
                height: image.height,
                estimatedRawBytes: estimated,
                pool: self
            )
            lock.withLock { state in
                state.buffers[buffer.id] = WeakBufferBox(buffer: buffer)
            }
            return buffer
        }

        // Fallback to RAM only if disk spill failed (never drop a user capture).
        let buffer = SpillableImageBuffer(image: image, estimatedRawBytes: estimated, pool: self)
        lock.withLock { state in
            state.usedMemoryBytes += estimated
            state.buffers[buffer.id] = WeakBufferBox(buffer: buffer)
        }
        return buffer
    }

    public func evictForMemoryPressure() {
        let (liveBuffers, callback) = lock.withLock { state -> ([SpillableImageBuffer], (@Sendable () -> Void)?) in
            let alive = state.buffers.values.compactMap(\.buffer)
            state.buffers = state.buffers.filter { $0.value.buffer != nil }
            return (alive, state.pressureHandler)
        }
        for buffer in liveBuffers {
            _ = buffer.spillToDisk()
        }
        callback?()
    }

    public func installMemoryPressureMonitor(onPressure: (@Sendable () -> Void)? = nil) {
        let shouldInstall = lock.withLock { state -> Bool in
            state.pressureHandler = onPressure
            guard state.pressureSource == nil else { return false }
            return true
        }
        guard shouldInstall else { return }

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: pressureQueue
        )
        source.setEventHandler { [weak self] in
            self?.lock.withLock { $0.isUnderPressure = true }
            self?.evictForMemoryPressure()
        }
        lock.withLock { state in
            state.pressureSource = source
        }
        source.resume()
    }

    public func cleanupCurrentSession() {
        let (liveBuffers, pressureSource) = lock.withLock { state -> ([SpillableImageBuffer], (any DispatchSourceMemoryPressure)?) in
            let alive = state.buffers.values.compactMap(\.buffer)
            state.buffers.removeAll()
            state.directImages.removeAll()
            state.directImageOrder.removeAll()
            let src = state.pressureSource
            state.pressureSource = nil
            state.pressureHandler = nil
            state.didCreateSessionDir = false
            return (alive, src)
        }
        pressureSource?.cancel()
        for buffer in liveBuffers {
            buffer.release()
        }
        try? FileManager.default.removeItem(at: sessionDirectory)
    }

    fileprivate func didReleaseMemory(bytes: Int) {
        lock.withLock { state in
            state.usedMemoryBytes = max(0, state.usedMemoryBytes - bytes)
            if state.isUnderPressure && state.usedMemoryBytes == 0 {
                state.isUnderPressure = false
            }
        }
    }

    fileprivate func unregister(id: UUID) {
        lock.withLock { state in
            _ = state.buffers.removeValue(forKey: id)
        }
    }

    fileprivate func writeSpillFile(for image: CGImage) -> SpillFileHandle? {
        let fm = FileManager.default
        let dirReady = lock.withLock { state -> Bool in
            if state.didCreateSessionDir { return true }
            return false
        }
        if !dirReady {
            do {
                try fm.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
                lock.withLock { $0.didCreateSessionDir = true }
            } catch {
                return nil
            }
        } else if !fm.fileExists(atPath: sessionDirectory.path) {
            do {
                try fm.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
            } catch {
                return nil
            }
        }

        let fileURL = sessionDirectory.appendingPathComponent("frame-\(UUID().uuidString).png")
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        do {
            try (data as Data).write(to: fileURL, options: .atomic)
            return SpillFileHandle(url: fileURL)
        } catch {
            return nil
        }
    }

    /// Sweeps dead-PID or stale `spill-<pid>-*` directories plus legacy `.ferro-*.png` dotfiles in the Vault.
    @discardableResult
    public static func sweepOrphanedSpills(
        in baseDirectory: URL = defaultBaseDirectory,
        legacyVaultDirectory: URL? = nil,
        currentPid: Int32 = getpid(),
        orphanAgeSeconds: TimeInterval = CaptureMemoryBudget.default.orphanAgeSeconds,
        now: Date = Date()
    ) -> OrphanSweepReport {
        let fm = FileManager.default
        var removedDirs = 0
        var removedFiles = 0

        if let entries = try? fm.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in entries {
                let name = url.lastPathComponent
                guard name.hasPrefix("spill-") else { continue }
                let parts = name.split(separator: "-", maxSplits: 2)
                guard parts.count >= 2, let pid = Int32(parts[1]) else { continue }
                guard pid != currentPid else { continue }

                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                guard values?.isDirectory == true else { continue }
                let modDate = values?.contentModificationDate ?? .distantPast
                let isStale = now.timeIntervalSince(modDate) >= orphanAgeSeconds

                let isDead: Bool
                if pid <= 0 {
                    isDead = true
                } else {
                    errno = 0
                    let rc = kill(pid, 0)
                    isDead = (rc == -1 && errno == ESRCH)
                }

                if isDead || isStale {
                    if (try? fm.removeItem(at: url)) != nil {
                        removedDirs += 1
                    }
                }
            }
        }

        if let vaultDir = legacyVaultDirectory,
           let items = try? fm.contentsOfDirectory(at: vaultDir, includingPropertiesForKeys: nil, options: []) {
            for url in items {
                let name = url.lastPathComponent
                guard name.hasSuffix(".png") else { continue }
                if name.hasPrefix(".ferro-capture-") ||
                    name.hasPrefix(".ferro-region-") ||
                    name.hasPrefix(".ferro-pipe-") {
                    if (try? fm.removeItem(at: url)) != nil {
                        removedFiles += 1
                    }
                }
            }
        }

        return OrphanSweepReport(
            removedSpillDirectories: removedDirs,
            removedLegacyTempFiles: removedFiles
        )
    }
}
