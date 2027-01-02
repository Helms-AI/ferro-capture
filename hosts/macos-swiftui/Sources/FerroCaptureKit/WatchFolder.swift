import Foundation
import os

public enum WatchFolderProblem: Error, Equatable, Sendable {
    case missing
    case isVault

    public var message: String {
        switch self {
        case .missing: return "That folder does not exist. Choose another one."
        case .isVault: return "That is the vault itself. Choose another folder."
        }
    }
}

/// Collects pictures from one folder while it is on. The pictures stay where they are.
public final class WatchFolder: @unchecked Sendable {
    /// A program may still be writing a file that changed less than a second ago.
    private static let settleSeconds: TimeInterval = 1

    private let vault: LocalVaultStore
    private let eventBus: CaptureEventBus?
    private let stateDirectory: URL
    private let ocrProvider: (@Sendable (URL) throws -> String)?
    private let queue = DispatchQueue(label: "ai.helms.ferrocapture.watch-folder", qos: .utility)
    private let source = OSAllocatedUnfairLock<(any DispatchSourceFileSystemObject)?>(uncheckedState: nil)

    public init(
        vault: LocalVaultStore, eventBus: CaptureEventBus? = nil, stateDirectory: URL,
        ocrProvider: (@Sendable (URL) throws -> String)? = nil
    ) {
        self.vault = vault
        self.eventBus = eventBus
        self.stateDirectory = stateDirectory
        self.ocrProvider = ocrProvider
    }

    deinit { turnOff() }

    public var isOn: Bool { source.withLockUnchecked { $0 != nil } }

    /// Adds the pictures that are in the folder now, and then each new one.
    /// - Parameters:
    ///   - onStopped: Called when the folder is moved or deleted.
    ///   - onReport: Called after each scan that changed something.
    public func turnOn(
        _ config: WatchFolderConfig,
        onStopped: (@Sendable () -> Void)? = nil,
        onReport: @escaping @Sendable (WatchIngestReport) -> Void
    ) throws {
        turnOff()
        let folder = try check(config)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { throw WatchFolderProblem.missing }
        let ingestor = makeIngestor(config)
        let events = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: queue)
        events.setCancelHandler { close(descriptor) }
        events.setEventHandler { [weak self, weak events] in
            guard let self, let events, !events.isCancelled else { return }
            guard events.data.isDisjoint(with: [.delete, .rename]) else {
                turnOff()
                onStopped?()
                return
            }
            scan(ingestor, for: events, onReport: onReport)
        }
        source.withLockUnchecked { $0 = events }
        events.resume()
        queue.async { [weak self, weak events] in
            guard let self, let events else { return }
            scan(ingestor, for: events, onReport: onReport)
        }
    }

    public func turnOff() {
        source.withLockUnchecked { current in
            current?.cancel()
            current = nil
        }
    }

    /// Adds the pictures that are in the folder now, without watching it.
    public func addOnce(_ config: WatchFolderConfig) async throws -> WatchIngestReport {
        _ = try check(config)
        let ingestor = makeIngestor(config)
        return await withCheckedContinuation { done in queue.async { done.resume(returning: ingestor.scanOnce()) } }
    }

    private func scan(
        _ ingestor: WatchFolderIngestor, for events: any DispatchSourceFileSystemObject,
        onReport: @escaping @Sendable (WatchIngestReport) -> Void
    ) {
        guard !events.isCancelled else { return }
        let report = ingestor.scanOnce(settledFor: Self.settleSeconds)
        if !report.ingestedEntryIds.isEmpty || !report.failedFiles.isEmpty { onReport(report) }
        guard report.waitingCount > 0 else { return }
        queue.asyncAfter(deadline: .now() + Self.settleSeconds) { [weak self, weak events] in
            guard let self, let events else { return }
            scan(ingestor, for: events, onReport: onReport)
        }
    }

    private func check(_ config: WatchFolderConfig) throws -> URL {
        let folder = URL(fileURLWithPath: config.folderPath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        var isFolder: ObjCBool = false
        guard !config.folderPath.isEmpty, FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder),
              isFolder.boolValue else { throw WatchFolderProblem.missing }
        guard folder.path != vault.rootDirectory.resolvingSymlinksInPath().standardizedFileURL.path else { throw WatchFolderProblem.isVault }
        return folder
    }

    private func makeIngestor(_ config: WatchFolderConfig) -> WatchFolderIngestor {
        WatchFolderIngestor(config: config, vault: vault, eventBus: eventBus, stateDirectory: stateDirectory, ocrProvider: ocrProvider)
    }

    private static func fileURL(in stateDirectory: URL) -> URL { stateDirectory.appendingPathComponent("watch-folder.json") }

    public static func load(from stateDirectory: URL) -> WatchFolderConfig? {
        (try? Data(contentsOf: fileURL(in: stateDirectory))).flatMap { try? JSONDecoder().decode(WatchFolderConfig.self, from: $0) }
    }

    public static func save(_ config: WatchFolderConfig, to stateDirectory: URL) throws {
        try JSONEncoder().encode(config).write(to: fileURL(in: stateDirectory), options: .atomic)
    }
}
