import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import os
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - Cursor Telemetry & Auto-Zoom Keyframe Generator

public struct CursorSample: Codable, Sendable, Equatable {
    public let timestampSec: Double
    public let normX: Double
    public let normY: Double
    public let isClick: Bool

    public init(timestampSec: Double, normX: Double, normY: Double, isClick: Bool) {
        self.timestampSec = timestampSec
        self.normX = normX
        self.normY = normY
        self.isClick = isClick
    }
}

public struct AutoZoomKeyframe: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let startSec: Double
    public let durationSec: Double
    public let zoomFactor: Double
    public let focusX: Double
    public let focusY: Double

    public init(
        id: String = UUID().uuidString,
        startSec: Double,
        durationSec: Double = 2.0,
        zoomFactor: Double = 1.6,
        focusX: Double,
        focusY: Double
    ) {
        self.id = id
        self.startSec = startSec
        self.durationSec = durationSec
        self.zoomFactor = zoomFactor
        self.focusX = min(1, max(0, focusX))
        self.focusY = min(1, max(0, focusY))
    }

    public static func clamped(
        id: String = UUID().uuidString,
        startSec: Double = 0,
        durationSec: Double = 2.0,
        focusX: Double,
        focusY: Double,
        scale: Double
    ) -> AutoZoomKeyframe {
        AutoZoomKeyframe(
            id: id,
            startSec: max(0, startSec),
            durationSec: max(0.1, durationSec),
            zoomFactor: min(4.0, max(1.0, scale)),
            focusX: min(1.0, max(0.0, focusX)),
            focusY: min(1.0, max(0.0, focusY))
        )
    }

    public func clamped(focusX: Double? = nil, focusY: Double? = nil, scale: Double? = nil) -> AutoZoomKeyframe {
        AutoZoomKeyframe.clamped(
            id: id,
            startSec: startSec,
            durationSec: durationSec,
            focusX: focusX ?? self.focusX,
            focusY: focusY ?? self.focusY,
            scale: scale ?? self.zoomFactor
        )
    }
}

public final class CursorTelemetryLog: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var samples: [CursorSample] = []

    public init() {}

    public func record(_ sample: CursorSample) {
        lock.withLock { samples.append(sample) }
    }

    public func recordClick(timestampSec: Double, normX: Double, normY: Double) {
        record(CursorSample(timestampSec: timestampSec, normX: normX, normY: normY, isClick: true))
    }

    public func allSamples() -> [CursorSample] {
        lock.withLock { samples }
    }

    public func count() -> Int {
        lock.withLock { samples.count }
    }

    public func clear() {
        lock.withLock { samples.removeAll(keepingCapacity: false) }
    }

    /// Generates smoothed, non-overlapping Auto-Zoom keyframes centered on clicks.
    public func generateAutoZoomKeyframes(
        minSpacingSec: Double = 2.5,
        zoomFactor: Double = 1.6
    ) -> [AutoZoomKeyframe] {
        generateAutoZoomKeyframes(
            minSpacingSec: minSpacingSec,
            zoomFactor: zoomFactor,
            defaultDurationSec: 2.0,
            clipDurationSec: nil
        )
    }

    /// Generates chronologically sorted, debounced Auto-Zoom keyframes clamped to an optional clip duration.
    public func generateAutoZoomKeyframes(
        minSpacingSec: Double,
        zoomFactor: Double,
        defaultDurationSec: Double,
        clipDurationSec: Double?
    ) -> [AutoZoomKeyframe] {
        let clicks = lock.withLock {
            samples.filter(\.isClick).sorted { $0.timestampSec < $1.timestampSec }
        }
        let clampedZoom = min(4.0, max(1.05, zoomFactor))
        let baseDuration = max(0.25, defaultDurationSec)
        var out: [AutoZoomKeyframe] = []
        var lastClickTime: Double = -.infinity

        for sample in clicks {
            guard sample.timestampSec - lastClickTime >= minSpacingSec else { continue }
            let start = max(0, sample.timestampSec - 0.15)
            var duration = baseDuration
            if let clipDurationSec {
                if start >= clipDurationSec { continue }
                duration = min(duration, clipDurationSec - start)
                if duration < 0.1 { continue }
            }
            out.append(AutoZoomKeyframe(
                startSec: start,
                durationSec: duration,
                zoomFactor: clampedZoom,
                focusX: sample.normX,
                focusY: sample.normY
            ))
            lastClickTime = sample.timestampSec
        }
        return out
    }
}

// MARK: - Passive Global Cursor & Keystroke Telemetry Recorder

public enum CursorEventKind: String, Codable, Sendable {
    case move
    case click
    case keystroke
}

public struct CursorEvent: Codable, Sendable, Equatable {
    public let kind: CursorEventKind
    public let timestampSec: Double
    public let normX: Double
    public let normY: Double
    /// Optional Cocoa AppKit screen-space X coordinate (bottom-left origin, matches `NSEvent.mouseLocation`).
    public let screenX: Double?
    /// Optional Cocoa AppKit screen-space Y coordinate (bottom-left origin, matches `NSEvent.mouseLocation`).
    public let screenY: Double?
    public let keyLabel: String?
    public let modifiers: [String]

    public var cocoaScreenPoint: CGPoint? {
        guard let screenX, let screenY else { return nil }
        return CGPoint(x: screenX, y: screenY)
    }

    public init(
        kind: CursorEventKind,
        timestampSec: Double,
        normX: Double,
        normY: Double,
        screenX: Double? = nil,
        screenY: Double? = nil,
        keyLabel: String? = nil,
        modifiers: [String] = []
    ) {
        self.kind = kind
        self.timestampSec = max(0, timestampSec)
        self.normX = min(1, max(0, normX))
        self.normY = min(1, max(0, normY))
        self.screenX = screenX
        self.screenY = screenY
        self.keyLabel = keyLabel
        self.modifiers = modifiers
    }
}

/// Thread-safe passive `NSEvent` global monitor for mouse moves, clicks, and keystrokes.
/// Safely guarded so headless CLI runs (without an `NSApplication` runloop) never crash or stall.
public final class CursorTelemetryRecorder: @unchecked Sendable {
    private struct State {
        var running: Bool = false
        var referenceDate: Date?
        var events: [CursorEvent] = []
        var lastMoveSec: Double = -.infinity
        var eventHandler: (@Sendable (CursorEvent) -> Void)?
    }

    private final class MonitorBox: @unchecked Sendable {
        var tokens: [Any] = []
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let monitors = MonitorBox()
    private let telemetryLog: CursorTelemetryLog

    public init(telemetryLog: CursorTelemetryLog = CursorTelemetryLog()) {
        self.telemetryLog = telemetryLog
    }

    /// Converts AppKit bottom-left screen coordinates into top-left normalized `[0, 1]` coordinates.
    public static func normalizeScreenPoint(_ point: CGPoint, in bounds: CGRect) -> (normX: Double, normY: Double) {
        let w = max(1.0, Double(bounds.width))
        let h = max(1.0, Double(bounds.height))
        let nx = (Double(point.x) - Double(bounds.minX)) / w
        let ny = 1.0 - ((Double(point.y) - Double(bounds.minY)) / h)
        return (min(1.0, max(0.0, nx)), min(1.0, max(0.0, ny)))
    }

    public func setEventHandler(_ handler: (@Sendable (CursorEvent) -> Void)?) {
        lock.withLock { $0.eventHandler = handler }
    }

    public func isRunning() -> Bool {
        lock.withLock { $0.running }
    }

    public func recordedEvents() -> [CursorEvent] {
        lock.withLock { $0.events }
    }

