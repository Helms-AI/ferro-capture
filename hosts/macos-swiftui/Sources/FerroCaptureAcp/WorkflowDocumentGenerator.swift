import AVFoundation
import CoreGraphics
import FerroCaptureKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 1-Click Recording -> Interactive SOP / PR Walkthrough / Bug Ticket (#18)

public enum WorkflowDocumentFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case sopGuide = "sop_guide"
    case prWalkthrough = "pr_walkthrough"
    case bugTicket = "bug_ticket"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .sopGuide: return "Interactive SOP Guide"
        case .prWalkthrough: return "PR Walkthrough"
        case .bugTicket: return "Bug Ticket"
        }
    }
}

public struct WorkflowStep: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { index }
    public let index: Int
    public let timestampSec: Double
    public let actionDescription: String
    public let transcriptText: String
    public let normX: Double
    public let normY: Double
    public let keyframePath: String?

    public init(
        index: Int,
        timestampSec: Double,
        actionDescription: String,
        transcriptText: String,
        normX: Double,
        normY: Double,
        keyframePath: String? = nil
    ) {
        self.index = index
        self.timestampSec = timestampSec
        self.actionDescription = actionDescription
        self.transcriptText = transcriptText
        self.normX = normX
        self.normY = normY
        self.keyframePath = keyframePath
    }
}

public struct GeneratedWorkflowDocument: Codable, Sendable, Equatable {
    public let format: WorkflowDocumentFormat
    public let markdown: String
    public let steps: [WorkflowStep]
    public let keyframePaths: [String]
    public let redactedPiiCount: Int

    public init(
        format: WorkflowDocumentFormat,
        markdown: String,
        steps: [WorkflowStep],
        keyframePaths: [String],
        redactedPiiCount: Int = 0
    ) {
        self.format = format
        self.markdown = markdown
        self.steps = steps
        self.keyframePaths = keyframePaths
        self.redactedPiiCount = redactedPiiCount
    }
}

