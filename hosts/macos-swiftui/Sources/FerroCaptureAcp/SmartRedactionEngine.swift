import CoreGraphics
import FerroCaptureKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// MARK: - Smart Context-Aware Visual PII Redaction Models (#17)

public struct OcrBoxObservation: Codable, Sendable, Equatable {
    public let text: String
    /// Top-left normalized bounding box in `[0, 1]`.
    public let boundingBox: CGRect

    public init(text: String, boundingBox: CGRect) {
        self.text = text
        self.boundingBox = boundingBox
    }
}

public enum SmartRedactionCategory: String, Codable, Sendable, CaseIterable {
    case apiSecret = "api_secret"
    case email
    case ipv4
    case currencyBalance = "currency_balance"
    case internalHostname = "internal_hostname"
    case senderHeader = "sender_header"
    case ssn
    case creditCard = "credit_card"
    case phoneNumber = "phone_number"
    case customerColumn = "customer_column"
    case face
    case localVisionDetected = "local_vision_detected"

    public var displayLabel: String {
        switch self {
        case .apiSecret: return "API / Access Secret"
        case .email: return "Email Address"
        case .ipv4: return "IPv4 Address"
        case .currencyBalance: return "Currency / Balance"
        case .internalHostname: return "Internal Hostname"
        case .senderHeader: return "Sender / DM Header"
        case .ssn: return "SSN-like Identifier"
        case .creditCard: return "Payment Card"
        case .phoneNumber: return "Phone Number"
        case .customerColumn: return "Customer Table Cell"
        case .face: return "Face"
        case .localVisionDetected: return "Vision-Flagged Region"
        }
    }
}

public struct SmartRedactionBox: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    /// Top-left normalized rectangle clamped to `[0, 1]`.
    public let rect: CGRect
    public let category: SmartRedactionCategory
    public let confidence: Double
    public let label: String

    public init(
        id: String = UUID().uuidString,
        rect: CGRect,
        category: SmartRedactionCategory,
        confidence: Double,
        label: String
    ) {
        self.id = id
        self.rect = SmartRedactionEngine.clampNormalizedRect(rect)
        self.category = category
        self.confidence = max(0.0, min(1.0, confidence))
        self.label = label
    }

    public func toVectorAnnotation(id: String? = nil) -> VectorAnnotation {
        let clamped = SmartRedactionEngine.clampNormalizedRect(rect)
        return VectorAnnotation(
            id: id ?? self.id,
            kind: .blurRedact,
            x: Double(clamped.origin.x),
            y: Double(clamped.origin.y),
            width: Double(clamped.size.width),
            height: Double(clamped.size.height),
            text: label,
            hexColor: "#111827"
        )
    }
}

private struct VisionRedactionDTO: Decodable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let label: String?
    let confidence: Double?
}

private struct OllamaVisionRequest: Encodable, Sendable {
    struct Message: Encodable, Sendable {
        let role: String
        let content: String
        let images: [String]
    }
    let model: String
    let stream: Bool
    let messages: [Message]
}

private struct OllamaVisionResponse: Decodable, Sendable {
    struct Message: Decodable, Sendable {
        let content: String?
    }
    let message: Message?
}

// MARK: - Smart Context-Aware Visual PII Redaction Engine

public enum SmartRedactionEngine {
    private struct CompiledPattern: @unchecked Sendable {
        let category: SmartRedactionCategory
        let regex: NSRegularExpression
        let confidence: Double
        let validateMatch: (@Sendable (String) -> Bool)?
    }

