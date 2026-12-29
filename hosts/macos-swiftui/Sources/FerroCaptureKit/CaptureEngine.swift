import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import Vision

// MARK: - Smart Local PII & Secret Scanner (Precompiled Zero-Compile Hot Path)

public enum PiiScanner {
    private struct CompiledRule: @unchecked Sendable {
        let kind: PiiKind
        let regex: NSRegularExpression
        let replacement: String
    }

    private static let compiledRules: [CompiledRule] = {
        let defs: [(PiiKind, String, String)] = [
            (.apiKey, #"sk-(?:live|proj|test)-[A-Za-z0-9_\-]{12,}"#, "[REDACTED:API_KEY]"),
            (.awsKey, #"AKIA[0-9A-Z]{16}"#, "[REDACTED:AWS_KEY]"),
            (.githubToken, #"(?:ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}"#, "[REDACTED:GH_TOKEN]"),
            (.bearerToken, #"Bearer\s+[A-Za-z0-9\._\-]{16,}"#, "Bearer [REDACTED:TOKEN]"),
            (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "[REDACTED:EMAIL]"),
            (.ipv4, #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "[REDACTED:IP]"),
        ]
        return defs.compactMap { kind, pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return CompiledRule(kind: kind, regex: regex, replacement: replacement)
        }
    }()

    public static func scan(text: String) -> PiiRedactionResult {
        guard !text.isEmpty else {
            return PiiRedactionResult(findings: [], redactedText: "")
        }
        var findings: [PiiFinding] = []
        let mutable = NSMutableString(string: text)
        for rule in compiledRules {
            let fullRange = NSRange(location: 0, length: mutable.length)
            let matches = rule.regex.matches(in: mutable as String, range: fullRange)
            guard !matches.isEmpty else { continue }
            for m in matches.reversed() {
                let matched = mutable.substring(with: m.range)
                let preview = String(matched.prefix(4)) + "••••"
                findings.append(PiiFinding(
                    kind: rule.kind,
                    maskedPreview: preview,
                    location: m.range.location,
                    length: m.range.length
                ))
                mutable.replaceCharacters(in: m.range, with: rule.replacement)
            }
        }
        return PiiRedactionResult(findings: findings.reversed(), redactedText: mutable as String)
    }
}

// MARK: - Native Display, Window, Capture & Offline Vision OCR

public enum CaptureEngine {
    public static func listDisplays() -> [DisplayDescriptor] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let mainId = CGMainDisplayID()
        return ids.prefix(Int(count)).enumerated().map { idx, id in
            let mode = CGDisplayCopyDisplayMode(id)
            let w = mode?.width ?? Int(CGDisplayPixelsWide(id))
            let h = mode?.height ?? Int(CGDisplayPixelsHigh(id))
            let pw = mode?.pixelWidth ?? w
            let scale = w > 0 ? Double(pw) / Double(w) : 1.0
            return DisplayDescriptor(
                id: id,
                name: id == mainId ? "Main Display" : "Display \(idx + 1)",
                width: w,
                height: h,
                scale: scale,
                isPrimary: id == mainId
            )
        }
    }

    public static func listWindows(limit: Int = 30) -> [WindowDescriptor] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var results: [WindowDescriptor] = []
        for entry in list {
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0,
                  let id = entry[kCGWindowNumber as String] as? Int,
                  let owner = entry[kCGWindowOwnerName as String] as? String,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any] else {
                continue
            }
            let title = entry[kCGWindowName as String] as? String ?? ""
            let x = Int((bounds["X"] as? Double) ?? 0)
            let y = Int((bounds["Y"] as? Double) ?? 0)
            let w = Int((bounds["Width"] as? Double) ?? 0)
            let h = Int((bounds["Height"] as? Double) ?? 0)
            guard w >= 40 && h >= 40 else { continue }
            results.append(WindowDescriptor(id: id, ownerName: owner, title: title, x: x, y: y, width: w, height: h))
            if results.count >= limit { break }
        }
        return results
    }

    public static func discoverWindows(limit: Int = 30) -> [WindowDescriptor] {
        listWindows(limit: limit)
    }

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Captures a display region to a PNG file using native macOS `screencapture -R x,y,w,h`.
    public static func captureRegionToFile(rect: CGRect, outputURL: URL) throws {
        let std = rect.standardized
        let x = Int(std.origin.x.rounded())
        let y = Int(std.origin.y.rounded())
        let w = max(1, Int(std.size.width.rounded()))
        let h = max(1, Int(std.size.height.rounded()))
        let parent = outputURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try runScreenCapture(outputURL: outputURL, mode: "region", region: "\(x),\(y),\(w),\(h)")
    }

    /// Captures an in-memory Retina snapshot of the specified (or main) display via `ScreenCaptureKit`.
    public static func captureDisplaySnapshot(displayID: CGDirectDisplayID? = nil) async throws -> CGImage {
        let targetId = displayID ?? CGMainDisplayID()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == targetId }) ?? content.displays.first else {
            throw NSError(
                domain: "FerroCapture.ScreenCapture",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "No active display available for snapshot"]
            )
        }
        let scale = max(1.0, CGDisplayCopyDisplayMode(display.displayID).map {
            $0.width > 0 ? Double($0.pixelWidth) / Double($0.width) : 1.0
        } ?? 1.0)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = max(1, Int((Double(display.width) * scale).rounded()))
        config.height = max(1, Int((Double(display.height) * scale).rounded()))
        config.showsCursor = false
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a specific screen-space rectangle directly into a `CGImage` via `ScreenCaptureKit`.
    public static func captureRegionImage(rect: CGRect) async throws -> CGImage {
        let std = rect.standardized
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.frame.intersects(std) }) ?? content.displays.first else {
            throw NSError(
                domain: "FerroCapture.ScreenCapture",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "No display intersects region \(std)"]
            )
        }
        let scale = max(1.0, CGDisplayCopyDisplayMode(display.displayID).map {
            $0.width > 0 ? Double($0.pixelWidth) / Double($0.width) : 1.0
        } ?? 1.0)
        let localX = max(0, std.origin.x - display.frame.origin.x)
        let localY = max(0, std.origin.y - display.frame.origin.y)
        let w = max(1, min(Double(display.width) - localX, std.size.width))
        let h = max(1, min(Double(display.height) - localY, std.size.height))
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: localX, y: localY, width: w, height: h)
        config.width = max(1, Int((w * scale).rounded()))
        config.height = max(1, Int((h * scale).rounded()))
        config.showsCursor = false
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Returns `true` when macOS Finder desktop icons are currently hidden (`CreateDesktop = false`).
    public static func areDesktopIconsHidden() -> Bool {
        guard let raw = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString) else {
            return false
        }
        if let boolVal = raw as? Bool {
            return !boolVal
        }
        if let strVal = raw as? String {
            let lowered = strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lowered == "0" || lowered == "false"
        }
        return false
    }

    /// Applies the Finder desktop-icon visibility preference and restarts Finder cleanly.
    @discardableResult
    public static func setDesktopIconsHidden(_ hidden: Bool) -> Bool {
        let defaultsProc = Process()
        defaultsProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        defaultsProc.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", hidden ? "false" : "true"]
        do {
            try defaultsProc.run()
            defaultsProc.waitUntilExit()
        } catch {
            return areDesktopIconsHidden()
        }
        let killProc = Process()
        killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killProc.arguments = ["Finder"]
        try? killProc.run()
        killProc.waitUntilExit()
        return hidden
    }

    /// Toggles macOS Finder desktop icon visibility and returns the new `hidden` state.
    @discardableResult
    public static func toggleDesktopIcons() -> Bool {
        let targetHidden = !areDesktopIconsHidden()
        return setDesktopIconsHidden(targetHidden)
    }

    /// Zero-formatter compact byte count label (e.g. `"512 B"`, `"284 KB"`, `"1.4 MB"`).
    public static func formatByteCount(_ byteCount: Int) -> String {
        let clamped = max(0, byteCount)
        if clamped < 1024 {
            return "\(clamped) B"
        } else if clamped < 1_048_576 {
            let kb = Int((Double(clamped) / 1024.0).rounded())
            return "\(max(1, kb)) KB"
        } else {
            let mb = Double(clamped) / 1_048_576.0
            return String(format: "%.1f MB", mb)
        }
    }

    /// Invokes native macOS `screencapture` CLI cleanly for region/display/window PNG output.
    public static func runScreenCapture(outputURL: URL, mode: String, region: String? = nil, windowId: Int? = nil) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        var args = ["-x", "-t", "png"]
        if mode == "region", let r = region, !r.isEmpty {
            args.append(contentsOf: ["-R", r])
        } else if mode == "region" {
            args.append("-i")
        } else if mode == "window", let wid = windowId {
            args.append(contentsOf: ["-l", String(wid)])
        } else if mode == "window" {
            args.append("-iw")
        }
        args.append(outputURL.path)
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(
                domain: "FerroCapture.ScreenCapture",
                code: Int(proc.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "screencapture exited with status \(proc.terminationStatus)"]
            )
        }
    }

    /// Offline Apple Vision OCR (`VNRecognizeTextRequest`).
    public static func extractText(fromImageURL url: URL) throws -> String {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "FerroCapture.Vision", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not load image at \(url.path)"])
        }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Offline Apple Vision QR & Barcode Decoder (`VNDetectBarcodesRequest`).
    public static func decodeBarcodes(fromImageURL url: URL) throws -> [String] {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "FerroCapture.Vision", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not load image at \(url.path)"])
        }
        let req = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])
        return (req.results ?? []).compactMap(\.payloadStringValue)
    }

    /// Convenience alias for decoding QR codes and barcodes from an image file URL.
    public static func decodeQrCodes(fromImageURL url: URL) throws -> [String] {
        try decodeBarcodes(fromImageURL: url)
    }

    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Local Vault Store (OSAllocatedUnfairLock + Compact Atomic Persistence)