public enum WorkflowDocumentGenerator {
    /// Generates paste-ready Markdown (SOP guide, PR walkthrough, or bug ticket) with optional
    /// step-badged keyframe PNGs extracted directly via `AVAssetImageGenerator` and rendered with
    /// `ImageStudioRenderer`. All text is scrubbed locally with `PiiScanner` (0 bytes sent to cloud).
    public static func generate(
        videoURL: URL?,
        telemetry: [CursorEvent],
        captions: [CaptionCue],
        format: WorkflowDocumentFormat,
        outputAssetsDir: URL? = nil,
        appName: String = "FerroCapture"
    ) async -> GeneratedWorkflowDocument {
        let sortedTelemetry = telemetry.sorted { $0.timestampSec < $1.timestampSec }
        let clicks = sortedTelemetry.filter { $0.kind == .click }

        // If no explicit clicks were captured, synthesize fallback steps from captions.
        let anchorTimestamps: [(timestamp: Double, normX: Double, normY: Double, action: String)]
        if !clicks.isEmpty {
            anchorTimestamps = clicks.enumerated().map { idx, click in
                let nextTs = (idx + 1 < clicks.count) ? clicks[idx + 1].timestampSec : Double.greatestFiniteMagnitude
                let keysBetween = sortedTelemetry
                    .filter { $0.kind == .keystroke && $0.timestampSec >= click.timestampSec && $0.timestampSec < nextTs }
                    .compactMap(\.keyLabel)
                let keyHint = keysBetween.isEmpty
                    ? ""
                    : " (typed \(keysBetween.count) key\(keysBetween.count == 1 ? "" : "s"))"
                let px = Int((click.normX * 100.0).rounded())
                let py = Int((click.normY * 100.0).rounded())
                return (click.timestampSec, click.normX, click.normY, "Click at (\(px)%, \(py)%)\(keyHint)")
            }
        } else if !captions.isEmpty {
            anchorTimestamps = captions.sorted { $0.startSec < $1.startSec }.map { cue in
                (cue.startSec, 0.08, 0.12, "Observe step")
            }
        } else {
            anchorTimestamps = []
        }

        let fm = FileManager.default
        if let dir = outputAssetsDir, !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var generator: AVAssetImageGenerator?
        if let videoURL, fm.fileExists(atPath: videoURL.path) {
            let asset = AVURLAsset(url: videoURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
            generator = gen
        }

        var totalRedacted = 0
        var steps: [WorkflowStep] = []
        var keyframePaths: [String] = []
        let safeAppNameScan = PiiScanner.scan(text: appName)
        totalRedacted += safeAppNameScan.findings.count
        let safeAppName = safeAppNameScan.redactedText

        for (idx, anchor) in anchorTimestamps.enumerated() {
            let stepIndex = idx + 1
            let rawTranscript = alignedTranscript(for: anchor.timestamp, cues: captions)
            let transcriptScan = PiiScanner.scan(text: rawTranscript)
            let actionScan = PiiScanner.scan(text: anchor.action)
            totalRedacted += transcriptScan.findings.count + actionScan.findings.count

            var savedKeyframePath: String?
            if let gen = generator, let dir = outputAssetsDir {
                if let frame = extractFrame(generator: gen, atSeconds: anchor.timestamp) {
                    let badged = renderStepBadgedFrame(
                        source: frame,
                        stepNumber: stepIndex,
                        normX: anchor.normX,
                        normY: anchor.normY
                    ) ?? frame
                    let outURL = dir.appendingPathComponent("step-\(stepIndex).png")
                    if writePng(badged, to: outURL) {
                        savedKeyframePath = outURL.path
                        keyframePaths.append(outURL.path)
                    }
                }
            }

            steps.append(WorkflowStep(
                index: stepIndex,
                timestampSec: anchor.timestamp,
                actionDescription: actionScan.redactedText,
                transcriptText: transcriptScan.redactedText,
                normX: anchor.normX,
                normY: anchor.normY,
                keyframePath: savedKeyframePath
            ))
        }

        let markdown = renderMarkdown(
            format: format,
            appName: safeAppName,
            steps: steps,
            redactedCount: totalRedacted
        )

        return GeneratedWorkflowDocument(
            format: format,
            markdown: markdown,
            steps: steps,
            keyframePaths: keyframePaths,
            redactedPiiCount: totalRedacted
        )
    }

    // MARK: - Internal Helpers

    private static func alignedTranscript(for timestampSec: Double, cues: [CaptionCue], windowSec: Double = 2.0) -> String {
        let matching = cues
            .filter { cue in
                (timestampSec >= cue.startSec - windowSec && timestampSec <= cue.endSec + windowSec)
            }
            .sorted { abs($0.startSec - timestampSec) < abs($1.startSec - timestampSec) }
        guard let best = matching.first else { return "" }
        return best.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractFrame(generator: AVAssetImageGenerator, atSeconds sec: Double) -> CGImage? {
        let time = CMTime(seconds: max(0.0, sec), preferredTimescale: 600)
        return try? generator.copyCGImage(at: time, actualTime: nil)
    }

    private static func renderStepBadgedFrame(
        source: CGImage,
        stepNumber: Int,
        normX: Double,
        normY: Double
    ) -> CGImage? {
        let badgeSize = 0.085
        let bx = max(0.01, min(0.99 - badgeSize, normX - badgeSize / 2.0))
        let by = max(0.01, min(0.99 - badgeSize, normY - badgeSize / 2.0))
        let badge = VectorAnnotation(
            kind: .stepBadge,
            x: bx,
            y: by,
            width: badgeSize,
            height: badgeSize,
            text: "\(stepNumber)",
            hexColor: "#dc2626"
        )
        let config = BeautifierConfig(
            backdrop: .obsidianFlat,
            padding: 0,
            cornerRadius: 0,
            shadowOpacity: 0,
            windowChrome: false
        )
        return ImageStudioRenderer.render(source: source, annotations: [badge], config: config)
    }

    private static func writePng(_ image: CGImage, to url: URL) -> Bool {
        guard let data = ImageStudioRenderer.encode(image, format: .png) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func formatTimestamp(_ sec: Double) -> String {
        let total = max(0, Int(sec.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private static func renderMarkdown(
        format: WorkflowDocumentFormat,
        appName: String,
        steps: [WorkflowStep],
        redactedCount: Int
    ) -> String {
        var lines: [String] = []

        switch format {
        case .sopGuide:
            lines.append("# SOP Guide — \(appName)")
            lines.append("")
            lines.append("- **Steps:** \(steps.count)")
            lines.append("- **PII / Secrets Redacted Locally:** \(redactedCount)")
            lines.append("- **Privacy:** 0 bytes sent to cloud")
            lines.append("")
            if steps.isEmpty {
                lines.append("_No interaction steps were recorded._")
            } else {
                for step in steps {
                    lines.append("## Step \(step.index) (`\(formatTimestamp(step.timestampSec))`)")
                    lines.append("")
                    lines.append(step.actionDescription)
                    if !step.transcriptText.isEmpty {
                        lines.append("")
                        lines.append("> \(step.transcriptText)")
                    }
                    if let path = step.keyframePath {
                        lines.append("")
                        lines.append("![Step \(step.index)](\(path))")
                    }
                    lines.append("")
                }
            }

        case .prWalkthrough:
            lines.append("## Summary")
            lines.append("")
            lines.append("Recorded walkthrough in **\(appName)** (\(steps.count) step(s), \(redactedCount) local redaction(s)).")
            lines.append("")
            lines.append("## Flow Walkthrough")
            lines.append("")
            if steps.isEmpty {
                lines.append("_No interaction steps were recorded._")
            } else {
                lines.append("| Step | Time | Action | Notes |")
                lines.append("| :--- | :--- | :--- | :--- |")
                for step in steps {
                    let note = step.transcriptText.isEmpty ? "—" : step.transcriptText.replacingOccurrences(of: "|", with: "\\|")
                    let action = step.actionDescription.replacingOccurrences(of: "|", with: "\\|")
                    lines.append("| \(step.index) | `\(formatTimestamp(step.timestampSec))` | \(action) | \(note) |")
                }
                lines.append("")
                for step in steps {
                    if let path = step.keyframePath {
                        lines.append("![Step \(step.index)](\(path))")
                        lines.append("")
                    }
                }
            }
            lines.append("## Verification Checklist")
            lines.append("")
            lines.append("- [ ] Visual output matches expected state across all steps")
            lines.append("- [ ] No sensitive tokens, emails, or internal hostnames exposed")
            lines.append("- [ ] Tests and CI checks green")

        case .bugTicket:
            lines.append("## Bug Report — \(appName)")
            lines.append("")
            lines.append("### Environment")
            lines.append("- **Application:** \(appName)")
            lines.append("- **Captured Steps:** \(steps.count)")
            lines.append("- **PII / Secrets Redacted:** \(redactedCount)")
            lines.append("")
            lines.append("### Steps to Reproduce")
            if steps.isEmpty {
                lines.append("1. _Attach recording telemetry or describe reproduction steps._")
            } else {
                for step in steps {
                    var line = "\(step.index). **[\(formatTimestamp(step.timestampSec))]** \(step.actionDescription)"
                    if !step.transcriptText.isEmpty {
                        line += " — \(step.transcriptText)"
                    }
                    lines.append(line)
                    if let path = step.keyframePath {
                        lines.append("   ![Step \(step.index)](\(path))")
                    }
                }
            }
            lines.append("")
            lines.append("### Expected Behavior")
            lines.append("- Action completes cleanly without errors.")
            lines.append("")
            lines.append("### Actual Behavior")
            if let last = steps.last, !last.transcriptText.isEmpty {
                lines.append("- \(last.transcriptText)")
            } else {
                lines.append("- _Describe observed failure here._")
            }
        }

        return lines.joined(separator: "\n")
    }
}
