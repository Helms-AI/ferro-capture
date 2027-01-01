import CoreGraphics
import Foundation
import ImageIO
import os
import SQLite3

// MARK: - Perceptual Hashing (64-bit Difference Hash)

public struct DuplicateCluster: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let representativeId: String
    public let memberIds: [String]
    public let maxHammingDistance: Int

    public init(
        representativeId: String,
        memberIds: [String],
        maxHammingDistance: Int
    ) {
        self.id = representativeId
        self.representativeId = representativeId
        self.memberIds = memberIds
        self.maxHammingDistance = maxHammingDistance
    }
}

public struct IndexedVaultHashRecord: Codable, Sendable, Equatable {
    public let id: String
    public let dhashHex: String
    public let dhash: UInt64
    public let width: Int
    public let height: Int

    public init(id: String, dhash: UInt64, width: Int, height: Int) {
        self.id = id
        self.dhash = dhash
        self.dhashHex = PerceptualHash.hexString(for: dhash)
        self.width = width
        self.height = height
    }
}

public enum PerceptualHash {
    /// Computes a 64-bit horizontal difference hash (`dHash`) by downsampling to a 9x8 grayscale grid.
    public static func dHash(of image: CGImage) -> UInt64 {
        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return 0
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        var bitIndex: UInt64 = 0
        for y in 0..<height {
            let rowOffset = y * width
            for x in 0..<(width - 1) {
                if pixels[rowOffset + x] > pixels[rowOffset + x + 1] {
                    hash |= (1 << bitIndex)
                }
                bitIndex += 1
            }
        }
        return hash
    }

    public static func dHash(atURL url: URL) -> UInt64? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        return dHash(of: cg)
    }

    @inline(__always)
    public static func hammingDistance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }

    public static func hexString(for hash: UInt64) -> String {
        let raw = String(hash, radix: 16, uppercase: false)
        if raw.count >= 16 { return raw }
        return String(repeating: "0", count: 16 - raw.count) + raw
    }

    public static func hash(fromHex hex: String) -> UInt64? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 16 else { return nil }
        return UInt64(trimmed, radix: 16)
    }
}

// MARK: - SQLite FTS5 Search & Near-Duplicate Index