public final class LocalVaultStore: @unchecked Sendable {
    public let rootDirectory: URL
    private let indexURL: URL
    private let lock = OSAllocatedUnfairLock()
    private var entries: [VaultEntry] = []

    private static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return cal
    }()

    public init(rootDirectory: URL? = nil) throws {
        let base = rootDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/FerroCapture", isDirectory: true)
        self.rootDirectory = base
        self.indexURL = base.appendingPathComponent("vault-index.json")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        loadLocked()
    }

    /// Zero-formatter integer UTC filename templating.
    public static func formatFilename(template: String, app: String, ext: String, date: Date = Date()) -> String {
        let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let y = c.year ?? 2026
        let mo = c.month ?? 1
        let d = c.day ?? 1
        let h = c.hour ?? 0
        let mi = c.minute ?? 0
        let s = c.second ?? 0
        let dStr = "\(y)-\(twoDigit(mo))-\(twoDigit(d))"
        let tStr = "\(twoDigit(h))-\(twoDigit(mi))-\(twoDigit(s))"
        var slug = ""
        slug.reserveCapacity(app.utf8.count)
        for ch in app.lowercased() {
            if ch == " " {
                slug.append("-")
            } else if ch.isLetter || ch.isNumber || ch == "-" {
                slug.append(ch)
            }
        }
        return template
            .replacingOccurrences(of: "{date}", with: dStr)
            .replacingOccurrences(of: "{time}", with: tStr)
            .replacingOccurrences(of: "{app}", with: slug.isEmpty ? "capture" : slug)
            .replacingOccurrences(of: "{ext}", with: ext)
    }

    @inline(__always)
    private static func twoDigit(_ v: Int) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }

    public func allEntries() -> [VaultEntry] {
        lock.withLock { entries }
    }

    public func entry(withId id: String) -> VaultEntry? {
        lock.withLock { entries.first { $0.id == id } }
    }

    @discardableResult
    public func recordEntry(
        fileName: String,
        filePath: String? = nil,
        mediaType: MediaType,
        width: Int,
        height: Int,
        byteCount: Int,
        appName: String,
        ocrText: String,
        providerId: StorageProviderId = .local,
        uploadStatus: String? = nil,
        tags: [String] = []
    ) throws -> VaultEntry {
        try lock.withLock {
            let entry = VaultEntry(
                id: UUID().uuidString,
                fileName: fileName,
                filePath: filePath,
                mediaType: mediaType,
                width: width,
                height: height,
                byteCount: byteCount,
                appName: appName,
                ocrText: ocrText,
                providerId: providerId,
                uploadStatus: uploadStatus ?? (providerId == .local ? "Local Only" : providerId.rawValue),
                tags: tags,
                createdAtISO: Date().formatted(.iso8601)
            )
            entries.insert(entry, at: 0)
            try persistLocked()
            return entry
        }
    }

    public func search(query: String, mediaType: MediaType?, providerId: StorageProviderId?) -> [VaultEntry] {
        lock.withLock {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return entries.filter { e in
                if let mt = mediaType, e.mediaType != mt { return false }
                if let pid = providerId, e.providerId != pid { return false }
                guard !q.isEmpty else { return true }
                return e.fileName.lowercased().contains(q)
                    || e.appName.lowercased().contains(q)
                    || e.ocrText.lowercased().contains(q)
                    || e.tags.contains { $0.lowercased().contains(q) }
            }
        }
    }

    public func addTags(_ newTags: [String], toEntryId id: String) throws {
        try lock.withLock {
            guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
            var set = Set(entries[idx].tags)
            for t in newTags where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                set.insert(t.lowercased())
            }
            entries[idx].tags = Array(set).sorted()
            try persistLocked()
        }
    }

    public func removeEntry(withId id: String) throws -> Bool {
        try lock.withLock {
            guard let idx = entries.firstIndex(where: { $0.id == id }) else { return false }
            let removed = entries.remove(at: idx)
            if let p = removed.filePath {
                let url = URL(fileURLWithPath: p)
                if FileManager.default.fileExists(atPath: p) {
                    try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }
            }
            try persistLocked()
            return true
        }
    }

    private func loadLocked() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([VaultEntry].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func persistLocked() throws {
        let data = try JSONEncoder().encode(entries)
        try data.write(to: indexURL, options: .atomic)
    }
}
