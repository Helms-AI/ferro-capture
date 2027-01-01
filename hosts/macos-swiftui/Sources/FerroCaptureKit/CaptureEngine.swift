import AppKit
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import os
@preconcurrency import ScreenCaptureKit
import Vision

// MARK: - Vision Detection Contracts (Top-Left Normalized [0, 1])

public struct DetectedPiiRegion: Codable, Sendable, Equatable {
    public let kind: PiiKind
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let maskedPreview: String

    public init(kind: PiiKind, x: Double, y: Double, width: Double, height: Double, maskedPreview: String) {
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.maskedPreview = maskedPreview
    }
}

public struct CalloutAnchor: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let label: String

    public init(x: Double, y: Double, width: Double, height: Double, label: String) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.label = label
    }
}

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

    /// Pure testable filter returning IDs of windows matching any enabled `LivePrivacyRule`.
    public static func matchingPrivacyWindowIDs(
        windows: [WindowDescriptor],
        rules: [LivePrivacyRule]
    ) -> [CGWindowID] {
        guard rules.contains(where: \.enabled) else { return [] }
        return windows.compactMap { win in
            guard LivePrivacyEngine.shouldMaskWindow(title: win.title, ownerName: win.ownerName, rules: rules) != nil else {
                return nil
            }
            return CGWindowID(win.id)
        }
    }

    /// Returns on-screen `CGWindowID`s that match active `LivePrivacyRule`s.
    public static func excludedWindowIDs(for rules: [LivePrivacyRule]) -> [CGWindowID] {
        guard rules.contains(where: \.enabled) else { return [] }
        return matchingPrivacyWindowIDs(windows: listWindows(limit: 200), rules: rules)
    }

    /// Fast 16×16 downsample returning the average/dominant `#rrggbb` color of an image file, or `nil` if unreadable.
    public static func sampleDominantHex(at url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        let dim = 16
        let bytesPerRow = dim * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * dim)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: dim,
                  height: dim,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))
        var totalR: UInt64 = 0
        var totalG: UInt64 = 0
        var totalB: UInt64 = 0
        let count = UInt64(dim * dim)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            totalR += UInt64(pixels[i])
            totalG += UInt64(pixels[i + 1])
            totalB += UInt64(pixels[i + 2])
        }
        let r = Int((totalR / count) & 0xFF)
        let g = Int((totalG / count) & 0xFF)
        let b = Int((totalB / count) & 0xFF)
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Captures a display region to a PNG file using native macOS `screencapture -R x,y,w,h`.
    public static func captureRegionToFile(
        rect: CGRect,
        outputURL: URL,
        includeWindowShadow: Bool = true,
        includeCursor: Bool = false,
        playSound: Bool = false
    ) throws {
        let std = rect.standardized
        let x = Int(std.origin.x.rounded())
        let y = Int(std.origin.y.rounded())
        let w = max(1, Int(std.size.width.rounded()))
        let h = max(1, Int(std.size.height.rounded()))
        let parent = outputURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try runScreenCapture(
            outputURL: outputURL,
            mode: "region",
            region: "\(x),\(y),\(w),\(h)",
            includeWindowShadow: includeWindowShadow,
            includeCursor: includeCursor,
            playSound: playSound
        )
    }

    /// Captures an in-memory Retina snapshot of the specified (or main) display via `ScreenCaptureKit`.
    public static func captureDisplaySnapshot(
        displayID: CGDirectDisplayID? = nil,
        includeCursor: Bool = false,
        excludedWindowNumbers: [CGWindowID] = []
    ) async throws -> CGImage {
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
        let excludedSet = Set(excludedWindowNumbers)
        let excludedWindows = excludedSet.isEmpty ? [] : content.windows.filter { excludedSet.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((Double(display.width) * scale).rounded()))
        config.height = max(1, Int((Double(display.height) * scale).rounded()))
        config.showsCursor = includeCursor
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a specific screen-space rectangle directly into a `CGImage` via `ScreenCaptureKit`.
    public static func captureRegionImage(
        rect: CGRect,
        includeCursor: Bool = false,
        excludedWindowNumbers: [CGWindowID] = []
    ) async throws -> CGImage {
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
        let excludedSet = Set(excludedWindowNumbers)
        let excludedWindows = excludedSet.isEmpty ? [] : content.windows.filter { excludedSet.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: localX, y: localY, width: w, height: h)
        config.width = max(1, Int((w * scale).rounded()))
        config.height = max(1, Int((h * scale).rounded()))
        config.showsCursor = includeCursor
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a single window directly into a `CGImage` via `ScreenCaptureKit`.
    public static func captureWindowImage(
        windowID: Int,
        includeWindowShadow: Bool = true,
        includeCursor: Bool = false
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let targetID = CGWindowID(windowID)
        guard let scWindow = content.windows.first(where: { $0.windowID == targetID }) else {
            throw NSError(
                domain: "FerroCapture.ScreenCapture",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Window \(windowID) is no longer available"]
            )
        }
        let matchingDisplay = content.displays.first(where: { $0.frame.intersects(scWindow.frame) }) ?? content.displays.first
        let scale = matchingDisplay.flatMap { d in
            CGDisplayCopyDisplayMode(d.displayID).map {
                $0.width > 0 ? Double($0.pixelWidth) / Double($0.width) : 1.0
            }
        } ?? 2.0
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let widthPoints = max(1.0, Double(scWindow.frame.width))
        let heightPoints = max(1.0, Double(scWindow.frame.height))
        config.width = max(1, Int((widthPoints * max(1.0, scale)).rounded()))
        config.height = max(1, Int((heightPoints * max(1.0, scale)).rounded()))
        config.showsCursor = includeCursor
        config.ignoreShadowsSingleWindow = !includeWindowShadow
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Plays the macOS screenshot shutter sound without spawning `/usr/sbin/screencapture`.
    @MainActor
    public static func playShutterSound() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if let sound = NSSound(contentsOfFile: path, byReference: true) {
            sound.play()
        }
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

    /// Builds native macOS `screencapture` CLI arguments cleanly for region/display/window PNG output.
    public static func screenCaptureArguments(
        outputURL: URL,
        mode: String,
        region: String? = nil,
        windowId: Int? = nil,
        includeWindowShadow: Bool = true,
        includeCursor: Bool = false,
        playSound: Bool = false
    ) -> [String] {
        var args: [String] = []
        if !playSound {
            args.append("-x")
        }
        args.append(contentsOf: ["-t", "png"])
        if includeCursor {
            args.append("-C")
        }
        if mode == "window" && !includeWindowShadow {
            args.append("-o")
        }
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
        return args
    }

    /// Invokes native macOS `screencapture` CLI cleanly for region/display/window PNG output.
    public static func runScreenCapture(
        outputURL: URL,
        mode: String,
        region: String? = nil,
        windowId: Int? = nil,
        includeWindowShadow: Bool = true,
        includeCursor: Bool = false,
        playSound: Bool = false
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = screenCaptureArguments(
            outputURL: outputURL,
            mode: mode,
            region: region,
            windowId: windowId,
            includeWindowShadow: includeWindowShadow,
            includeCursor: includeCursor,
            playSound: playSound
        )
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

    /// Fast header-only pixel dimensions lookup (zero pixel decoding).
    public static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let rawH = props[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        let w = rawW.intValue
        let h = rawH.intValue
        guard w > 0, h > 0 else { return nil }
        if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
           (5...8).contains(orientation) {
            return (width: h, height: w)
        }
        return (width: w, height: h)
    }

    /// Detects exact bounding boxes of secrets/PII via offline Apple Vision OCR + `PiiScanner`.
    /// Returned coordinates are top-left normalized `[0, 1]` ready for `VectorAnnotation`.
    public static func detectPiiRegions(inImageURL url: URL) throws -> [DetectedPiiRegion] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "FerroCapture.Vision", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not load image at \(url.path)"])
        }
        return try detectPiiRegions(inCGImage: cg)
    }

    /// Detects exact bounding boxes of secrets/PII in a `CGImage` (top-left normalized `[0, 1]`).
    public static func detectPiiRegions(inCGImage cg: CGImage) throws -> [DetectedPiiRegion] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])

        var regions: [DetectedPiiRegion] = []
        let padX = 0.008
        let padY = 0.006

        for obs in req.results ?? [] {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string
            let scan = PiiScanner.scan(text: text)
            guard !scan.findings.isEmpty else { continue }

            for finding in scan.findings {
                var visionBox = obs.boundingBox
                let nsRange = NSRange(location: finding.location, length: finding.length)
                if let swiftRange = Range(nsRange, in: text),
                   let subObs = try? candidate.boundingBox(for: swiftRange) {
                    visionBox = subObs.boundingBox
                }
                // Vision uses bottom-left origin; convert to top-left normalized [0, 1].
                let nx = max(0.0, Double(visionBox.origin.x) - padX)
                let ny = max(0.0, 1.0 - Double(visionBox.origin.y + visionBox.size.height) - padY)
                let nw = min(1.0 - nx, max(0.04, Double(visionBox.size.width) + padX * 2))
                let nh = min(1.0 - ny, max(0.03, Double(visionBox.size.height) + padY * 2))
                let candidateRegion = DetectedPiiRegion(
                    kind: finding.kind,
                    x: nx,
                    y: ny,
                    width: nw,
                    height: nh,
                    maskedPreview: finding.maskedPreview
                )
                let overlapsExisting = regions.contains { existing in
                    abs(existing.x - candidateRegion.x) < 0.02 && abs(existing.y - candidateRegion.y) < 0.02
                }
                if !overlapsExisting {
                    regions.append(candidateRegion)
                }
            }
        }
        return regions.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    /// Detects prominent UI rectangle/text callout anchors via Apple Vision (top-left normalized `[0, 1]`),
    /// avoiding overlap with any existing annotations.
    public static func detectCalloutAnchorPoints(
        inImageURL url: URL,
        existing: [VectorAnnotation] = [],
        maxCount: Int = 3
    ) throws -> [CalloutAnchor] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "FerroCapture.Vision", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not load image at \(url.path)"])
        }
        return try detectCalloutAnchorPoints(inCGImage: cg, existing: existing, maxCount: maxCount)
    }

    /// Detects prominent UI callout anchors in a `CGImage` (top-left normalized `[0, 1]`).
    public static func detectCalloutAnchorPoints(
        inCGImage cg: CGImage,
        existing: [VectorAnnotation] = [],
        maxCount: Int = 3
    ) throws -> [CalloutAnchor] {
        let cap = max(1, maxCount)
        let rectReq = VNDetectRectanglesRequest()
        rectReq.maximumObservations = 10
        rectReq.minimumConfidence = 0.50
        rectReq.minimumSize = 0.08
        rectReq.minimumAspectRatio = 0.25

        let textReq = VNRecognizeTextRequest()
        textReq.recognitionLevel = .fast
        textReq.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([rectReq, textReq])

        var candidates: [CalloutAnchor] = []
        for rectObs in rectReq.results ?? [] {
            let b = rectObs.boundingBox
            let nx = max(0.02, min(0.92, Double(b.origin.x)))
            let ny = max(0.02, min(0.90, 1.0 - Double(b.origin.y + b.size.height)))
            let nw = max(0.05, min(0.96 - nx, Double(b.size.width)))
            let nh = max(0.05, min(0.96 - ny, Double(b.size.height)))
            candidates.append(CalloutAnchor(x: nx, y: ny, width: nw, height: nh, label: "Region"))
        }

        for textObs in textReq.results ?? [] {
            guard let top = textObs.topCandidates(1).first else { continue }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 4, trimmed.count <= 48 else { continue }
            let b = textObs.boundingBox
            let nx = max(0.02, min(0.90, Double(b.origin.x)))
            let ny = max(0.02, min(0.90, 1.0 - Double(b.origin.y + b.size.height)))
            let nw = max(0.05, min(0.96 - nx, Double(b.size.width)))
            let nh = max(0.04, min(0.96 - ny, Double(b.size.height)))
            candidates.append(CalloutAnchor(x: nx, y: ny, width: nw, height: nh, label: trimmed))
        }

        func overlaps(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Bool {
            abs(ax - bx) < 0.08 && abs(ay - by) < 0.08
        }

        var chosen: [CalloutAnchor] = []
        for cand in candidates.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            let hitsExisting = existing.contains { overlaps(cand.x, cand.y, $0.x, $0.y) }
            let hitsChosen = chosen.contains { overlaps(cand.x, cand.y, $0.x, $0.y) }
            if !hitsExisting && !hitsChosen {
                chosen.append(cand)
                if chosen.count >= cap { break }
            }
        }
        return chosen
    }

    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Local Vault Store