    public func start(referenceDate: Date = Date()) {
        let shouldStart = lock.withLock { state -> Bool in
            if state.running { return false }
            state.running = true
            state.referenceDate = referenceDate
            state.events.removeAll(keepingCapacity: false)
            state.lastMoveSec = -.infinity
            return true
        }
        guard shouldStart else { return }

        let install: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            guard NSApp != nil else { return }
            self.removeMonitorsOnMain()
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown]
            if let token = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
                self?.handleGlobalEvent(event)
            }) {
                self.monitors.tokens.append(token)
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                install()
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    install()
                }
            }
        }
    }

    @discardableResult
    public func stop() -> [CursorEvent] {
        let events = lock.withLock { state -> [CursorEvent] in
            state.running = false
            state.referenceDate = nil
            return state.events
        }
        let teardown: @Sendable () -> Void = { [weak self] in
            self?.removeMonitorsOnMain()
        }
        if Thread.isMainThread {
            teardown()
        } else {
            DispatchQueue.main.async(execute: teardown)
        }
        return events
    }

    /// Deterministic ingestion helper for tests and synthetic event injection.
    public func recordSynthetic(
        kind: CursorEventKind,
        screenPoint: CGPoint,
        bounds: CGRect,
        keyLabel: String? = nil,
        modifiers: [String] = [],
        timestampSec: Double? = nil
    ) {
        let norm = Self.normalizeScreenPoint(screenPoint, in: bounds)
        let (ts, handler) = lock.withLock { state -> (Double, (@Sendable (CursorEvent) -> Void)?) in
            let elapsed = timestampSec ?? state.referenceDate.map { max(0, Date().timeIntervalSince($0)) } ?? 0
            return (elapsed, state.eventHandler)
        }
        let event = CursorEvent(
            kind: kind,
            timestampSec: ts,
            normX: norm.normX,
            normY: norm.normY,
            screenX: Double(screenPoint.x),
            screenY: Double(screenPoint.y),
            keyLabel: keyLabel,
            modifiers: modifiers
        )
        appendEvent(event, handler: handler)
    }

    private func handleGlobalEvent(_ event: NSEvent) {
        let screenPoint = NSEvent.mouseLocation
        let bounds = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) })?.frame
            ?? NSScreen.main?.frame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let norm = Self.normalizeScreenPoint(screenPoint, in: bounds)

        let eventType = event.type
        let isMouseMove = eventType == .mouseMoved
        let info = lock.withLock { state -> (Bool, Double, (@Sendable (CursorEvent) -> Void)?) in
            guard state.running else { return (false, 0, nil) }
            let elapsed = state.referenceDate.map { max(0, Date().timeIntervalSince($0)) } ?? 0
            if isMouseMove && elapsed - state.lastMoveSec < 0.05 {
                return (false, elapsed, nil)
            }
            if isMouseMove {
                state.lastMoveSec = elapsed
            }
            return (true, elapsed, state.eventHandler)
        }
        guard info.0 else { return }

        let cursorEvent: CursorEvent
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            cursorEvent = CursorEvent(
                kind: .click,
                timestampSec: info.1,
                normX: norm.normX,
                normY: norm.normY,
                screenX: Double(screenPoint.x),
                screenY: Double(screenPoint.y)
            )
        case .keyDown:
            var mods: [String] = []
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.control) { mods.append("⌃") }
            if flags.contains(.option) { mods.append("⌥") }
            if flags.contains(.shift) { mods.append("⇧") }
            if flags.contains(.command) { mods.append("⌘") }
            // Only record modifier shortcuts or special keys to avoid logging plaintext typing
            guard !mods.isEmpty || event.keyCode == 36 || event.keyCode == 53 || event.keyCode == 48 else {
                return
            }
            let keyChar = event.charactersIgnoringModifiers?.uppercased() ?? ""
            let label = mods.joined() + (keyChar.isEmpty ? "Key" : keyChar)
            cursorEvent = CursorEvent(
                kind: .keystroke,
                timestampSec: info.1,
                normX: norm.normX,
                normY: norm.normY,
                screenX: Double(screenPoint.x),
                screenY: Double(screenPoint.y),
                keyLabel: label,
                modifiers: mods
            )
        default:
            cursorEvent = CursorEvent(
                kind: .move,
                timestampSec: info.1,
                normX: norm.normX,
                normY: norm.normY,
                screenX: Double(screenPoint.x),
                screenY: Double(screenPoint.y)
            )
        }
        appendEvent(cursorEvent, handler: info.2)
    }

    private func appendEvent(_ event: CursorEvent, handler: (@Sendable (CursorEvent) -> Void)?) {
        lock.withLock { $0.events.append(event) }
        switch event.kind {
        case .click:
            telemetryLog.record(CursorSample(
                timestampSec: event.timestampSec,
                normX: event.normX,
                normY: event.normY,
                isClick: true
            ))
        case .move:
            telemetryLog.record(CursorSample(
                timestampSec: event.timestampSec,
                normX: event.normX,
                normY: event.normY,
                isClick: false
            ))
        case .keystroke:
            break
        }
        handler?(event)
    }

    private func removeMonitorsOnMain() {
        for token in monitors.tokens {
            NSEvent.removeMonitor(token)
        }
        monitors.tokens.removeAll(keepingCapacity: false)
    }
}

// MARK: - Rolling Replay Window & Memory-Bounded Ring Buffer

public enum RollingReplayWindow: Int, Codable, Sendable, CaseIterable, Identifiable {
    case sec30 = 30
    case sec60 = 60
    case sec120 = 120

    public var id: Int { rawValue }
    public var seconds: Double { Double(rawValue) }

    public var displayName: String {
        "\(rawValue)s"
    }

    public var defaultMaxBytes: Int {
        switch self {
        case .sec30: return 32 * 1024 * 1024
        case .sec60: return 64 * 1024 * 1024
        case .sec120: return 128 * 1024 * 1024
        }
    }
}

public struct ReplayFrameSlot: Sendable {
    public let timestampSec: Double
    public let byteCount: Int
    public let isAnomaly: Bool
    public let note: String
    public let encodedData: Data?
    public let isKeyframe: Bool

    public init(
        timestampSec: Double,
        byteCount: Int,
        isAnomaly: Bool = false,
        note: String = "",
        encodedData: Data? = nil,
        isKeyframe: Bool = false
    ) {
        self.timestampSec = timestampSec
        self.byteCount = byteCount
        self.isAnomaly = isAnomaly
        self.note = note
        self.encodedData = encodedData
        self.isKeyframe = isKeyframe
    }
}

public final class RollingReplayBuffer: @unchecked Sendable {
    private struct State {
        var maxWindowSec: Double
        var maxBytes: Int
        var maxFrames: Int
        var slots: [ReplayFrameSlot] = []
        var totalBytes: Int = 0
        var bookmarks: [ReplayFrameSlot] = []
    }

    private let lock: OSAllocatedUnfairLock<State>

    public var maxWindowSec: Double {
        lock.withLock { $0.maxWindowSec }
    }

    public var maxBytes: Int {
        lock.withLock { $0.maxBytes }
    }

    public var maxFrames: Int {
        lock.withLock { $0.maxFrames }
    }

    public init(maxWindowSec: Double = 60, maxBytes: Int = 64 * 1024 * 1024, maxFrames: Int = 7200) {
        self.lock = OSAllocatedUnfairLock(
            initialState: State(
                maxWindowSec: max(1, maxWindowSec),
                maxBytes: max(1, maxBytes),
                maxFrames: max(1, maxFrames)
            )
        )
    }

    public convenience init(window: RollingReplayWindow, maxBytes: Int? = nil, maxFrames: Int = 7200) {
        self.init(
            maxWindowSec: window.seconds,
            maxBytes: maxBytes ?? window.defaultMaxBytes,
            maxFrames: maxFrames
        )
    }

    public func setWindow(_ window: RollingReplayWindow) {
        lock.withLock { state in
            state.maxWindowSec = window.seconds
            state.maxBytes = max(state.maxBytes, window.defaultMaxBytes)
            trim(&state, referenceTime: state.slots.last?.timestampSec ?? 0)
        }
    }

    public func push(_ slot: ReplayFrameSlot) {
        lock.withLock { state in
            state.slots.append(slot)
            state.totalBytes += slot.byteCount
            if slot.isAnomaly {
                state.bookmarks.append(slot)
            }
            trim(&state, referenceTime: slot.timestampSec)
        }
    }