public enum VaultIndexError: Error, Sendable, Equatable {
    case openFailed(String)
    case executeFailed(String)
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class VaultIndexFts5: @unchecked Sendable {
    public let databaseURL: URL
    private let lock = OSAllocatedUnfairLock()
    private var db: OpaquePointer?

    public init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        let parent = databaseURL.deletingLastPathComponent()
        if !parent.path.isEmpty, !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed (\(rc))"
            if let handle { sqlite3_close(handle) }
            throw VaultIndexError.openFailed(msg)
        }
        self.db = opened
        try initializeSchemaLocked()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public func upsertDocument(
        id: String,
        fileName: String,
        appName: String,
        ocrText: String,
        tags: [String],
        windowTitle: String = ""
    ) throws {
        try lock.withLock {
            guard let db else { throw VaultIndexError.executeFailed("Database closed") }
            try executeLocked(db: db, sql: "DELETE FROM vault_fts WHERE id = ?;", bind: [id])
            let joinedTags = tags.joined(separator: " ")
            try executeLocked(
                db: db,
                sql: """
                INSERT INTO vault_fts (id, file_name, app_name, ocr_text, tags, window_title)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                bind: [id, fileName, appName, ocrText, joinedTags, windowTitle]
            )
        }
    }

    public func removeDocument(id: String) throws {
        try lock.withLock {
            guard let db else { throw VaultIndexError.executeFailed("Database closed") }
            try executeLocked(db: db, sql: "DELETE FROM vault_fts WHERE id = ?;", bind: [id])
            try executeLocked(db: db, sql: "DELETE FROM vault_hashes WHERE id = ?;", bind: [id])
        }
    }

    public func upsertHash(id: String, dhash: UInt64, width: Int, height: Int) throws {
        try lock.withLock {
            guard let db else { throw VaultIndexError.executeFailed("Database closed") }
            let hex = PerceptualHash.hexString(for: dhash)
            let sql = """
            INSERT INTO vault_hashes (id, dhash, width, height)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                dhash = excluded.dhash,
                width = excluded.width,
                height = excluded.height;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw VaultIndexError.executeFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, hex, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 3, Int64(max(0, width)))
            sqlite3_bind_int64(stmt, 4, Int64(max(0, height)))
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw VaultIndexError.executeFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func hashRecord(forId id: String) -> IndexedVaultHashRecord? {
        lock.withLock {
            guard let db else { return nil }
            let sql = "SELECT id, dhash, width, height FROM vault_hashes WHERE id = ? LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let idPtr = sqlite3_column_text(stmt, 0),
                  let hashPtr = sqlite3_column_text(stmt, 1),
                  let parsed = PerceptualHash.hash(fromHex: String(cString: hashPtr)) else {
                return nil
            }
            return IndexedVaultHashRecord(
                id: String(cString: idPtr),
                dhash: parsed,
                width: Int(sqlite3_column_int64(stmt, 2)),
                height: Int(sqlite3_column_int64(stmt, 3))
            )
        }
    }

    public func searchIds(query: String, limit: Int = 200) -> [String] {
        guard let ftsQuery = Self.buildSafeFtsQuery(query) else { return [] }
        return lock.withLock {
            guard let db else { return [] }
            let sql = """
            SELECT id FROM vault_fts
            WHERE vault_fts MATCH ?
            ORDER BY bm25(vault_fts) ASC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return []
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, ftsQuery, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 2, Int64(max(1, limit)))
            var results: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    results.append(String(cString: ptr))
                }
            }
            return results
        }
    }

    public func findNearDuplicates(maxDistance: Int = 6) -> [DuplicateCluster] {
        let threshold = max(0, maxDistance)
        let records: [IndexedVaultHashRecord] = lock.withLock {
            guard let db else { return [] }
            let sql = "SELECT id, dhash, width, height FROM vault_hashes ORDER BY id ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [IndexedVaultHashRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0),
                      let hashPtr = sqlite3_column_text(stmt, 1),
                      let parsed = PerceptualHash.hash(fromHex: String(cString: hashPtr)) else {
                    continue
                }
                rows.append(
                    IndexedVaultHashRecord(
                        id: String(cString: idPtr),
                        dhash: parsed,
                        width: Int(sqlite3_column_int64(stmt, 2)),
                        height: Int(sqlite3_column_int64(stmt, 3))
                    )
                )
            }
            return rows
        }

        let n = records.count
        guard n >= 2 else { return [] }

        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in 0..<n {
            for j in (i + 1)..<n {
                if PerceptualHash.hammingDistance(records[i].dhash, records[j].dhash) <= threshold {
                    union(i, j)
                }
            }
        }

        var groups: [Int: [Int]] = [:]
        for i in 0..<n {
            groups[find(i), default: []].append(i)
        }

        var clusters: [DuplicateCluster] = []
        for members in groups.values where members.count >= 2 {
            let sortedMembers = members.sorted { records[$0].id < records[$1].id }
            var maxDist = 0
            for a in 0..<sortedMembers.count {
                for b in (a + 1)..<sortedMembers.count {
                    let dist = PerceptualHash.hammingDistance(
                        records[sortedMembers[a]].dhash,
                        records[sortedMembers[b]].dhash
                    )
                    if dist > maxDist { maxDist = dist }
                }
            }
            let ids = sortedMembers.map { records[$0].id }
            clusters.append(
                DuplicateCluster(
                    representativeId: ids[0],
                    memberIds: ids,
                    maxHammingDistance: maxDist
                )
            )
        }

        return clusters.sorted {
            if $0.memberIds.count != $1.memberIds.count {
                return $0.memberIds.count > $1.memberIds.count
            }
            return $0.representativeId < $1.representativeId
        }
    }

    public func indexedDocumentCount() -> Int {
        lock.withLock { countLocked(table: "vault_fts") }
    }

    public func indexedHashCount() -> Int {
        lock.withLock { countLocked(table: "vault_hashes") }
    }

    public func rebuild(from entries: [VaultEntry]) throws {
        for entry in entries {
            try upsertDocument(
                id: entry.id,
                fileName: entry.fileName,
                appName: entry.appName,
                ocrText: entry.ocrText,
                tags: entry.tags,
                windowTitle: ""
            )
            if entry.mediaType == .image,
               let path = entry.filePath,
               FileManager.default.fileExists(atPath: path),
               hashRecord(forId: entry.id) == nil,
               let hash = PerceptualHash.dHash(atURL: URL(fileURLWithPath: path)) {
                try upsertHash(id: entry.id, dhash: hash, width: entry.width, height: entry.height)
            }
        }
    }

    /// Converts raw user input into a safe FTS5 prefix query with zero operator injection risk.
    public static func buildSafeFtsQuery(_ rawQuery: String) -> String? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Reject raw syntax-heavy punctuation tokens cleanly while preserving alphanumeric/Unicode terms.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        let tokens = trimmed.components(separatedBy: allowed.inverted).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }

    // MARK: - Private SQLite Helpers

    private func initializeSchemaLocked() throws {
        guard let db else { throw VaultIndexError.executeFailed("Database closed") }
        let pragmasAndTables = [
            "PRAGMA journal_mode = WAL;",
            "PRAGMA synchronous = NORMAL;",
            """
            CREATE VIRTUAL TABLE IF NOT EXISTS vault_fts USING fts5(
                id UNINDEXED,
                file_name,
                app_name,
                ocr_text,
                tags,
                window_title
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS vault_hashes (
                id TEXT PRIMARY KEY,
                dhash TEXT NOT NULL,
                width INTEGER NOT NULL,
                height INTEGER NOT NULL
            );
            """,
        ]
        for sql in pragmasAndTables {
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
                sqlite3_free(errMsg)
                throw VaultIndexError.executeFailed(message)
            }
        }
    }

    private func executeLocked(db: OpaquePointer, sql: String, bind values: [String]) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw VaultIndexError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        for (idx, value) in values.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), value, -1, sqliteTransient)
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw VaultIndexError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func countLocked(table: String) -> Int {
        guard let db else { return 0 }
        let sql = "SELECT COUNT(*) FROM \(table);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }
}
