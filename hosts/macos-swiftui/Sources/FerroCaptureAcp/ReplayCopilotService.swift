import AVFoundation
import CoreGraphics
import FerroCaptureKit
import Foundation
import Vision

// MARK: - Live Co-Pilot Mode on Rolling Replay Buffer (#20)

public struct ReplayKeyframeSummary: Codable, Sendable, Equatable {
    public let timestampSec: Double
    public let ocrText: String
    public let errorLines: [String]
    public let deltaScore: Double

    public init(timestampSec: Double, ocrText: String, errorLines: [String], deltaScore: Double) {
        self.timestampSec = timestampSec
        self.ocrText = ocrText
        self.errorLines = errorLines
        self.deltaScore = deltaScore
    }
}

public struct ReplayCopilotResult: Sendable, Equatable {
    public let summary: String
    public let errorLines: [String]
    public let keyframesAnalyzed: Int
    public let usedOfflineFallback: Bool
    public let proposals: [FerroCaptureProposal]
    public let modelLabel: String
    public let transportUsed: AcpTransportKind
    public let redactedPiiCount: Int
    public let keyframes: [ReplayKeyframeSummary]

    public init(
        summary: String,
        errorLines: [String],
        keyframesAnalyzed: Int,
        usedOfflineFallback: Bool,
        proposals: [FerroCaptureProposal],
        modelLabel: String = "Offline Vision & Regex",
        transportUsed: AcpTransportKind = .localDeterministic,
        redactedPiiCount: Int = 0,
        keyframes: [ReplayKeyframeSummary] = []
    ) {
        self.summary = summary
        self.errorLines = errorLines
        self.keyframesAnalyzed = keyframesAnalyzed
        self.usedOfflineFallback = usedOfflineFallback
        self.proposals = proposals
        self.modelLabel = modelLabel
        self.transportUsed = transportUsed
        self.redactedPiiCount = redactedPiiCount
        self.keyframes = keyframes
    }
}

public enum ReplayCopilotService {
    public static let maxKeyframes = 6
    private static let candidateSampleCount = 12

    private static let errorPatterns: [NSRegularExpression] = {
        let patterns = [
            #"(?i)\b(?:fatal error|error|exception|panic|traceback|segfault|crash|assertion failed|unhandled|failed)\b"#,
            #"(?i)\bhttp\s+[45]\d{2}\b"#,
            #"(?i)\bstatus(?:\s+code)?[:=]\s*[45]\d{2}\b"#,
            #"(?i)\berrno\b"#,
            #"\b[A-Za-z0-9_./\-]+\.(?:swift|rs|py|ts|js|go|cs|ferro):\d+"#,
            #"^\s*at\s+[A-Za-z0-9_.$]+\("#,
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    /// Analyzes the trailing `lastSeconds` of a rolling replay MP4/MOV video buffer:
    /// extracts up to 6 evenly spaced + high-visual-delta keyframes, runs offline Vision OCR,
    /// identifies error/exception/stacktrace lines, scrubs all PII via `PiiScanner`, and calls
    /// `AiAssistService.runWithProvider` respecting `offlineOnly`.
    public static func analyzeReplay(
        videoURL: URL,
        lastSeconds: Double = 30,
        prompt: String = "What just happened and why did it fail?",
        provider: AcpProbedProvider? = nil,
        offlineOnly: Bool = true
    ) async -> ReplayCopilotResult {
        let promptScan = PiiScanner.scan(text: prompt)
        var totalRedacted = promptScan.findings.count

        guard FileManager.default.fileExists(atPath: videoURL.path) else {
            return ReplayCopilotResult(
                summary: "Replay buffer video file was not found.",
                errorLines: [],
                keyframesAnalyzed: 0,
                usedOfflineFallback: true,
                proposals: [],
                redactedPiiCount: totalRedacted
            )
        }

        let asset = AVURLAsset(url: videoURL)
        let durationSec: Double
        do {
            let cmDuration = try await asset.load(.duration)
            durationSec = cmDuration.seconds.isFinite ? max(0.0, cmDuration.seconds) : 0.0
        } catch {
            durationSec = 0.0
        }

        guard durationSec > 0 else {
            return ReplayCopilotResult(
                summary: "Replay buffer has zero readable duration.",
                errorLines: [],
                keyframesAnalyzed: 0,
                usedOfflineFallback: true,
                proposals: [],
                redactedPiiCount: totalRedacted
            )
        }

        let windowLen = max(0.5, lastSeconds)
        let startSec = max(0.0, durationSec - windowLen)
        let span = max(0.01, durationSec - startSec)
        let sampleCount = min(candidateSampleCount, max(2, Int((span * 2.0).rounded())))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)

        var candidates: [(timestampSec: Double, image: CGImage, deltaScore: Double)] = []
        candidates.reserveCapacity(sampleCount)

        for i in 0..<sampleCount {
            let frac = sampleCount == 1 ? 0.0 : Double(i) / Double(sampleCount - 1)
            let ts = startSec + frac * span
            let cmTime = CMTime(seconds: ts, preferredTimescale: 600)
            guard let img = try? generator.copyCGImage(at: cmTime, actualTime: nil) else {
                continue
            }
            let delta = candidates.last.map { computeFrameDelta($0.image, img) } ?? 0.0
            candidates.append((timestampSec: ts, image: img, deltaScore: delta))
        }

        guard !candidates.isEmpty else {
            return ReplayCopilotResult(
                summary: "No frames could be extracted from the trailing replay window.",
                errorLines: [],
                keyframesAnalyzed: 0,
                usedOfflineFallback: true,
                proposals: [],
                redactedPiiCount: totalRedacted
            )
        }

        let selectedIndices = selectHighDeltaIndices(
            scores: candidates.map(\.deltaScore),
            maxCount: maxKeyframes
        )

        var keyframeSummaries: [ReplayKeyframeSummary] = []
        var allErrorLines: [String] = []
        var seenErrors = Set<String>()
        var contextLines: [String] = [
            "Window: trailing \(Int(min(durationSec, windowLen).rounded()))s (\(selectedIndices.count) keyframes analyzed)",
        ]

        for idx in selectedIndices {
            let item = candidates[idx]
            let rawOcr = recognizeText(in: item.image)
            let ocrScan = PiiScanner.scan(text: rawOcr)
            totalRedacted += ocrScan.findings.count

            let detectedErrors = detectErrorLines(in: ocrScan.redactedText)
            for line in detectedErrors {
                if seenErrors.insert(line).inserted {
                    allErrorLines.append(line)
                }
            }

            keyframeSummaries.append(ReplayKeyframeSummary(
                timestampSec: item.timestampSec,
                ocrText: ocrScan.redactedText,
                errorLines: detectedErrors,
                deltaScore: item.deltaScore
            ))

            let tsLabel = String(format: "%.1fs", item.timestampSec)
            let deltaLabel = String(format: "%.2f", item.deltaScore)
            let snippet = ocrScan.redactedText
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(240)
            contextLines.append("[\(tsLabel) | Δ=\(deltaLabel)] \(snippet.isEmpty ? "(no OCR text)" : String(snippet))")
        }

        if !allErrorLines.isEmpty {
            contextLines.append("")
            contextLines.append("Detected Error / Stacktrace Lines:")
            for line in allErrorLines.prefix(12) {
                contextLines.append("- \(line)")
            }
        }

        let compactBundle = contextLines.joined(separator: "\n")
        let response = await AiAssistService.runWithProvider(
            provider: provider,
            prompt: promptScan.redactedText,
            imageURL: nil,
            ocrContext: compactBundle,
            appName: "FerroCapture Replay Co-Pilot",
            allowProposals: true,
            offlineOnly: offlineOnly
        )

        let safeSummaryScan = PiiScanner.scan(text: response.visibleText)
        totalRedacted += safeSummaryScan.findings.count

        return ReplayCopilotResult(
            summary: safeSummaryScan.redactedText,
            errorLines: allErrorLines,
            keyframesAnalyzed: keyframeSummaries.count,
            usedOfflineFallback: response.usedOfflineFallback,
            proposals: response.proposals,
            modelLabel: response.modelLabel,
            transportUsed: response.transportUsed,
            redactedPiiCount: totalRedacted,
            keyframes: keyframeSummaries
        )
    }

    // MARK: - Pure Frame Delta, Sampling & Error Detection Helpers

    public static func detectErrorLines(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var hits: [String] = []
        var seen = Set<String>()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            let matched = errorPatterns.contains { $0.firstMatch(in: line, range: range) != nil }
            if matched && seen.insert(line).inserted {
                hits.append(line)
            }
        }
        return hits
    }