    private static let contextPatterns: [CompiledPattern] = {
        let defs: [(SmartRedactionCategory, String, Double, (@Sendable (String) -> Bool)?)] = [
            // Currency balances like $12,450.00, €900.50, £42,000, USD 1,234.56
            (.currencyBalance, #"(?:[$€£]\s?\d{1,3}(?:,\d{3})*(?:\.\d{2})?|(?:USD|EUR|GBP)\s+\d{1,3}(?:,\d{3})*(?:\.\d{2})?)"#, 0.88, nil),
            // Internal hostnames (*.internal, *.corp, *.local, *.lan, *.intranet)
            (.internalHostname, #"\b[a-zA-Z0-9][a-zA-Z0-9._\-]*\.(?:internal|corp|local|lan|intranet)(?::\d{2,5})?\b"#, 0.90, nil),
            // Email / DM sender headers
            (.senderHeader, #"(?i)\b(?:from|to|cc|bcc|reply-to|sender)\s*:\s*\S+"#, 0.84, nil),
            // SSN-like pattern (NNN-NN-NNNN)
            (.ssn, #"\b(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}\b"#, 0.95, nil),
            // Payment card candidates validated with Luhn check
            (.creditCard, #"\b(?:\d[ -]?){13,19}\b"#, 0.94, { raw in
                let digits = raw.filter(\.isNumber)
                return digits.count >= 13 && digits.count <= 19 && passesLuhn(digits)
            }),
            // Phone numbers
            (.phoneNumber, #"(?:\+\d{1,3}[\s.\-]?)?\(?\d{3}\)?[\s.\-]\d{3}[\s.\-]\d{4}\b"#, 0.80, nil),
        ]
        return defs.compactMap { category, pattern, conf, validator in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return CompiledPattern(category: category, regex: regex, confidence: conf, validateMatch: validator)
        }
    }()

    private static let sensitiveHeaderKeywords: Set<String> = [
        "customer", "client", "account", "email", "phone", "ssn",
        "balance", "salary", "address", "card", "owner", "contact", "billing",
    ]

    /// Runs local Vision OCR returning top-left normalized `[0, 1]` boxes.
    public static func recognizeOcrBoxes(in image: CGImage) -> [OcrBoxObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        var out: [OcrBoxObservation] = []
        for obs in request.results ?? [] {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // Convert Vision bottom-left origin to top-left normalized [0, 1].
            let b = obs.boundingBox
            let topLeft = CGRect(
                x: b.origin.x,
                y: 1.0 - b.origin.y - b.size.height,
                width: b.size.width,
                height: b.size.height
            )
            out.append(OcrBoxObservation(text: text, boundingBox: clampNormalizedRect(topLeft)))
        }
        return out
    }

    /// Analyzes an image and OCR observations for PII, secrets, sensitive context, optional faces,
    /// and optional local Ollama vision boxes. Never logs or embeds raw secret values in labels.
    public static func analyze(
        image: CGImage,
        ocrObservations: [OcrBoxObservation],
        detectFaces: Bool = false,
        useLocalVisionModel: String? = nil
    ) async -> [SmartRedactionBox] {
        var candidates: [SmartRedactionBox] = []

        // 1. Precompiled PiiScanner regex hits
        for obs in ocrObservations {
            let scan = PiiScanner.scan(text: obs.text)
            for finding in scan.findings {
                let category = mapPiiKind(finding.kind)
                let rect = paddedRect(obs.boundingBox)
                candidates.append(SmartRedactionBox(
                    rect: rect,
                    category: category,
                    confidence: 0.96,
                    label: category.displayLabel
                ))
            }

            // 2. Context-aware heuristics (currency, internal hosts, sender headers, SSN, cards, phones)
            let fullRange = NSRange(obs.text.startIndex..<obs.text.endIndex, in: obs.text)
            for rule in contextPatterns {
                let matches = rule.regex.matches(in: obs.text, range: fullRange)
                guard !matches.isEmpty else { continue }
                for match in matches {
                    guard let range = Range(match.range, in: obs.text) else { continue }
                    let matchedText = String(obs.text[range])
                    if let validator = rule.validateMatch, !validator(matchedText) {
                        continue
                    }
                    candidates.append(SmartRedactionBox(
                        rect: paddedRect(obs.boundingBox),
                        category: rule.category,
                        confidence: rule.confidence,
                        label: rule.category.displayLabel
                    ))
                }
            }
        }

        // 3. Customer / sensitive table column detection
        candidates.append(contentsOf: detectSensitiveTableColumns(in: ocrObservations))

        // 4. Opt-in offline face detection
        if detectFaces {
            candidates.append(contentsOf: detectFaceBoxes(in: image))
        }

        // 5. Optional local Ollama vision pass (strictly localhost 127.0.0.1, fails silently if offline)
        if let model = useLocalVisionModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            let visionBoxes = await runLocalOllamaVisionPass(image: image, model: model)
            candidates.append(contentsOf: visionBoxes)
        }

        return deduplicate(candidates)
            .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
    }

    public static func passesLuhn(_ digits: String) -> Bool {
        let chars = digits.filter(\.isNumber)
        guard chars.count >= 13 && chars.count <= 19 else { return false }
        var sum = 0
        var shouldDouble = false
        for ch in chars.reversed() {
            guard let digit = ch.wholeNumberValue else { return false }
            if shouldDouble {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
            shouldDouble.toggle()
        }
        return sum % 10 == 0
    }

    public static func clampNormalizedRect(_ rect: CGRect) -> CGRect {
        let x = max(0.0, min(0.99, rect.origin.x))
        let y = max(0.0, min(0.99, rect.origin.y))
        let w = max(0.01, min(1.0 - x, rect.size.width))
        let h = max(0.01, min(1.0 - y, rect.size.height))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: - Internal Detectors

    private static func mapPiiKind(_ kind: PiiKind) -> SmartRedactionCategory {
        switch kind {
        case .apiKey, .awsKey, .githubToken, .bearerToken: return .apiSecret
        case .email: return .email
        case .ipv4: return .ipv4
        }
    }

    private static func detectSensitiveTableColumns(in observations: [OcrBoxObservation]) -> [SmartRedactionBox] {
        guard observations.count >= 3 else { return [] }
        var headers: [OcrBoxObservation] = []
        for obs in observations {
            let trimmed = obs.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Skip key-value form lines (e.g., "SSN: 123-45-6789", "Balance: $12,450.00")
            if trimmed.contains(":") { continue }
            let tokens = trimmed.lowercased().split { !$0.isLetter }
            let isKeywordHeader = tokens.contains { sensitiveHeaderKeywords.contains(String($0)) }
                && tokens.count <= 3
            guard isKeywordHeader else { continue }
            // Require at least one sibling header cell on the same horizontal row so isolated headings
            // don't turn unrelated paragraphs below into false-positive table cells.
            let hasRowSibling = observations.contains { other in
                other.boundingBox != obs.boundingBox
                    && abs(other.boundingBox.minY - obs.boundingBox.minY) <= 0.025
                    && abs(other.boundingBox.minX - obs.boundingBox.minX) >= 0.08
                    && !other.text.contains(":")
            }
            if hasRowSibling {
                headers.append(obs)
            }
        }
        guard !headers.isEmpty else { return [] }

        var hits: [SmartRedactionBox] = []
        for header in headers {
            let headerLeft = header.boundingBox.minX
            let headerBottom = header.boundingBox.maxY
            for cell in observations {
                guard cell.boundingBox.minY > headerBottom + 0.005 else { continue }
                guard cell.boundingBox.minY - headerBottom <= 0.65 else { continue }
                let xAligned = abs(cell.boundingBox.minX - headerLeft) <= 0.08
                if xAligned {
                    hits.append(SmartRedactionBox(
                        rect: paddedRect(cell.boundingBox),
                        category: .customerColumn,
                        confidence: 0.78,
                        label: SmartRedactionCategory.customerColumn.displayLabel
                    ))
                }
            }
        }
        return hits
    }

    private static func detectFaceBoxes(in image: CGImage) -> [SmartRedactionBox] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map { face in
            let b = face.boundingBox
            let topLeft = CGRect(
                x: b.origin.x,
                y: 1.0 - b.origin.y - b.size.height,
                width: b.size.width,
                height: b.size.height
            )
            return SmartRedactionBox(
                rect: paddedRect(topLeft),
                category: .face,
                confidence: Double(face.confidence),
                label: SmartRedactionCategory.face.displayLabel
            )
        }
    }

    private static func runLocalOllamaVisionPass(image: CGImage, model: String) async -> [SmartRedactionBox] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/chat"),
              let jpegData = encodeJpeg(image) else {
            return []
        }
        let prompt = """
        Identify sensitive PII, secrets, faces, or account balances visible in this screenshot.
        Return ONLY a JSON array of objects with top-left normalized [0,1] fields:
        [{"x":0.1,"y":0.2,"width":0.3,"height":0.05,"label":"Sensitive item","confidence":0.8}]
        Return [] if none. Never echo secret values in label.
        """
        let body = OllamaVisionRequest(
            model: model,
            stream: false,
            messages: [
                .init(role: "user", content: prompt, images: [jpegData.base64EncodedString()])
            ]
        )
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONEncoder().encode(body)
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            let decoded = try JSONDecoder().decode(OllamaVisionResponse.self, from: data)
            guard let content = decoded.message?.content,
                  let start = content.firstIndex(of: "["),
                  let end = content.lastIndex(of: "]"),
                  start <= end,
                  let jsonData = String(content[start...end]).data(using: .utf8) else {
                return []
            }
            let items = try JSONDecoder().decode([VisionRedactionDTO].self, from: jsonData)
            return items.map { dto in
                let rawLabel = dto.label ?? SmartRedactionCategory.localVisionDetected.displayLabel
                let safeLabel = PiiScanner.scan(text: rawLabel).redactedText
                return SmartRedactionBox(
                    rect: CGRect(x: dto.x, y: dto.y, width: dto.width, height: dto.height),
                    category: .localVisionDetected,
                    confidence: dto.confidence ?? 0.72,
                    label: safeLabel.isEmpty ? SmartRedactionCategory.localVisionDetected.displayLabel : safeLabel
                )
            }
        } catch {
            return []
        }
    }

    private static func encodeJpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func paddedRect(_ rect: CGRect, padX: Double = 0.006, padY: Double = 0.004) -> CGRect {
        clampNormalizedRect(CGRect(
            x: rect.origin.x - padX,
            y: rect.origin.y - padY,
            width: rect.size.width + padX * 2,
            height: rect.size.height + padY * 2
        ))
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull && !inter.isEmpty else { return 0.0 }
        let interArea = Double(inter.width * inter.height)
        let unionArea = Double(a.width * a.height + b.width * b.height) - interArea
        guard unionArea > 0 else { return 0.0 }
        return interArea / unionArea
    }

    private static func deduplicate(_ boxes: [SmartRedactionBox]) -> [SmartRedactionBox] {
        let sorted = boxes.sorted { $0.confidence > $1.confidence }
        var kept: [SmartRedactionBox] = []
        for box in sorted {
            let duplicate = kept.contains { existing in
                existing.category == box.category && iou(existing.rect, box.rect) >= 0.6
            }
            if !duplicate {
                kept.append(box)
            }
        }
        return kept
    }
}
