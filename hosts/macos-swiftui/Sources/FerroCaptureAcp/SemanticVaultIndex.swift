import CoreGraphics
import FerroCaptureKit
import Foundation
import os
import Vision

// MARK: - Semantic Multimodal Vault Search Models

public enum SemanticMatchReason: String, Codable, Sendable, Equatable {
    case textBm25 = "text_bm25"
    case trigram
    case conceptSynonym = "concept_synonym"
    case visualColor = "visual_color"
    case featurePrint = "feature_print"
    case ollamaEmbedding = "ollama_embedding"
    case recency
}

public struct SemanticColorSignature: Codable, Sendable, Equatable {
    public let dominantBuckets: [String: Double]
    public let meanRed: Double
    public let meanGreen: Double
    public let meanBlue: Double
    public let meanLuminance: Double

    public init(
        dominantBuckets: [String: Double],
        meanRed: Double,
        meanGreen: Double,
        meanBlue: Double,
        meanLuminance: Double
    ) {
        self.dominantBuckets = dominantBuckets
        self.meanRed = meanRed
        self.meanGreen = meanGreen
        self.meanBlue = meanBlue
        self.meanLuminance = meanLuminance
    }
}

public struct SemanticEntryRecord: Codable, Sendable, Equatable {
    public let entryId: String
    public let fileName: String
    public let appName: String
    public let tokens: [String]
    public let trigrams: [String]
    public let tags: [String]
    public let colorSignature: SemanticColorSignature?
    public let featurePrintData: Data?
    public let embedding: [Float]?
    public let createdAtISO: String
    public let indexedAtISO: String
    public let revision: Int?

    public init(
        entryId: String,
        fileName: String,
        appName: String,
        tokens: [String],
        trigrams: [String],
        tags: [String],
        colorSignature: SemanticColorSignature?,
        featurePrintData: Data?,
        embedding: [Float]?,
        createdAtISO: String,
        indexedAtISO: String,
        revision: Int? = nil
    ) {
        self.entryId = entryId
        self.fileName = fileName
        self.appName = appName
        self.tokens = tokens
        self.trigrams = trigrams
        self.tags = tags
        self.colorSignature = colorSignature
        self.featurePrintData = featurePrintData
        self.embedding = embedding
        self.createdAtISO = createdAtISO
        self.indexedAtISO = indexedAtISO
        self.revision = revision
    }
}

public struct SemanticIndexSnapshot: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let records: [String: SemanticEntryRecord]

    public init(schemaVersion: Int = 1, records: [String: SemanticEntryRecord] = [:]) {
        self.schemaVersion = schemaVersion
        self.records = records
    }
}

public struct SemanticSearchHit: Sendable, Identifiable, Equatable {
    public var id: String { entry.id }
    public let entry: VaultEntry
    public let score: Double
    public let textScore: Double
    public let visualScore: Double
    public let embeddingScore: Double
    public let recencyScore: Double
    public let matchedTerms: [String]
    public let reasons: [SemanticMatchReason]

    public init(
        entry: VaultEntry,
        score: Double,
        textScore: Double,
        visualScore: Double,
        embeddingScore: Double,
        recencyScore: Double,
        matchedTerms: [String],
        reasons: [SemanticMatchReason]
    ) {
        self.entry = entry
        self.score = score
        self.textScore = textScore
        self.visualScore = visualScore
        self.embeddingScore = embeddingScore
        self.recencyScore = recencyScore
        self.matchedTerms = matchedTerms
        self.reasons = reasons
    }
}

public struct ConceptExpansion: Sendable, Equatable {
    public let expandedTerms: [String]
    public let colorHints: Set<String>

    public init(expandedTerms: [String], colorHints: Set<String>) {
        self.expandedTerms = expandedTerms
        self.colorHints = colorHints
    }
}

private struct OllamaEmbeddingRequest: Encodable, Sendable {
    let model: String
    let prompt: String
}

private struct OllamaEmbeddingResponse: Decodable, Sendable {
    let embedding: [Float]
}

// MARK: - Semantic Multimodal Vault Index (#16)