    /// Compresses a `CGImage` to bounded JPEG data and pushes it into the ring buffer.
    @discardableResult
    public func push(
        image: CGImage,
        timestampSec: Double,
        isAnomaly: Bool = false,
        note: String = "",
        compressionQuality: Double = 0.72
    ) -> Bool {
        guard let data = encodeJPEG(image: image, quality: compressionQuality) else {
            return false
        }
        let slot = ReplayFrameSlot(
            timestampSec: timestampSec,
            byteCount: data.count,
            isAnomaly: isAnomaly,
            note: note,
            encodedData: data,
            isKeyframe: true
        )
        push(slot)
        return true
    }

    public func snapshotFrames() -> [ReplayFrameSlot] {
        lock.withLock { $0.slots }
    }

    public func retroactiveSlice(lastSeconds: Double) -> [ReplayFrameSlot] {
        lock.withLock { state in
            guard let latest = state.slots.last?.timestampSec else { return [] }
            let cutoff = latest - max(0, lastSeconds)
            return state.slots.filter { $0.timestampSec >= cutoff }
        }
    }

    public func anomalyBookmarks() -> [ReplayFrameSlot] {
        lock.withLock { $0.bookmarks }
    }

    public func currentBytes() -> Int {
        lock.withLock { $0.totalBytes }
    }

    public func frameCount() -> Int {
        lock.withLock { $0.slots.count }
    }

    public func spanSeconds() -> Double {
        lock.withLock { state in
            guard let first = state.slots.first, let last = state.slots.last else { return 0 }
            return max(0, last.timestampSec - first.timestampSec)
        }
    }

    public func clear() {
        lock.withLock { state in
            state.slots.removeAll(keepingCapacity: false)
            state.bookmarks.removeAll(keepingCapacity: false)
            state.totalBytes = 0
        }
    }

    /// Writes retroactive buffered frames carrying encoded image data into `directoryURL`.
    public func saveRetroactiveFrames(lastSeconds: Double, to directoryURL: URL) throws -> [URL] {
        let slice = retroactiveSlice(lastSeconds: lastSeconds).filter { $0.encodedData != nil }
        guard !slice.isEmpty else {
            throw RecorderError.noReplayFrames
        }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var urls: [URL] = []
        urls.reserveCapacity(slice.count)
        for (idx, slot) in slice.enumerated() {
            guard let data = slot.encodedData else { continue }
            let padded = String(idx).leftPadded(toLength: 5, with: "0")
            let url = directoryURL.appendingPathComponent("frame-\(padded).jpg")
            try data.write(to: url, options: .atomic)
            urls.append(url)
        }
        return urls
    }

    /// Exports retroactive buffered frames to a hardware VideoToolbox H.264/HEVC `.mp4` file.
    public func saveRetroactiveReplay(
        lastSeconds: Double,
        to outputURL: URL,
        fps: Int = 30,
        width: Int = 1280,
        height: Int = 720,
        codec: VideoCodec = .h264
    ) async throws -> RecordingResult {
        let slice = retroactiveSlice(lastSeconds: lastSeconds).filter { $0.encodedData != nil }
        guard !slice.isEmpty else {
            throw RecorderError.noReplayFrames
        }

        let safeWidth = max(16, width & ~1)
        let safeHeight = max(16, height & ~1)
        let safeFPS = max(1, min(120, fps))

        return try await VideoFrameWriter.writeMP4(
            frames: slice,
            to: outputURL,
            width: safeWidth,
            height: safeHeight,
            fps: safeFPS,
            codec: codec
        )
    }

    private func trim(_ state: inout State, referenceTime: Double) {
        let cutoff = referenceTime - state.maxWindowSec
        while let first = state.slots.first,
              (first.timestampSec < cutoff || state.totalBytes > state.maxBytes || state.slots.count > state.maxFrames) {
            state.totalBytes -= first.byteCount
            state.slots.removeFirst()
        }
        if state.totalBytes < 0 {
            state.totalBytes = 0
        }
    }

    private func encodeJPEG(image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let props: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: min(1.0, max(0.1, quality)),
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? (out as Data) : nil
    }
}

// MARK: - Video Codec, Target & Configuration Contracts

public enum VideoCodec: String, Codable, Sendable, CaseIterable, Identifiable {
    case h264
    case hevc
    case proRes422

    public var id: String { rawValue }

    public var avCodecType: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        case .proRes422: return .proRes422
        }
    }

    public var fileExtension: String {
        switch self {
        case .proRes422: return "mov"
        case .h264, .hevc: return "mp4"
        }
    }

    public var avFileType: AVFileType {
        switch self {
        case .proRes422: return .mov
        case .h264, .hevc: return .mp4
        }
    }

    public var displayName: String {
        switch self {
        case .h264: return "H.264 (Hardware)"
        case .hevc: return "HEVC / H.265 (Hardware)"
        case .proRes422: return "Apple ProRes 422 (.mov)"
        }
    }

    public static func from(raw: String) -> VideoCodec {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("prores") || lower == "apcn" {
            return .proRes422
        }
        if lower.contains("hevc") || lower.contains("h265") || lower.contains("h.265") {
            return .hevc
        }
        return .h264
    }
}

public enum CaptureTarget: Codable, Sendable, Equatable {
    case display(displayID: UInt32?)
    case window(windowID: UInt32)
    case region(CGRect, displayID: UInt32?)
}

public enum RecorderError: Error, LocalizedError, Sendable, Equatable {
    case permissionDenied
    case noActiveDisplay
    case noMatchingWindow(UInt32)
    case alreadyRecording
    case notRecording
    case invalidOutputURL(String)
    case writerSetupFailed(String)
    case noReplayFrames

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission required."
        case .noActiveDisplay:
            return "No active display found."
        case .noMatchingWindow(let id):
            return "No matching window found for ID \(id)."
        case .alreadyRecording:
            return "A recording session is already active."
        case .notRecording:
            return "No active recording session to stop."
        case .invalidOutputURL(let path):
            return "Invalid recording output URL: \(path)"
        case .writerSetupFailed(let msg):
            return "AVAssetWriter setup failed: \(msg)"
        case .noReplayFrames:
            return "No encoded replay frames available in the selected window."
        }
    }
}