    /// Selects up to `maxCount` sorted indices combining evenly spaced anchors (first/last)
    /// and the highest visual-delta transitions.
    public static func selectHighDeltaIndices(scores: [Double], maxCount: Int) -> [Int] {
        guard !scores.isEmpty, maxCount > 0 else { return [] }
        if scores.count <= maxCount {
            return Array(0..<scores.count)
        }
        var chosen = Set<Int>()
        chosen.insert(0)
        chosen.insert(scores.count - 1)

        // Pick top visual-delta transition frames (up to half the remaining budget, at least 2).
        let rankedByDelta = scores.indices
            .filter { !chosen.contains($0) }
            .sorted { scores[$0] > scores[$1] }
        let deltaBudget = min(max(2, maxCount / 2), max(0, maxCount - chosen.count))
        for idx in rankedByDelta.prefix(deltaBudget) {
            if scores[idx] > 0.05 {
                chosen.insert(idx)
            }
        }

        // Fill remaining slots evenly across the timeline.
        if chosen.count < maxCount {
            let step = Double(scores.count - 1) / Double(max(1, maxCount - 1))
            for k in 0..<maxCount {
                guard chosen.count < maxCount else { break }
                let idx = min(scores.count - 1, Int((Double(k) * step).rounded()))
                chosen.insert(idx)
            }
        }
        // Fallback fill if rounding produced duplicates.
        if chosen.count < maxCount {
            for idx in scores.indices where chosen.count < maxCount {
                chosen.insert(idx)
            }
        }
        return chosen.sorted()
    }

    /// Computes normalized mean RGB pixel delta in `[0, 1]` between two frames using a 32×18 thumbnail.
    public static func computeFrameDelta(_ a: CGImage, _ b: CGImage) -> Double {
        guard let bufA = downsampleRGB(a), let bufB = downsampleRGB(b), bufA.count == bufB.count, !bufA.isEmpty else {
            return 0.0
        }
        var totalDiff = 0.0
        var count = 0
        for i in stride(from: 0, to: bufA.count, by: 4) {
            totalDiff += abs(Double(bufA[i]) - Double(bufB[i]))
            totalDiff += abs(Double(bufA[i + 1]) - Double(bufB[i + 1]))
            totalDiff += abs(Double(bufA[i + 2]) - Double(bufB[i + 2]))
            count += 3
        }
        guard count > 0 else { return 0.0 }
        return totalDiff / (Double(count) * 255.0)
    }

    // MARK: - Internal Helpers

    private static func downsampleRGB(_ image: CGImage, width: Int = 32, height: Int = 18) -> [UInt8]? {
        let cs = CGColorSpaceCreateDeviceRGB()
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &buf,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buf
    }

    private static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { obs in
            obs.topCandidates(1).first?.string
        }
        return lines.joined(separator: "\n")
    }
}