public enum VaultCatalogError: LocalizedError, Equatable, Sendable {
    case notFound, staleRevision, linkedOriginal, invalidCatalog, invalidMetadata, invalidFileName

    public var errorDescription: String? {
        switch self {
        case .notFound: return "This capture is no longer in the Vault."
        case .staleRevision: return "The capture changed. Review it before trying again."
        case .linkedOriginal: return "This file is linked or shared. Remove it from the Vault only."
        case .invalidCatalog: return "The Vault catalog could not be verified."
        case .invalidMetadata: return "Check the recording duration and transcript times."
        case .invalidFileName: return "Choose a filename without directory separators."
        }
    }
}

public final class LocalVaultStore: Sendable {
    public typealias TrashHandler = @Sendable (URL) throws -> Void
    public let rootDirectory: URL
    public let ftsIndexURL: URL
    private let ftsIndex: VaultIndexFts5
    private let moveToTrash: TrashHandler
    public var changeVersion: Int64 { ftsIndex.changeVersion }

    private static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return cal
    }()

    public static func resolvedRoot(
        explicit: URL? = nil,
        stateDirectory: URL = StorageProviderCatalog.defaultStateDirectory()
    ) -> URL {
        if let explicit { return explicit }
        guard let path = AppSettingsStore(stateDirectory: stateDirectory).load().localVaultPath,
              !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return stateDirectory }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    public init(
        rootDirectory: URL? = nil,
        moveToTrash: @escaping TrashHandler = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws {
        let base = Self.resolvedRoot(explicit: rootDirectory)
        self.rootDirectory = base
        self.moveToTrash = moveToTrash
        self.ftsIndexURL = base.appendingPathComponent("vault-index.sqlite")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.ftsIndex = try VaultIndexFts5(databaseURL: ftsIndexURL)
        try ftsIndex.migrateCatalog(legacyURL: base.appendingPathComponent("vault-index.json")) { legacy in
            var entry = legacy
            entry.isLinked = legacy.isLinked || legacy.tags.contains("watch-folder")
                || !Self.isOwned(path: legacy.filePath, root: base)
            return entry
        }
    }

    private static func isOwned(path: String?, root: URL) -> Bool {
        guard let path else { return true }
        let file = URL(fileURLWithPath: path)
        let directory = root.standardizedFileURL.resolvingSymlinksInPath()
        return file.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(directory.path + "/")
    }

    /// Zero-copy direct `CGImage` handoff into the bounded memory pool.
    public static func handoffDirectImage(
        _ image: CGImage,
        key: String,
        pool: CaptureMemoryPool = .shared
    ) {
        pool.storeDirectImage(image, key: key)
    }

    public static func fetchDirectImage(
        key: String,
        pool: CaptureMemoryPool = .shared
    ) -> CGImage? {
        pool.fetchDirectImage(key: key)
    }

    public func findNearDuplicates(maxDistance: Int = 6, restrictedTo ids: Set<String>? = nil) -> [DuplicateCluster] {
        ftsIndex.findNearDuplicates(maxDistance: maxDistance, restrictedTo: ids)
    }

    public func hashRecord(forEntryId id: String) -> IndexedVaultHashRecord? {
        ftsIndex.hashRecord(forId: id)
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
        ftsIndex.catalogEntries()
    }

    public func entry(withId id: String) -> VaultEntry? {
        ftsIndex.catalogEntry(id: id)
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
        tags: [String] = [],
        windowTitle: String = "",
        imageForHash: CGImage? = nil,
        durationSec: Double? = nil,
        sessionName: String? = nil,
        isLinked: Bool = false
    ) throws -> VaultEntry {
        let entry = VaultEntry(
            id: UUID().uuidString, fileName: fileName, filePath: filePath, mediaType: mediaType,
            width: width, height: height, byteCount: byteCount, appName: appName, ocrText: ocrText,
            providerId: providerId, uploadStatus: uploadStatus ?? (providerId == .local ? "Local Only" : providerId.rawValue),
            tags: tags, createdAtISO: Date().formatted(.iso8601), sessionName: sessionName.flatMap(Self.nonempty),
            durationSec: durationSec, isLinked: isLinked || !Self.isOwned(path: filePath, root: rootDirectory),
            windowTitle: windowTitle
        )
        try Self.validateTimes(entry)
        let hash: IndexedVaultHashRecord?
        if let imageForHash {
            hash = IndexedVaultHashRecord(id: entry.id, dhash: PerceptualHash.dHash(of: imageForHash),
                                          width: imageForHash.width, height: imageForHash.height)
        } else if mediaType == .image, let filePath,
                  let dhash = PerceptualHash.dHash(atURL: URL(fileURLWithPath: filePath)) {
            hash = IndexedVaultHashRecord(id: entry.id, dhash: dhash, width: width, height: height)
        } else {
            hash = nil
        }
        try ftsIndex.insert(entry, hash: hash)
        return entry
    }

    public func search(query: String, mediaType: MediaType?, providerId: StorageProviderId?) -> [VaultEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = allEntries().filter {
            (mediaType == nil || mediaType == $0.mediaType) && (providerId == nil || providerId == $0.providerId)
        }
        guard !trimmed.isEmpty else { return entries }
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var matches = ftsIndex.searchIds(query: trimmed).compactMap { byID[$0] }
        let seen = Set(matches.map(\.id))
        // Preserve partial words and punctuation that FTS tokenization omits.
        for entry in entries where !seen.contains(entry.id) {
            if entry.fileName.localizedCaseInsensitiveContains(trimmed)
                || entry.appName.localizedCaseInsensitiveContains(trimmed)
                || entry.windowTitle.localizedCaseInsensitiveContains(trimmed)
                || entry.searchableText.localizedCaseInsensitiveContains(trimmed)
                || entry.tags.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }) {
                matches.append(entry)
            }
        }
        return matches
    }

    private static func nonempty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedTags(_ values: [String]) -> [String] {
        Array(Set(values.compactMap { nonempty($0)?.lowercased() })).sorted()
    }

    private static func validateTimes(_ entry: VaultEntry) throws {
        if let duration = entry.durationSec, !duration.isFinite || duration < 0 {
            throw VaultCatalogError.invalidMetadata
        }
        for cue in entry.transcript {
            guard cue.startSec.isFinite, cue.endSec.isFinite, cue.startSec >= 0, cue.endSec >= cue.startSec else {
                throw VaultCatalogError.invalidMetadata
            }
        }
    }

    public func addTags(_ newTags: [String], toEntryId id: String, expectedRevision: Int? = nil) throws {
        _ = try ftsIndex.update(id: id, expectedRevision: expectedRevision) { entry in
            entry.tags = Self.normalizedTags(entry.tags + newTags)
        }
    }

    /// Omitted fields stay untouched. Pass an empty string to remove a title, session or link.
    @discardableResult
    public func updateDetails(
        id: String,
        expectedRevision: Int? = nil,
        displayTitle: String? = nil,
        notes: String? = nil,
        tags: [String]? = nil,
        isKept: Bool? = nil,
        sessionName: String? = nil,
        transcript: [VaultTranscriptCue]? = nil,
        durationSec: Double? = nil,
        providerId: StorageProviderId? = nil,
        uploadStatus: String? = nil,
        shareLink: String? = nil,
        ocrText: String? = nil
    ) throws -> VaultEntry {
        try ftsIndex.update(id: id, expectedRevision: expectedRevision) { entry in
            if let displayTitle { entry.displayTitle = Self.nonempty(displayTitle) }
            if let notes { entry.notes = notes }
            if let tags { entry.tags = Self.normalizedTags(tags) }
            if let isKept { entry.isKept = isKept }
            if let sessionName { entry.sessionName = Self.nonempty(sessionName) }
            if let transcript { entry.transcript = transcript }
            if let durationSec { entry.durationSec = durationSec }
            if let providerId, providerId != entry.providerId {
                entry.providerId = providerId
                entry.shareLink = nil
                entry.uploadStatus = providerId == .local ? "Local Only" : "Pending"
            }
            if let uploadStatus { entry.uploadStatus = uploadStatus }
            if let shareLink { entry.shareLink = Self.nonempty(shareLink) }
            if let ocrText { entry.ocrText = ocrText }
            try Self.validateTimes(entry)
        }
    }

    @discardableResult
    public func removeEntry(
        withId id: String, deleteFile: Bool = true, permanent: Bool = false, expectedRevision: Int? = nil
    ) throws -> Bool {
        try ftsIndex.remove(id: id, expectedRevision: expectedRevision, deleteFile: deleteFile) { entry in
            guard let path = entry.filePath else { return }
            let file = URL(fileURLWithPath: path)
            guard Self.isOwned(path: path, root: rootDirectory),
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw VaultCatalogError.linkedOriginal
            }
            if permanent { try FileManager.default.removeItem(at: file) }
            else { try moveToTrash(file) }
        }
    }

    /// Exclusive creation also handles races between a running agent and the app.
    public static func saveUnique(_ data: Data, fileName: String, in directory: URL) throws -> URL {
        try uniqueDestination(fileName: fileName, in: directory) { url in
            try data.write(to: url, options: .withoutOverwriting)
        }
    }

    /// Plans an unused output for a media writer. The writer must still refuse
    /// replacement if another process creates the file first.
    public func mediaURL(fileName: String) throws -> URL {
        try Self.availableMediaURL(fileName: fileName, in: rootDirectory)
    }

    static func availableMediaURL(fileName: String, in directory: URL) throws -> URL {
        try uniqueDestination(fileName: fileName, in: directory) { url in
            if FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileWriteFileExists) }
        }
    }

    /// Publish a finalized movie on the same volume without replacing a file
    /// created after recording began, even by another process.
    static func publishMedia(_ source: URL, to destination: URL) throws -> URL {
        try uniqueDestination(fileName: destination.lastPathComponent, in: destination.deletingLastPathComponent()) { url in
            guard renamex_np(source.path, url.path, UInt32(RENAME_EXCL)) != 0 else { return }
            let code = errno
            if code == EEXIST { throw CocoaError(.fileWriteFileExists) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private static func uniqueDestination(fileName: String, in directory: URL, write: (URL) throws -> Void) throws -> URL {
        guard !fileName.isEmpty, fileName != ".", fileName != "..",
              !fileName.contains("/"), !fileName.contains("\0") else { throw VaultCatalogError.invalidFileName }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let desired = directory.appendingPathComponent(fileName)
        let stem = desired.deletingPathExtension().lastPathComponent
        let ext = desired.pathExtension.isEmpty ? "" : "." + desired.pathExtension
        var candidate = desired
        var number = 1
        while true {
            do {
                try write(candidate)
                return candidate
            } catch CocoaError.fileWriteFileExists {
                number += 1
                candidate = directory.appendingPathComponent("\(stem)-\(number)\(ext)")
            }
        }
    }
}