public struct RecorderConfig: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Int
    public var codec: String
    public var captureSystemAudio: Bool
    public var captureMic: Bool
    public var separateAudioTracks: Bool
    public var target: CaptureTarget
    public var replayWindow: RollingReplayWindow
    public var bitrateBps: Int?
    public var showCursor: Bool
    public var queueDepth: Int
    public var excludedWindowNumbers: [CGWindowID]
    public var lockToWindowID: CGWindowID?
    public var followWindowAcrossDisplays: Bool
    public var excludedWindowIDs: [CGWindowID] {
        get { excludedWindowNumbers }
        set { excludedWindowNumbers = newValue }
    }

    public init(
        width: Int = 1920,
        height: Int = 1080,
        fps: Int = 60,
        codec: String = "h264",
        captureSystemAudio: Bool = true,
        captureMic: Bool = false,
        separateAudioTracks: Bool = true,
        target: CaptureTarget = .display(displayID: nil),
        replayWindow: RollingReplayWindow = .sec60,
        bitrateBps: Int? = nil,
        showCursor: Bool = true,
        queueDepth: Int = 5,
        excludedWindowNumbers: [CGWindowID] = [],
        excludedWindowIDs: [CGWindowID]? = nil,
        lockToWindowID: CGWindowID? = nil,
        followWindowAcrossDisplays: Bool = true
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.captureSystemAudio = captureSystemAudio
        self.captureMic = captureMic
        self.separateAudioTracks = separateAudioTracks
        self.target = target
        self.replayWindow = replayWindow
        self.bitrateBps = bitrateBps
        self.showCursor = showCursor
        self.queueDepth = queueDepth
        self.excludedWindowNumbers = excludedWindowIDs ?? excludedWindowNumbers
        self.lockToWindowID = lockToWindowID
        self.followWindowAcrossDisplays = followWindowAcrossDisplays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 1920
        self.height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 1080
        self.fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 60
        self.codec = try c.decodeIfPresent(String.self, forKey: .codec) ?? "h264"
        self.captureSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .captureSystemAudio) ?? true
        self.captureMic = try c.decodeIfPresent(Bool.self, forKey: .captureMic) ?? false
        self.separateAudioTracks = try c.decodeIfPresent(Bool.self, forKey: .separateAudioTracks) ?? true
        self.target = try c.decodeIfPresent(CaptureTarget.self, forKey: .target) ?? .display(displayID: nil)
        self.replayWindow = try c.decodeIfPresent(RollingReplayWindow.self, forKey: .replayWindow) ?? .sec60
        self.bitrateBps = try c.decodeIfPresent(Int.self, forKey: .bitrateBps)
        self.showCursor = try c.decodeIfPresent(Bool.self, forKey: .showCursor) ?? true
        self.queueDepth = try c.decodeIfPresent(Int.self, forKey: .queueDepth) ?? 5
        self.excludedWindowNumbers = try c.decodeIfPresent([CGWindowID].self, forKey: .excludedWindowNumbers) ?? []
        self.lockToWindowID = try c.decodeIfPresent(CGWindowID.self, forKey: .lockToWindowID)
        self.followWindowAcrossDisplays = try c.decodeIfPresent(Bool.self, forKey: .followWindowAcrossDisplays) ?? true
    }

    public var shouldAddMicrophoneTrack: Bool {
        captureMic && (separateAudioTracks || !captureSystemAudio)
    }

    public var resolvedCodec: VideoCodec {
        VideoCodec.from(raw: codec)
    }

    public var resolvedBitrateBps: Int {
        if let explicit = bitrateBps, explicit > 0 {
            return explicit
        }
        let pixelsPerSec = Double(max(1, width) * max(1, height) * max(1, fps))
        // ~0.07 bpp for H.264, ~0.048 bpp for HEVC (hardware VideoToolbox sweet spot)
        let bpp = resolvedCodec == .hevc ? 0.048 : 0.07
        let computed = Int((pixelsPerSec * bpp).rounded())
        return min(50_000_000, max(1_500_000, computed))
    }

    public func validated() -> RecorderConfig {
        var copy = self
        copy.width = max(16, width & ~1)
        copy.height = max(16, height & ~1)
        copy.fps = min(120, max(1, fps))
        copy.codec = resolvedCodec.rawValue
        copy.queueDepth = min(8, max(2, queueDepth))
        return copy
    }

    public func videoCompressionSettings() -> [String: Any] {
        let v = validated()
        if v.resolvedCodec == .proRes422 {
            return [
                AVVideoCodecKey: v.resolvedCodec.avCodecType.rawValue,
                AVVideoWidthKey: v.width,
                AVVideoHeightKey: v.height,
            ]
        }
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: v.resolvedBitrateBps,
            AVVideoExpectedSourceFrameRateKey: v.fps,
            AVVideoMaxKeyFrameIntervalKey: v.fps * 2,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if v.resolvedCodec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: v.resolvedCodec.avCodecType.rawValue,
            AVVideoWidthKey: v.width,
            AVVideoHeightKey: v.height,
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    public func audioSettings(sampleRate: Double = 48_000, channels: Int = 2, bitRate: Int = 128_000) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: max(1, channels),
            AVEncoderBitRateKey: bitRate,
        ]
    }
}

public struct AssetWriterPlan: Codable, Sendable, Equatable {
    public let outputPath: String
    public let videoCodec: VideoCodec
    public let width: Int
    public let height: Int
    public let fps: Int
    public let bitrateBps: Int
    public let hasSystemAudioTrack: Bool
    public let hasMicrophoneTrack: Bool
    public let separateAudioTracks: Bool
    public let target: CaptureTarget

    public init(
        outputPath: String,
        videoCodec: VideoCodec,
        width: Int,
        height: Int,
        fps: Int,
        bitrateBps: Int,
        hasSystemAudioTrack: Bool,
        hasMicrophoneTrack: Bool,
        separateAudioTracks: Bool = true,
        target: CaptureTarget
    ) {
        self.outputPath = outputPath
        self.videoCodec = videoCodec
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrateBps = bitrateBps
        self.hasSystemAudioTrack = hasSystemAudioTrack
        self.hasMicrophoneTrack = hasMicrophoneTrack
        self.separateAudioTracks = separateAudioTracks
        self.target = target
    }
}

public struct RecordingStatus: Codable, Sendable, Equatable {
    public let isRecording: Bool
    public let outputPath: String?
    public let elapsedSec: Double
    public let replayWindowSec: Int
    public let replayBytes: Int
    public let isPaused: Bool
    public let codec: String
    public let byteCount: Int64
    public let droppedFrames: Int

    public init(
        isRecording: Bool,
        outputPath: String?,
        elapsedSec: Double,
        replayWindowSec: Int,
        replayBytes: Int,
        isPaused: Bool = false,
        codec: String = "h264",
        byteCount: Int64 = 0,
        droppedFrames: Int = 0
    ) {
        self.isRecording = isRecording
        self.outputPath = outputPath
        self.elapsedSec = elapsedSec
        self.replayWindowSec = replayWindowSec
        self.replayBytes = replayBytes
        self.isPaused = isPaused
        self.codec = codec
        self.byteCount = byteCount
        self.droppedFrames = droppedFrames
    }
}

public struct RecordingResult: Codable, Sendable, Equatable {
    public let fileURL: URL
    public let durationSec: Double
    public let byteCount: Int64
    public let codec: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let hasSystemAudio: Bool
    public let hasMicrophone: Bool

    public init(
        fileURL: URL,
        durationSec: Double,
        byteCount: Int64,
        codec: String,
        width: Int,
        height: Int,
        fps: Int,
        hasSystemAudio: Bool,
        hasMicrophone: Bool
    ) {
        self.fileURL = fileURL
        self.durationSec = durationSec
        self.byteCount = byteCount
        self.codec = codec
        self.width = width
        self.height = height
        self.fps = fps
        self.hasSystemAudio = hasSystemAudio
        self.hasMicrophone = hasMicrophone
    }
}

// MARK: - Internal Hardware VideoToolbox MP4 Writer (Replay Export)

/// AVAssetWriter opens its file asynchronously, so two writers can pass a
/// preflight check for the same path. Write privately and publish once finished.
private struct RecordingOutput: Sendable {
    let requested: URL
    let working: URL

    init(requested: URL) throws {
        self.requested = requested
        let folder = requested.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        working = folder.appendingPathComponent(".capture-" + UUID().uuidString)
            .appendingPathExtension(requested.pathExtension)
    }

    func publish() throws -> URL {
        try LocalVaultStore.publishMedia(working, to: requested)
    }
}