/// Local-first multimodal index combining:
/// - Apple `VNGenerateImageFeaturePrintRequest` visual descriptors (zero network)
/// - Downsampled color bucket signatures for color-concept queries (`"red error"`, `"dark terminal"`)
/// - PII-scrubbed tokenized BM25 + character trigram text scoring + concept synonyms
/// - Optional local Ollama `/api/embeddings` dense vector cosine similarity
/// - Recency decay boost and atomic persistence to `<stateDir>/semantic-index.json`
public final class SemanticVaultIndex: @unchecked Sendable {
    public static let fileName = "semantic-index.json"
    public static let currentSchemaVersion = 1

    public let indexFileURL: URL
    private let lock = OSAllocatedUnfairLock()
    private var records: [String: SemanticEntryRecord] = [:]

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "are", "was", "were",
        "into", "your", "have", "has", "not", "but", "you", "can", "all", "will",
    ]

    private static let synonymMap: [String: [String]] = [
        "error": ["err", "fatal", "exception", "crash", "failure", "failed", "bug", "panic", "banner", "stacktrace", "500", "404"],
        "warning": ["warn", "caution", "alert", "deprecated"],
        "success": ["ok", "passed", "complete", "completed", "done", "verified", "merged"],
        "oauth": ["pkce", "login", "signin", "sign", "auth", "authentication", "authorization", "redirect", "callback", "token", "consent", "sso"],
        "auth": ["oauth", "login", "signin", "pkce", "token", "password", "sso", "credential"],
        "settings": ["preferences", "prefs", "config", "configuration", "options", "controls", "notifications", "privacy", "system"],
        "preferences": ["settings", "prefs", "config", "options"],
        "terminal": ["shell", "cli", "bash", "zsh", "console", "stdout", "stderr", "command"],
        "code": ["swift", "rust", "python", "typescript", "diff", "xcode", "editor", "source"],
        "finance": ["invoice", "balance", "payment", "billing", "receipt", "total", "currency", "usd"],
        "chart": ["graph", "plot", "analytics", "metric", "dashboard"],
        "red": ["error", "fatal", "danger", "alert", "crash", "failed"],
        "blue": ["info", "link", "oauth", "primary"],
        "green": ["success", "passed", "ok", "verified", "merged"],
        "yellow": ["warning", "warn", "caution"],
    ]

    private static let knownColorBuckets: Set<String> = [
        "red", "orange", "yellow", "green", "blue", "purple", "dark", "light", "neutral",
    ]

    public convenience init(stateDirectory: URL = StorageProviderCatalog.defaultStateDirectory()) {
        self.init(indexFileURL: stateDirectory.appendingPathComponent(Self.fileName))
    }

    public init(indexFileURL: URL) {
        self.indexFileURL = indexFileURL
        self.records = Self.loadSnapshot(from: indexFileURL)?.records ?? [:]
    }

    public var recordCount: Int {
        lock.withLock { records.count }
    }

    public func record(for entryId: String) -> SemanticEntryRecord? {
        lock.withLock { records[entryId] }
    }

    public func index(entry: VaultEntry, image: CGImage? = nil, embedding: [Float]? = nil) throws {
        let built = Self.buildRecord(entry: entry, image: image, embedding: embedding)
        let snapshot: SemanticIndexSnapshot = lock.withLock {
            records[entry.id] = built
            return SemanticIndexSnapshot(schemaVersion: Self.currentSchemaVersion, records: records)
        }
        try Self.saveSnapshot(snapshot, to: indexFileURL)
    }

    /// Reconcile one catalog snapshot, writing only once after a successful pass.
    public func synchronize(entries: [VaultEntry]) throws {
        let previous = lock.withLock { records }
        var next: [String: SemanticEntryRecord] = [:]
        for entry in entries {
            try Task.checkCancellation()
            if let record = previous[entry.id], record.revision == entry.revision {
                next[entry.id] = record
                continue
            }
            next[entry.id] = autoreleasepool {
                let image = entry.mediaType == .image ? entry.filePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) } : nil
                return Self.buildRecord(entry: entry, image: image, embedding: nil)
            }
        }
        try Task.checkCancellation()
        guard next != previous else { return }
        let snapshot = next
        try lock.withLock {
            try Task.checkCancellation()
            try Self.saveSnapshot(SemanticIndexSnapshot(schemaVersion: Self.currentSchemaVersion, records: snapshot), to: indexFileURL)
            records = snapshot
        }
    }

    public func indexWithOptionalOllama(
        entry: VaultEntry,
        image: CGImage? = nil,
        ollamaEmbeddingModel: String? = nil
    ) async throws {
        var vector: [Float]?
        if let model = ollamaEmbeddingModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            let safeText = Self.combinedScrubbedText(for: entry)
            vector = await Self.fetchOllamaEmbedding(text: safeText, model: model)
        }
        try index(entry: entry, image: image, embedding: vector)
    }

    public func remove(entryId: String) throws {
        let snapshot: SemanticIndexSnapshot = lock.withLock {
            records.removeValue(forKey: entryId)
            return SemanticIndexSnapshot(schemaVersion: Self.currentSchemaVersion, records: records)
        }
        try Self.saveSnapshot(snapshot, to: indexFileURL)
    }

    public func save() throws {
        let snapshot: SemanticIndexSnapshot = lock.withLock {
            SemanticIndexSnapshot(schemaVersion: Self.currentSchemaVersion, records: records)
        }
        try Self.saveSnapshot(snapshot, to: indexFileURL)
    }

    public func search(
        query: String,
        entries: [VaultEntry],
        limit: Int = 20,
        queryImage: CGImage? = nil,
        queryEmbedding: [Float]? = nil,
        now: Date = Date()
    ) -> [SemanticSearchHit] {
        guard limit > 0, !entries.isEmpty else { return [] }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryTokens = Self.tokenize(trimmedQuery)
        let queryTrigrams = Self.trigrams(trimmedQuery.lowercased())
        let expansion = Self.expandConceptSynonyms(for: queryTokens)
        let queryColorSig = queryImage.map { Self.extractColorSignature(from: $0) }
        let queryFeaturePrint = queryImage.flatMap { Self.extractFeaturePrintData(from: $0) }

        let hasQuerySignals = !queryTokens.isEmpty
            || !queryTrigrams.isEmpty
            || queryImage != nil
            || (queryEmbedding?.isEmpty == false)

        let recordSnapshot = lock.withLock { records }

        // Build document corpus statistics for BM25.
        let docs: [(VaultEntry, SemanticEntryRecord)] = entries.map { entry in
            let valid = recordSnapshot[entry.id].flatMap { $0.revision == entry.revision ? $0 : nil }
            let rec = valid ?? Self.buildRecord(entry: entry, image: nil, embedding: nil)
            return (entry, rec)
        }

        let nDocs = Double(max(1, docs.count))
        var termDocFreq: [String: Int] = [:]
        var totalLength = 0
        for (_, rec) in docs {
            totalLength += rec.tokens.count
            for term in Set(rec.tokens) {
                termDocFreq[term, default: 0] += 1
            }
        }
        let avgDocLen = max(1.0, Double(totalLength) / nDocs)

        let queryTokenSet = Set(queryTokens)
        let synonymOnlySet = Set(expansion.expandedTerms).subtracting(queryTokenSet)

        var hits: [SemanticSearchHit] = []
        hits.reserveCapacity(min(limit, docs.count))

        for (entry, rec) in docs {
            var reasons: [SemanticMatchReason] = []
            var matchedTerms: Set<String> = []

            let recTokenSet = Set(rec.tokens)
            var termCounts: [String: Int] = [:]
            for tok in rec.tokens {
                termCounts[tok, default: 0] += 1
            }

            // 1. BM25 text score
            let bm25Exact = Self.bm25Score(
                queryTerms: Array(queryTokenSet),
                termCounts: termCounts,
                docLen: Double(rec.tokens.count),
                avgDocLen: avgDocLen,
                docFreq: termDocFreq,
                totalDocs: nDocs
            )
            let exactMatches = queryTokenSet.intersection(recTokenSet)
            if bm25Exact > 0 && !exactMatches.isEmpty {
                matchedTerms.formUnion(exactMatches)
                reasons.append(.textBm25)
            }

            // 2. Concept synonym expansion score
            var synonymScore = 0.0
            let synMatches = synonymOnlySet.intersection(recTokenSet)
            if !synMatches.isEmpty {
                synonymScore = min(1.0, 0.35 + 0.18 * Double(synMatches.count))
                matchedTerms.formUnion(synMatches)
                reasons.append(.conceptSynonym)
            }

            // 3. Character trigram Jaccard overlap (typo/substring resilience)
            var trigramScore = 0.0
            if !queryTrigrams.isEmpty && !rec.trigrams.isEmpty {
                let recTriSet = Set(rec.trigrams)
                let inter = queryTrigrams.intersection(recTriSet).count
                if inter > 0 {
                    trigramScore = Double(inter) / Double(max(1, queryTrigrams.count))
                    if trigramScore >= 0.18 {
                        reasons.append(.trigram)
                    }
                }
            }

            let textScore = min(1.0, (bm25Exact / 3.0) * 0.65 + synonymScore * 0.55 + trigramScore * 0.35)

            // 4. Visual color + Apple Vision feature-print similarity
            var visualScore = 0.0
            if let sig = rec.colorSignature, !expansion.colorHints.isEmpty {
                var hintMatch = 0.0
                for hint in expansion.colorHints {
                    hintMatch = max(hintMatch, sig.dominantBuckets[hint] ?? 0.0)
                }
                if hintMatch >= 0.25 {
                    visualScore = max(visualScore, hintMatch)
                    reasons.append(.visualColor)
                }
            }

            if let qFP = queryFeaturePrint, let rFP = rec.featurePrintData,
               let sim = Self.featurePrintSimilarity(dataA: qFP, dataB: rFP) {
                visualScore = max(visualScore, sim)
                if sim >= 0.3 {
                    reasons.append(.featurePrint)
                }
            } else if let qColor = queryColorSig, let rColor = rec.colorSignature {
                let sim = Self.colorSimilarity(qColor, rColor)
                visualScore = max(visualScore, sim)
                if sim >= 0.45 && !reasons.contains(.visualColor) {
                    reasons.append(.visualColor)
                }
            }

            // 5. Dense local Ollama embedding similarity
            var embeddingScore = 0.0
            if let qVec = queryEmbedding, !qVec.isEmpty, let rVec = rec.embedding, !rVec.isEmpty {
                let cos = max(0.0, Self.cosineSimilarity(qVec, rVec))
                embeddingScore = cos
                if cos >= 0.25 {
                    reasons.append(.ollamaEmbedding)
                }
            }

            // 6. Recency boost (half-life ~14 days)
            let recencyScore = Self.recencyBoost(createdAtISO: entry.createdAtISO, now: now)
            if recencyScore >= 0.5 {
                reasons.append(.recency)
            }

            // Filter out completely irrelevant entries when query signals exist.
            let semanticSignal = max(textScore, max(visualScore, embeddingScore))
            if hasQuerySignals && semanticSignal < 0.08 {
                continue
            }

            let combined = (textScore * 0.52)
                + (visualScore * 0.28)
                + (embeddingScore * 0.15)
                + (recencyScore * 0.05)

            // When multiple color/text facets are both queried, reward multi-modal intersection.
            let multimodalBonus = (textScore > 0.15 && visualScore > 0.35) ? 0.18 : 0.0
            let totalScore = hasQuerySignals ? (combined + multimodalBonus) : recencyScore

            hits.append(SemanticSearchHit(
                entry: entry,
                score: totalScore,
                textScore: textScore,
                visualScore: visualScore,
                embeddingScore: embeddingScore,
                recencyScore: recencyScore,
                matchedTerms: matchedTerms.sorted(),
                reasons: reasons
            ))
        }

        return hits
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 {
                    return lhs.score > rhs.score
                }
                return lhs.entry.createdAtISO > rhs.entry.createdAtISO
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Pure Feature Extraction & Math Helpers

    public static func tokenize(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let lower = text.lowercased()
        let parts = lower.split { ch in
            !ch.isLetter && !ch.isNumber
        }
        var tokens: [String] = []
        tokens.reserveCapacity(parts.count)
        for part in parts {
            let s = String(part)
            if s.count >= 2 && !stopWords.contains(s) {
                tokens.append(s)
            }
        }
        return tokens
    }

    public static func trigrams(_ text: String) -> Set<String> {
        let normalized = text
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        let chars = Array(normalized)
        guard chars.count >= 3 else {
            return chars.isEmpty ? [] : [String(chars)]
        }
        var set = Set<String>()
        let cap = min(chars.count - 2, 512)
        for i in 0..<cap {
            set.insert(String(chars[i..<(i + 3)]))
        }
        return set
    }

    public static func expandConceptSynonyms(for tokens: [String]) -> ConceptExpansion {
        var expanded: [String] = []
        var seen = Set<String>()
        var colorHints = Set<String>()

        func appendUnique(_ term: String) {
            if seen.insert(term).inserted {
                expanded.append(term)
            }
        }

        for tok in tokens {
            appendUnique(tok)
            if knownColorBuckets.contains(tok) {
                colorHints.insert(tok)
            }
            if let syns = synonymMap[tok] {
                for syn in syns {
                    appendUnique(syn)
                }
            }
        }
        return ConceptExpansion(expandedTerms: expanded, colorHints: colorHints)
    }

    public static func extractColorSignature(from image: CGImage) -> SemanticColorSignature {
        let side = 32
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return SemanticColorSignature(dominantBuckets: [:], meanRed: 0, meanGreen: 0, meanBlue: 0, meanLuminance: 0)
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        let total = Double(side * side)
        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var sumLum = 0.0
        var bucketCounts: [String: Int] = [:]

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sumR += r
            sumG += g
            sumB += b
            sumLum += lum

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC

            if lum < 0.20 {
                bucketCounts["dark", default: 0] += 1
            } else if lum > 0.85 && delta < 0.12 {
                bucketCounts["light", default: 0] += 1
            }

            if delta < 0.12 {
                bucketCounts["neutral", default: 0] += 1
                continue
            }

            var hue = 0.0
            if maxC == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                hue = ((b - r) / delta) + 2.0
            } else {
                hue = ((r - g) / delta) + 4.0
            }
            hue *= 60.0
            if hue < 0 { hue += 360.0 }

            let bucket: String
            switch hue {
            case 0..<22, 335...360: bucket = "red"
            case 22..<50: bucket = "orange"
            case 50..<75: bucket = "yellow"
            case 75..<165: bucket = "green"
            case 165..<255: bucket = "blue"
            default: bucket = "purple"
            }
            bucketCounts[bucket, default: 0] += 1
        }

        let fractions = bucketCounts.mapValues { Double($0) / total }
        return SemanticColorSignature(
            dominantBuckets: fractions,
            meanRed: sumR / total,
            meanGreen: sumG / total,
            meanBlue: sumB / total,
            meanLuminance: sumLum / total
        )
    }

    /// Extracts an offline Apple Vision `VNFeaturePrintObservation` descriptor using zero network.
    public static func extractFeaturePrintData(from image: CGImage) -> Data? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first as? VNFeaturePrintObservation else {
                return nil
            }
            return try NSKeyedArchiver.archivedData(withRootObject: observation, requiringSecureCoding: true)
        } catch {
            return nil
        }
    }

    /// Computes normalized similarity in `[0, 1]` between two archived Vision feature prints (`1.0` = identical).
    public static func featurePrintSimilarity(dataA: Data, dataB: Data) -> Double? {
        do {
            guard let obsA = try NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: dataA),
                  let obsB = try NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: dataB) else {
                return nil
            }
            var distance: Float = 0
            try obsA.computeDistance(&distance, to: obsB)
            guard distance.isFinite && distance >= 0 else { return nil }
            return 1.0 / (1.0 + Double(distance))
        } catch {
            return nil
        }
    }

    public static func colorSimilarity(_ a: SemanticColorSignature, _ b: SemanticColorSignature) -> Double {
        let dr = a.meanRed - b.meanRed
        let dg = a.meanGreen - b.meanGreen
        let db = a.meanBlue - b.meanBlue
        let dist = sqrt(dr * dr + dg * dg + db * db)
        let maxDist = sqrt(3.0)
        return max(0.0, 1.0 - dist / maxDist)
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0.0 }
        var dot = 0.0
        var magA = 0.0
        var magB = 0.0
        for i in 0..<a.count {
            let av = Double(a[i])
            let bv = Double(b[i])
            dot += av * bv
            magA += av * av
            magB += bv * bv
        }
        let denom = sqrt(magA) * sqrt(magB)
        guard denom > 0 else { return 0.0 }
        return max(-1.0, min(1.0, dot / denom))
    }

    /// Queries local Ollama `/api/embeddings` if reachable; returns `nil` on any failure (zero error spam).
    public static func fetchOllamaEmbedding(
        text: String,
        model: String,
        timeoutSec: TimeInterval = 1.5
    ) async -> [Float]? {
        let scrubbed = PiiScanner.scan(text: text).redactedText
        guard !scrubbed.isEmpty,
              let url = URL(string: "http://127.0.0.1:11434/api/embeddings") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeoutSec
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONEncoder().encode(OllamaEmbeddingRequest(model: model, prompt: scrubbed))
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(OllamaEmbeddingResponse.self, from: data)
            return decoded.embedding.isEmpty ? nil : decoded.embedding
        } catch {
            return nil
        }
    }

    // MARK: - Internal Helpers

    private static func combinedScrubbedText(for entry: VaultEntry) -> String {
        let raw = [entry.fileName, entry.appName, entry.tags.joined(separator: " "), entry.ocrText, entry.notes,
                   entry.displayTitle ?? "", entry.sessionName ?? "", entry.transcript.map(\.text).joined(separator: " ")]
            .joined(separator: " ")
        return PiiScanner.scan(text: raw).redactedText
    }

    private static func buildRecord(
        entry: VaultEntry,
        image: CGImage?,
        embedding: [Float]?
    ) -> SemanticEntryRecord {
        let scrubbed = combinedScrubbedText(for: entry)
        let tokens = tokenize(scrubbed)
        let tri = Array(trigrams(scrubbed)).sorted()
        let colorSig = image.map { extractColorSignature(from: $0) }
        let fpData = image.flatMap { extractFeaturePrintData(from: $0) }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        return SemanticEntryRecord(
            entryId: entry.id,
            fileName: entry.fileName,
            appName: entry.appName,
            tokens: tokens,
            trigrams: tri,
            tags: entry.tags,
            colorSignature: colorSig,
            featurePrintData: fpData,
            embedding: embedding,
            createdAtISO: entry.createdAtISO,
            indexedAtISO: nowISO,
            revision: entry.revision
        )
    }

    private static func bm25Score(
        queryTerms: [String],
        termCounts: [String: Int],
        docLen: Double,
        avgDocLen: Double,
        docFreq: [String: Int],
        totalDocs: Double
    ) -> Double {
        let k1 = 1.5
        let b = 0.75
        var score = 0.0
        for term in queryTerms {
            guard let tfInt = termCounts[term], tfInt > 0 else { continue }
            let tf = Double(tfInt)
            let df = Double(docFreq[term] ?? 0)
            let idf = log(((totalDocs - df + 0.5) / (df + 0.5)) + 1.0)
            let numerator = tf * (k1 + 1.0)
            let denominator = tf + k1 * (1.0 - b + b * (docLen / avgDocLen))
            score += idf * (numerator / denominator)
        }
        return score
    }

    private static func recencyBoost(createdAtISO: String, now: Date) -> Double {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: createdAtISO) else { return 0.25 }
        let ageDays = max(0.0, now.timeIntervalSince(date) / 86_400.0)
        // Exponential decay with ~14-day half-life
        return exp(-ageDays * log(2.0) / 14.0)
    }

    private static func loadSnapshot(from url: URL) -> SemanticIndexSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(SemanticIndexSnapshot.self, from: data)
    }

    private static func saveSnapshot(_ snapshot: SemanticIndexSnapshot, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }
}
