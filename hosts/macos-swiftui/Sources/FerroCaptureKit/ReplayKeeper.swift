import Foundation
import Observation

/// Keeps the last moments of the screen in memory, and can stop and forget them.
public protocol ReplaySource: Sendable {
    func startKeeping(_ window: RollingReplayWindow, showCursor: Bool) async throws
    func stopKeeping() async
    func forget()
}

/// Knows if the last moments of the screen are really being kept.
@MainActor
@Observable
public final class ReplayKeeper {
    public private(set) var isOn = false
    /// The chosen length. It says nothing about whether replay is on.
    public private(set) var window: RollingReplayWindow
    @ObservationIgnored private let source: any ReplaySource

    public init(source: any ReplaySource, window: RollingReplayWindow = .sec60) {
        self.source = source
        self.window = window
    }

    /// The length that is being kept, or 0 when replay is off.
    public var seconds: Int { isOn ? window.rawValue : 0 }

    public func prefer(_ window: RollingReplayWindow) { self.window = window }

    public func turnOn(_ window: RollingReplayWindow, showCursor: Bool) async throws {
        self.window = window
        do {
            try await source.startKeeping(window, showCursor: showCursor)
            isOn = true
        } catch {
            isOn = false
            throw error
        }
    }

    /// Stops, and forgets what was kept.
    public func turnOff() async {
        isOn = false
        await source.stopKeeping()
        source.forget()
    }

    /// A recording uses the screen stream itself, so replay has to start again afterwards.
    public func recordingEnded(showCursor: Bool) async {
        guard isOn else { return }
        try? await turnOn(window, showCursor: showCursor)
    }

    /// macOS ended the stream, for example because the person stopped sharing the screen.
    public func sourceStopped() { isOn = false }
}