private enum VideoFrameWriter {
    static func writeMP4(
        frames: [ReplayFrameSlot],
        to requestedURL: URL,
        width: Int,
        height: Int,
        fps: Int,
        codec: VideoCodec
    ) async throws -> RecordingResult {
        let output = try RecordingOutput(requested: requestedURL)
        let writer = try AVAssetWriter(outputURL: output.working, fileType: codec.avFileType)
        defer { try? FileManager.default.removeItem(at: output.working) }
        let cfg = RecorderConfig(
            width: width,
            height: height,
            fps: fps,
            codec: codec.rawValue,
            captureSystemAudio: false,
            captureMic: false
        )
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: cfg.videoCompressionSettings())
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )
        guard writer.canAdd(input) else {
            throw RecorderError.writerSetupFailed("Cannot add video input for \(codec.rawValue)")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw RecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "Unknown start error")
        }
        writer.startSession(atSourceTime: .zero)

        let firstTime = frames.first?.timestampSec ?? 0
        var lastTimestampSec = 0.0
        let frameInterval = 1.0 / Double(max(1, fps))

        for (index, slot) in frames.enumerated() {
            guard let data = slot.encodedData,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                continue
            }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard let pool = adaptor.pixelBufferPool,
                  let pb = createPixelBuffer(from: image, pool: pool, width: width, height: height) else {
                continue
            }
            guard writer.status == .writing else {
                throw RecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "Writer stopped unexpectedly")
            }
            let relative = max(slot.timestampSec - firstTime, Double(index) * frameInterval)
            let pts = CMTime(seconds: relative, preferredTimescale: 600)
            guard adaptor.append(pb, withPresentationTime: pts) else {
                throw RecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "Failed appending video frame")
            }
            lastTimestampSec = relative
        }

        input.markAsFinished()
        await finishWriting(writer)
        if let error = writer.error {
            throw RecorderError.writerSetupFailed(error.localizedDescription)
        }

        let outputURL = try output.publish()
        let attrs = try FileManager.default.attributesOfItem(atPath: outputURL.path)
        let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let duration = max(frameInterval, lastTimestampSec + frameInterval)

        return RecordingResult(
            fileURL: outputURL,
            durationSec: duration,
            byteCount: bytes,
            codec: codec.rawValue,
            width: width,
            height: height,
            fps: fps,
            hasSystemAudio: false,
            hasMicrophone: false
        )
    }

    private static func finishWriting(_ writer: AVAssetWriter) async {
        nonisolated(unsafe) let unsafeWriter = writer
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            unsafeWriter.finishWriting {
                continuation.resume()
            }
        }
    }

    private static func createPixelBuffer(
        from image: CGImage,
        pool: CVPixelBufferPool,
        width: Int,
        height: Int
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pb),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: baseAddress,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else {
            return nil
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pb
    }
}

// MARK: - Live SCStream -> AVAssetWriter Bridge

private final class StreamWriterBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let systemAudioInput: AVAssetWriterInput?
    private let micInput: AVAssetWriterInput?
    private let replayBuffer: RollingReplayBuffer
    private let queue: DispatchQueue

    private let stateLock = OSAllocatedUnfairLock(initialState: BridgeState())

    private struct BridgeState {
        var sessionStarted = false
        var isPaused = false
        var pauseStartedPTS: CMTime?
        var accumulatedPauseOffset: CMTime = .zero
        var lastVideoPTS: CMTime?
        var lastReplaySnapshotSec: Double = -.infinity
        var droppedFrames: Int = 0
        var sessionStartTimeSec: Double = 0
        var finished = false
        var writeError: Error?
    }

    init(
        writer: AVAssetWriter,
        videoInput: AVAssetWriterInput,
        systemAudioInput: AVAssetWriterInput?,
        micInput: AVAssetWriterInput?,
        replayBuffer: RollingReplayBuffer,
        queue: DispatchQueue
    ) {
        self.writer = writer
        self.videoInput = videoInput
        self.systemAudioInput = systemAudioInput
        self.micInput = micInput
        self.replayBuffer = replayBuffer
        self.queue = queue
        super.init()
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock { state in
            state.isPaused = paused
            if !paused {
                state.pauseStartedPTS = nil
            }
        }
    }

    func droppedFrameCount() -> Int {
        stateLock.withLock { $0.droppedFrames }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        _ = error
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        if type == .screen {
            guard isCompleteScreenFrame(sampleBuffer) else { return }
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid && !pts.isIndefinite else { return }

        let shouldDrop = stateLock.withLock { state -> Bool in
            if state.finished || state.writeError != nil { return true }
            if state.isPaused {
                if state.pauseStartedPTS == nil && type == .screen {
                    state.pauseStartedPTS = pts
                }
                return true
            }
            return false
        }
        if shouldDrop { return }

        // Ensure writer session has started on first valid complete video frame
        let offset = stateLock.withLock { state -> CMTime in
            if !state.sessionStarted {
                guard type == .screen else { return .invalid }
                if writer.status == .unknown {
                    guard writer.startWriting() else {
                        state.writeError = writer.error ?? RecorderError.writerSetupFailed("AVAssetWriter failed to start writing.")
                        return .invalid
                    }
                    writer.startSession(atSourceTime: pts)
                    state.sessionStarted = true
                    state.sessionStartTimeSec = CMTimeGetSeconds(pts)
                } else if writer.status != .writing {
                    state.writeError = writer.error ?? RecorderError.writerSetupFailed("AVAssetWriter status is \(writer.status.rawValue).")
                    return .invalid
                }
            }
            if let pauseStart = state.pauseStartedPTS {
                let delta = CMTimeSubtract(pts, pauseStart)
                if CMTimeCompare(delta, .zero) > 0 {
                    state.accumulatedPauseOffset = CMTimeAdd(state.accumulatedPauseOffset, delta)
                }
                state.pauseStartedPTS = nil
            }
            return state.accumulatedPauseOffset
        }
        guard offset.isValid else { return }

        let adjustedBuffer: CMSampleBuffer
        if CMTimeCompare(offset, .zero) > 0 {
            adjustedBuffer = shiftPresentationTime(sampleBuffer, subtract: offset) ?? sampleBuffer
        } else {
            adjustedBuffer = sampleBuffer
        }

        guard writer.status == .writing else {
            stateLock.withLock { state in
                if state.writeError == nil {
                    state.writeError = writer.error ?? RecorderError.writerSetupFailed("AVAssetWriter entered status \(writer.status.rawValue).")
                }
            }
            return
        }

        switch type {
        case .screen:
            let adjustedPTS = CMSampleBufferGetPresentationTimeStamp(adjustedBuffer)
            let isMonotonic = stateLock.withLock { state -> Bool in
                if let last = state.lastVideoPTS, CMTimeCompare(adjustedPTS, last) <= 0 {
                    return false
                }
                return true
            }
            guard isMonotonic else { return }

            if videoInput.isReadyForMoreMediaData {
                if videoInput.append(adjustedBuffer) {
                    stateLock.withLock { $0.lastVideoPTS = adjustedPTS }
                } else {
                    stateLock.withLock { state in
                        state.droppedFrames += 1
                        if state.writeError == nil {
                            state.writeError = writer.error ?? RecorderError.writerSetupFailed("Failed to append video sample buffer.")
                        }
                    }
                    return
                }
            } else {
                stateLock.withLock { $0.droppedFrames += 1 }
            }
            maybeFeedReplayBuffer(sampleBuffer: adjustedBuffer, ptsSec: CMTimeGetSeconds(pts))
        case .audio:
            if let systemAudioInput, systemAudioInput.isReadyForMoreMediaData {
                if !systemAudioInput.append(adjustedBuffer) {
                    stateLock.withLock { state in
                        if state.writeError == nil {
                            state.writeError = writer.error
                        }
                    }
                }
            }
        default:
            if #available(macOS 15.0, *), type == .microphone {
                if let micInput, micInput.isReadyForMoreMediaData {
                    if !micInput.append(adjustedBuffer) {
                        stateLock.withLock { state in
                            if state.writeError == nil {
                                state.writeError = writer.error
                            }
                        }
                    }
                }
            }
        }
    }

    func finish() async -> Error? {
        let snapshot = stateLock.withLock { state -> (Bool, Error?) in
            if state.finished { return (false, state.writeError) }
            state.finished = true
            return (state.sessionStarted, state.writeError)
        }
        guard snapshot.0 else {
            writer.cancelWriting()
            return snapshot.1
        }

        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                self.videoInput.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                self.writer.finishWriting {
                    continuation.resume(returning: self.writer.error ?? snapshot.1)
                }
            }
        }
    }

    private func shiftPresentationTime(_ sampleBuffer: CMSampleBuffer, subtract offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &count
        ) == noErr, count > 0 else {
            return nil
        }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: count,
            arrayToFill: &timings,
            entriesNeededOut: &count
        ) == noErr else {
            return nil
        }
        for i in 0..<timings.count {
            timings[i].presentationTimeStamp = CMTimeSubtract(timings[i].presentationTimeStamp, offset)
            if timings[i].decodeTimeStamp.isValid {
                timings[i].decodeTimeStamp = CMTimeSubtract(timings[i].decodeTimeStamp, offset)
            }
        }
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &copy
        )
        return status == noErr ? copy : nil
    }

    private func maybeFeedReplayBuffer(sampleBuffer: CMSampleBuffer, ptsSec: Double) {
        let shouldSample = stateLock.withLock { state -> Bool in
            // Cap replay ring snapshots at ~5 fps to keep memory & CPU overhead low
            if ptsSec - state.lastReplaySnapshotSec < 0.2 { return false }
            state.lastReplaySnapshotSec = ptsSec
            return true
        }
        guard shouldSample, let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        guard width > 0, height > 0 else { return }

        CVPixelBufferLockBaseAddress(imageBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(imageBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(imageBuffer),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: base,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(imageBuffer),
                  space: cs,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ),
              let cgImage = ctx.makeImage() else {
            return
        }
        replayBuffer.push(image: cgImage, timestampSec: ptsSec, compressionQuality: 0.65)
    }
}

// MARK: - Lightweight Replay-Only Monitor Bridge

private final class ReplayMonitorBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let replayBuffer: RollingReplayBuffer
    private let sampleIntervalSec: Double
    private let lock = OSAllocatedUnfairLock(initialState: Double.leastNormalMagnitude)

    private let onStop: @Sendable () -> Void

    init(replayBuffer: RollingReplayBuffer, fps: Int, onStop: @escaping @Sendable () -> Void) {
        self.replayBuffer = replayBuffer
        self.onStop = onStop
        self.sampleIntervalSec = 1.0 / Double(max(1, min(15, fps)))
        super.init()
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onStop()
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              CMSampleBufferDataIsReady(sampleBuffer),
              isCompleteScreenFrame(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid && !pts.isIndefinite else { return }
        let ptsSec = CMTimeGetSeconds(pts)

        let shouldPush = lock.withLock { last -> Bool in
            if ptsSec - last < sampleIntervalSec { return false }
            last = ptsSec
            return true
        }
        guard shouldPush, let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        guard width > 0, height > 0 else { return }

        CVPixelBufferLockBaseAddress(imageBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(imageBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(imageBuffer),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: base,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(imageBuffer),
                  space: cs,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ),
              let cgImage = ctx.makeImage() else {
            return
        }
        replayBuffer.push(image: cgImage, timestampSec: ptsSec, compressionQuality: 0.62)
    }
}

// MARK: - Hardware VideoToolbox / ScreenCaptureKit Recorder Coordinator

/// High-priority background-queue ScreenCaptureKit + AVAssetWriter recorder.
public final class ScreenRecorderCoordinator: @unchecked Sendable {
    private struct SessionState {
        var active: Bool = false
        var isPaused: Bool = false
        var isMonitoringReplay: Bool = false
        var startedAt: Date?
        var pauseStartedAt: Date?
        var accumulatedPauseSec: Double = 0
        var outputURL: URL?
        var pendingOutput: RecordingOutput?
        var config: RecorderConfig = RecorderConfig()
        var replayWindow: RollingReplayWindow = .sec60
        var stream: SCStream?
        var bridge: StreamWriterBridge?
        var replayStream: SCStream?
        var replayBridge: ReplayMonitorBridge?
        var onReplayStopped: (@Sendable () -> Void)?
        var privacyRules: [LivePrivacyRule] = []
    }

    private let lock = OSAllocatedUnfairLock(initialState: SessionState())
    private let captureQueue = DispatchQueue(label: "ai.helms.ferrocapture.video", qos: .userInteractive)
    public let replayBuffer = RollingReplayBuffer(
        window: .sec60,
        maxBytes: CaptureMemoryBudget.default.maxReplayBufferBytes
    )
    public let cursorTelemetry = CursorTelemetryLog()
    public let cursorRecorder: CursorTelemetryRecorder

    public init() {
        self.cursorRecorder = CursorTelemetryRecorder(telemetryLog: cursorTelemetry)
    }

    public func setCursorEventHandler(_ handler: (@Sendable (CursorEvent) -> Void)?) {
        cursorRecorder.setEventHandler(handler)
    }

    public func recordedCursorEvents() -> [CursorEvent] {
        cursorRecorder.recordedEvents()
    }

    public func replayWindow() -> RollingReplayWindow {
        lock.withLock { $0.replayWindow }
    }

    public func setReplayWindow(_ window: RollingReplayWindow) {
        lock.withLock { $0.replayWindow = window }
        replayBuffer.setWindow(window)
    }

    public func makeAssetWriterPlan(config: RecorderConfig, outputURL: URL) -> AssetWriterPlan {
        let v = config.validated()
        return AssetWriterPlan(
            outputPath: outputURL.path,
            videoCodec: v.resolvedCodec,
            width: v.width,
            height: v.height,
            fps: v.fps,
            bitrateBps: v.resolvedBitrateBps,
            hasSystemAudioTrack: v.captureSystemAudio,
            hasMicrophoneTrack: v.shouldAddMicrophoneTrack,
            separateAudioTracks: v.separateAudioTracks,
            target: v.target
        )
    }

    public func buildStreamConfiguration(for config: RecorderConfig) -> SCStreamConfiguration {
        let v = config.validated()
        let scCfg = SCStreamConfiguration()
        scCfg.width = v.width
        scCfg.height = v.height
        scCfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, v.fps)))
        scCfg.capturesAudio = v.captureSystemAudio
        scCfg.showsCursor = v.showCursor
        scCfg.queueDepth = v.queueDepth
        scCfg.pixelFormat = kCVPixelFormatType_32BGRA
        if case .region(let rect, _) = v.target, rect.width > 0, rect.height > 0 {
            scCfg.sourceRect = rect
        }
        if #available(macOS 15.0, *), v.shouldAddMicrophoneTrack {
            scCfg.captureMicrophone = true
        }
        return scCfg
    }

    public func elapsedSeconds() -> Double {
        lock.withLock { state in
            guard let startedAt = state.startedAt else { return 0 }
            let now = Date()
            let currentPause = state.pauseStartedAt.map { now.timeIntervalSince($0) } ?? 0
            return max(0, now.timeIntervalSince(startedAt) - state.accumulatedPauseSec - currentPause)
        }
    }

    public func status(replayWindowSec: Int? = nil) -> RecordingStatus {
        let replayBytes = replayBuffer.currentBytes()
        return lock.withLock { state in
            let now = Date()
            let currentPause = state.pauseStartedAt.map { now.timeIntervalSince($0) } ?? 0
            let elapsed = state.startedAt.map {
                max(0, now.timeIntervalSince($0) - state.accumulatedPauseSec - currentPause)
            } ?? 0
            let bytes: Int64
            if let path = (state.pendingOutput?.working ?? state.outputURL)?.path,
               let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                bytes = size.int64Value
            } else {
                bytes = 0
            }
            return RecordingStatus(
                isRecording: state.active,
                outputPath: state.outputURL?.path,
                elapsedSec: elapsed,
                replayWindowSec: replayWindowSec ?? state.replayWindow.rawValue,
                replayBytes: replayBytes,
                isPaused: state.isPaused,
                codec: state.config.resolvedCodec.rawValue,
                byteCount: bytes,
                droppedFrames: state.bridge?.droppedFrameCount() ?? 0
            )
        }
    }

    public func pause() {
        let bridge = lock.withLock { state -> StreamWriterBridge? in
            guard state.active, !state.isPaused else { return nil }
            state.isPaused = true
            state.pauseStartedAt = Date()
            return state.bridge
        }
        bridge?.setPaused(true)
    }

    public func resume() {
        let bridge = lock.withLock { state -> StreamWriterBridge? in
            guard state.active, state.isPaused else { return nil }
            if let pauseStart = state.pauseStartedAt {
                state.accumulatedPauseSec += max(0, Date().timeIntervalSince(pauseStart))
            }
            state.pauseStartedAt = nil
            state.isPaused = false
            return state.bridge
        }
        bridge?.setPaused(false)
    }

    @discardableResult
    public func togglePause() -> Bool {
        let wasPaused = lock.withLock { $0.isPaused }
        if wasPaused {
            resume()
            return false
        } else {
            pause()
            return true
        }
    }

    /// Backwards-compatible live stream start.
    public func startLiveStreamIfPermitted(config: RecorderConfig, outputURL: URL) async throws {
        _ = try await startRecording(config: config, outputURL: outputURL)
    }

    public func isReplayMonitoring() -> Bool {
        lock.withLock { $0.isMonitoringReplay }
    }

    /// Starts a lightweight, zero-disk-write low-FPS `SCStream` feeding `replayBuffer` until
    /// `saveRetroactiveReplay(...)` or `startRecording(...)` is invoked.
    public func startReplayMonitoring(
        config: RecorderConfig = RecorderConfig(fps: 10, captureSystemAudio: false, captureMic: false)
    ) async throws {
        guard CaptureEngine.hasScreenRecordingPermission() else {
            throw RecorderError.permissionDenied
        }
        let alreadyBusy = lock.withLock { $0.active || $0.isMonitoringReplay }
        if alreadyBusy { return }

        let validated = config.validated()
        setReplayWindow(validated.replayWindow)

        let shareable = try await PrivacyPlan.content()
        guard let display = shareable.displays.first else {
            throw RecorderError.noActiveDisplay
        }
        let plan = PrivacyPlan(content: shareable, rules: lock.withLock { $0.privacyRules }, alsoHidden: [])
        let filter = plan.filter(display: display, content: shareable)
        let scCfg = SCStreamConfiguration()
        // Cap monitor dimensions to keep memory/CPU overhead minimal
        let maxDim = 1280
        let scale = min(1.0, Double(maxDim) / Double(max(1, max(validated.width, validated.height))))
        scCfg.width = max(16, Int((Double(validated.width) * scale).rounded()) & ~1)
        scCfg.height = max(16, Int((Double(validated.height) * scale).rounded()) & ~1)
        let monitorFPS = max(1, min(15, validated.fps))
        scCfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(monitorFPS))
        scCfg.capturesAudio = false
        scCfg.showsCursor = validated.showCursor
        scCfg.queueDepth = 3
        scCfg.pixelFormat = kCVPixelFormatType_32BGRA

        let bridge = ReplayMonitorBridge(replayBuffer: replayBuffer, fps: monitorFPS) { [weak self] in self?.replayStreamEnded() }
        let scStream = SCStream(filter: filter, configuration: scCfg, delegate: bridge)
        try scStream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: captureQueue)
        try await scStream.startCapture()

        lock.withLock { state in
            state.replayStream = scStream
            state.replayBridge = bridge
            state.isMonitoringReplay = true
        }
        keepPrivate(scStream, displayID: display.displayID, from: plan, alsoHidden: [])
    }

    /// Applies to recordings, replay and GIFs, also to those that already run.
    public func setPrivacyRules(_ rules: [LivePrivacyRule]) {
        lock.withLock { $0.privacyRules = rules }
    }

    /// Looks every second for apps and windows that appeared after the start.
    private func keepPrivate(_ stream: SCStream, displayID: CGDirectDisplayID, from start: PrivacyPlan, alsoHidden: [CGWindowID]) {
        Task.detached(priority: .utility) { [weak self, weak stream] in
            var applied = start
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let stream,
                      let rules = lock.withLock({ $0.stream === stream || $0.replayStream === stream ? $0.privacyRules : nil }) else { return }
                guard let content = try? await PrivacyPlan.content(),
                      let display = content.displays.first(where: { $0.displayID == displayID }) else { continue }
                let plan = PrivacyPlan(content: content, rules: rules, alsoHidden: alsoHidden)
                guard plan != applied else { continue }
                do {
                    try await stream.updateContentFilter(plan.filter(display: display, content: content))
                    applied = plan
                } catch { continue }
            }
        }
    }

    /// Called when macOS ends the replay stream, not when the app does.
    public func setReplayStoppedHandler(_ handler: (@Sendable () -> Void)?) {
        lock.withLock { $0.onReplayStopped = handler }
    }

    private func replayStreamEnded() {
        let handler = lock.withLock { state -> (@Sendable () -> Void)? in
            guard state.isMonitoringReplay else { return nil }
            state.replayStream = nil
            state.replayBridge = nil
            state.isMonitoringReplay = false
            return state.onReplayStopped
        }
        handler?()
    }

    public func stopReplayMonitoring() async {
        let streamToStop = lock.withLock { state -> SCStream? in
            let s = state.replayStream
            state.replayStream = nil
            state.replayBridge = nil
            state.isMonitoringReplay = false
            return s
        }
        if let s = streamToStop {
            try? await s.stopCapture()
        }
    }

    /// Captures a real screen region over `durationSec` at `fps` using `SCScreenshotManager` and
    /// encodes a budget-honoring Smart GIF to `outputURL`.
    public func captureRegionGif(
        rect: CGRect,
        durationSec: Double = 3.0,
        fps: Int = 10,
        preset: GifPreset = .github,
        to outputURL: URL
    ) async throws -> GifEncodeResult {
        guard CaptureEngine.hasScreenRecordingPermission() else {
            throw RecorderError.permissionDenied
        }
        let shareable = try await PrivacyPlan.content()
        guard let display = shareable.displays.first else {
            throw RecorderError.noActiveDisplay
        }
        let plan = PrivacyPlan(content: shareable, rules: lock.withLock { $0.privacyRules }, alsoHidden: [])
        let filter = plan.filter(display: display, content: shareable)
        let scCfg = SCStreamConfiguration()
        if rect.width >= 2 && rect.height >= 2 {
            scCfg.sourceRect = rect
            let scale = min(1.0, Double(preset.maxWidth) / Double(max(1.0, rect.width)))
            scCfg.width = max(16, Int((rect.width * scale).rounded()) & ~1)
            scCfg.height = max(16, Int((rect.height * scale).rounded()) & ~1)
        } else {
            scCfg.width = min(preset.maxWidth, display.width)
            scCfg.height = max(16, Int((Double(display.height) * Double(scCfg.width) / Double(max(1, display.width))).rounded()) & ~1)
        }
        scCfg.showsCursor = true

        let safeFPS = max(1, min(20, fps))
        let totalFrames = max(2, Int((max(0.25, durationSec) * Double(safeFPS)).rounded()))
        let intervalNs = UInt64((1_000_000_000.0 / Double(safeFPS)).rounded())

        var frames: [CGImage] = []
        frames.reserveCapacity(totalFrames)
        for i in 0..<totalFrames {
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: scCfg)
            frames.append(img)
            if i + 1 < totalFrames {
                try await Task.sleep(nanoseconds: intervalNs)
            }
        }

        guard let encoded = SmartGifEncoder.encode(frames: frames, preset: preset, fps: Double(safeFPS)) else {
            throw RecorderError.writerSetupFailed("Smart GIF encoding failed.")
        }
        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try encoded.data.write(to: outputURL, options: .withoutOverwriting)
        return encoded
    }

    /// Starts hardware VideoToolbox H.264/HEVC recording with separate System Audio & Microphone tracks.
    public func startRecording(config: RecorderConfig, outputURL requestedURL: URL) async throws -> RecordingStatus {
        guard CaptureEngine.hasScreenRecordingPermission() else {
            throw RecorderError.permissionDenied
        }
        if isReplayMonitoring() {
            await stopReplayMonitoring()
        }
        let alreadyActive = lock.withLock { $0.active }
        if alreadyActive {
            throw RecorderError.alreadyRecording
        }

        let validated = config.validated()
        setReplayWindow(validated.replayWindow)

        let output = try RecordingOutput(requested: requestedURL)

        let shareable = try await PrivacyPlan.content()
        let filter: SCContentFilter
        var shield: (displayID: CGDirectDisplayID, plan: PrivacyPlan)?
        if let lockedWindowID = validated.lockToWindowID {
            guard let matchedWindow = shareable.windows.first(where: { $0.windowID == lockedWindowID }) else {
                throw RecorderError.noMatchingWindow(lockedWindowID)
            }
            filter = SCContentFilter(desktopIndependentWindow: matchedWindow)
        } else {
            switch validated.target {
            case .window(let windowID):
                guard let window = shareable.windows.first(where: { $0.windowID == windowID }) else {
                    throw RecorderError.noMatchingWindow(windowID)
                }
                filter = SCContentFilter(desktopIndependentWindow: window)
            case .display(let displayID):
                let display = shareable.displays.first(where: { $0.displayID == displayID }) ?? shareable.displays.first
                guard let display else { throw RecorderError.noActiveDisplay }
                let plan = PrivacyPlan(content: shareable, rules: lock.withLock { $0.privacyRules }, alsoHidden: validated.excludedWindowNumbers)
                filter = plan.filter(display: display, content: shareable)
                shield = (display.displayID, plan)
            case .region(_, let displayID):
                let display = shareable.displays.first(where: { $0.displayID == displayID }) ?? shareable.displays.first
                guard let display else { throw RecorderError.noActiveDisplay }
                let plan = PrivacyPlan(content: shareable, rules: lock.withLock { $0.privacyRules }, alsoHidden: validated.excludedWindowNumbers)
                filter = plan.filter(display: display, content: shareable)
                shield = (display.displayID, plan)
            }
        }

        let writer = try AVAssetWriter(outputURL: output.working, fileType: validated.resolvedCodec.avFileType)
        var started = false
        defer { if !started { try? FileManager.default.removeItem(at: output.working) } }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: validated.videoCompressionSettings())
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw RecorderError.writerSetupFailed("Cannot add hardware video track.")
        }
        writer.add(videoInput)

        var systemAudioInput: AVAssetWriterInput?
        if validated.captureSystemAudio {
            let sysIn = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: validated.audioSettings(sampleRate: 48_000, channels: 2, bitRate: 128_000)
            )
            sysIn.expectsMediaDataInRealTime = true
            if writer.canAdd(sysIn) {
                writer.add(sysIn)
                systemAudioInput = sysIn
            }
        }

        var micInput: AVAssetWriterInput?
        if #available(macOS 15.0, *), validated.shouldAddMicrophoneTrack {
            let micIn = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: validated.audioSettings(sampleRate: 48_000, channels: 1, bitRate: 96_000)
            )
            micIn.expectsMediaDataInRealTime = true
            if writer.canAdd(micIn) {
                writer.add(micIn)
                micInput = micIn
            }
        }

        let bridge = StreamWriterBridge(
            writer: writer,
            videoInput: videoInput,
            systemAudioInput: systemAudioInput,
            micInput: micInput,
            replayBuffer: replayBuffer,
            queue: captureQueue
        )

        let scCfg = buildStreamConfiguration(for: validated)
        let scStream = SCStream(filter: filter, configuration: scCfg, delegate: bridge)
        try scStream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: captureQueue)
        if systemAudioInput != nil {
            try scStream.addStreamOutput(bridge, type: .audio, sampleHandlerQueue: captureQueue)
        }
        if #available(macOS 15.0, *), micInput != nil {
            try scStream.addStreamOutput(bridge, type: .microphone, sampleHandlerQueue: captureQueue)
        }

        try await scStream.startCapture()
        started = true
        let startDate = Date()
        cursorTelemetry.clear()
        cursorRecorder.start(referenceDate: startDate)

        lock.withLock { state in
            state.stream = scStream
            state.bridge = bridge
            state.active = true
            state.isPaused = false
            state.startedAt = startDate
            state.pauseStartedAt = nil
            state.accumulatedPauseSec = 0
            state.outputURL = requestedURL
            state.pendingOutput = output
            state.config = validated
        }
        if let shield {
            keepPrivate(scStream, displayID: shield.displayID, from: shield.plan, alsoHidden: validated.excludedWindowNumbers)
        }
        return status()
    }

    public func stop() async -> RecordingStatus {
        _ = try? await stopRecording()
        return status()
    }

    /// Stops an active recording, finalizes `AVAssetWriter`, and returns file URL, duration, and byte count.
    public func stopRecording() async throws -> RecordingResult {
        _ = cursorRecorder.stop()
        let snapshot = lock.withLock { state -> (Bool, SCStream?, StreamWriterBridge?, RecordingOutput?, RecorderConfig, Double) in
            let wasActive = state.active
            let s = state.stream
            let b = state.bridge
            let output = state.pendingOutput
            let cfg = state.config
            let now = Date()
            let currentPause = state.pauseStartedAt.map { now.timeIntervalSince($0) } ?? 0
            let elapsed = state.startedAt.map {
                max(0, now.timeIntervalSince($0) - state.accumulatedPauseSec - currentPause)
            } ?? 0
            state.stream = nil
            state.bridge = nil
            state.active = false
            state.isPaused = false
            state.pauseStartedAt = nil
            return (wasActive, s, b, output, cfg, elapsed)
        }
        guard snapshot.0, let output = snapshot.3 else {
            throw RecorderError.notRecording
        }
        var url = output.working
        defer {
            let finalURL = url
            lock.withLock { state in
                if state.pendingOutput?.working == output.working {
                    state.pendingOutput = nil
                    state.outputURL = finalURL
                }
            }
        }
        if let s = snapshot.1 {
            try? await s.stopCapture()
        }
        if let b = snapshot.2, let err = await b.finish() {
            throw RecorderError.writerSetupFailed(err.localizedDescription)
        }
        url = try output.publish()
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return RecordingResult(
            fileURL: url,
            durationSec: snapshot.5,
            byteCount: bytes,
            codec: snapshot.4.resolvedCodec.rawValue,
            width: snapshot.4.width,
            height: snapshot.4.height,
            fps: snapshot.4.fps,
            hasSystemAudio: snapshot.4.captureSystemAudio,
            hasMicrophone: snapshot.4.shouldAddMicrophoneTrack
        )
    }

    public func saveRetroactiveReplay(
        lastSeconds: Double? = nil,
        to outputURL: URL,
        codec: VideoCodec = .h264
    ) async throws -> RecordingResult {
        let (windowSec, cfg) = lock.withLock { ($0.replayWindow.seconds, $0.config) }
        return try await replayBuffer.saveRetroactiveReplay(
            lastSeconds: lastSeconds ?? windowSec,
            to: outputURL,
            fps: min(30, cfg.fps),
            width: cfg.width,
            height: cfg.height,
            codec: codec
        )
    }
}

private func isCompleteScreenFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
    guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
        return false
    }
    guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
          let attachments = attachmentsArray.first,
          let statusRaw = attachments[.status] as? Int,
          let status = SCFrameStatus(rawValue: statusRaw) else {
        return true
    }
    return status == .complete
}

private extension String {
    func leftPadded(toLength length: Int, with pad: Character) -> String {
        if count >= length { return self }
        return String(repeating: pad, count: length - count) + self
    }
}

extension ScreenRecorderCoordinator: ReplaySource {
    public func startKeeping(_ window: RollingReplayWindow, showCursor: Bool) async throws {
        setReplayWindow(window)
        try await startReplayMonitoring(
            config: RecorderConfig(fps: 10, captureSystemAudio: false, captureMic: false, replayWindow: window, showCursor: showCursor)
        )
    }

    public func stopKeeping() async { await stopReplayMonitoring() }
    public func forget() { replayBuffer.clear() }
}

extension RollingReplayWindow {
    /// The nearest length that FerroCapture can keep.
    public init(seconds: Int) { self = seconds <= 30 ? .sec30 : (seconds >= 120 ? .sec120 : .sec60) }
}
