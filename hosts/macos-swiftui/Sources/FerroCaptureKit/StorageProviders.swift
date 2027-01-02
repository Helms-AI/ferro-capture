import AppKit
import CryptoKit
import Foundation
import os
import Security

// MARK: - Fast UTC ISO-8601 Timestamp Helper (Zero DateFormatter)

public enum FastTimestamp {
    private static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return cal
    }()

    public static func iso8601UTC(_ date: Date = Date()) -> String {
        let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let y = c.year ?? 2026
        let mo = c.month ?? 1
        let d = c.day ?? 1
        let h = c.hour ?? 0
        let mi = c.minute ?? 0
        let s = c.second ?? 0
        return "\(y)-\(pad2(mo))-\(pad2(d))T\(pad2(h)):\(pad2(mi)):\(pad2(s))Z"
    }

    public static func clockTimeLocal(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return "\(pad2(c.hour ?? 0)):\(pad2(c.minute ?? 0)):\(pad2(c.second ?? 0))"
    }

    /// Pure integer parser for `YYYY-MM-DDTHH:MM:SSZ` (zero `DateFormatter`).
    public static func parseISO8601UTC(_ value: String) -> Date? {
        let bytes = Array(value.utf8)
        guard bytes.count >= 20,
              bytes[4] == 0x2D, bytes[7] == 0x2D,
              bytes[10] == 0x54, bytes[13] == 0x3A, bytes[16] == 0x3A else {
            return nil
        }
        func num(_ start: Int, _ len: Int) -> Int? {
            var out = 0
            for i in start..<(start + len) {
                let b = bytes[i]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                out = out * 10 + Int(b - 0x30)
            }
            return out
        }
        guard let y = num(0, 4),
              let mo = num(5, 2),
              let d = num(8, 2),
              let h = num(11, 2),
              let mi = num(14, 2),
              let s = num(17, 2) else {
            return nil
        }
        var comps = DateComponents()
        comps.calendar = utcCalendar
        comps.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        comps.year = y
        comps.month = mo
        comps.day = d
        comps.hour = h
        comps.minute = mi
        comps.second = s
        return utcCalendar.date(from: comps)
    }

    @inline(__always)
    private static func pad2(_ v: Int) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }
}

// MARK: - RFC 7636 PKCE Challenge (S256)

public struct PkceChallenge: Sendable, Equatable {
    public let verifier: String
    public let challenge: String
    public let method: String

    public static func generate() -> PkceChallenge {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URLEncode(Data(bytes))
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(digest))
        return PkceChallenge(verifier: verifier, challenge: challenge, method: "S256")
    }

    public static func randomState(byteCount: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: max(8, byteCount))
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Secret Storage Protocol (Keychain + In-Memory Test Double)

public protocol SecretStore: Sendable {
    func save(secret: String, forAccount account: String) throws
    func read(forAccount account: String) -> String?
    func delete(forAccount account: String)
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var values: [String: String] = [:]

    public init() {}

    public func save(secret: String, forAccount account: String) throws {
        lock.withLock { values[account] = secret }
    }

    public func read(forAccount account: String) -> String? {
        lock.withLock { values[account] }
    }

    public func delete(forAccount account: String) {
        lock.withLock { _ = values.removeValue(forKey: account) }
    }
}

public final class KeychainSecretStore: SecretStore, Sendable {
    public let service: String

    public init(service: String = KeychainSecretStore.service()) {
        self.service = service
    }

    /// The normal app keeps its first name, so saved sign-ins stay valid. A preview never reads them.
    public static func service(bundleID: String = BuildIdentity.bundleID, isPreview: Bool = BuildIdentity.isPreview) -> String {
        isPreview ? "\(bundleID).oauth" : "ai.helms.ferro-capture.oauth"
    }

    public func save(secret: String, forAccount account: String) throws {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attrs as CFDictionary, nil)
        if status != errSecSuccess {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Keychain write failed (OSStatus \(status))."]
            )
        }
    }

    public func read(forAccount account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func delete(forAccount account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Stored OAuth Token & Non-Secret Connection Metadata

public struct OAuthTokenBundle: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String?
    public let tokenType: String
    public let scope: String?
    public let expiresAtISO: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case scope
        case expiresAtISO = "expires_at_iso"
    }

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String = "Bearer",
        scope: String? = nil,
        expiresAtISO: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.scope = scope
        self.expiresAtISO = expiresAtISO
    }
}

private struct OAuthTokenHTTPResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let tokenType: String?
    let scope: String?
    let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case scope
        case expiresIn = "expires_in"
    }
}

public struct StoredProviderConnection: Codable, Sendable, Equatable, Identifiable {
    public var id: String { providerId.rawValue }
    public let providerId: StorageProviderId
    public let accountLabel: String
    public let destinationPath: String
    public let endpointURL: String?
    public let bucketName: String?
    public let cdnBaseURL: String?
    public let region: String?
    public let customClientId: String?
    public let hasRefreshToken: Bool
    public let expiresAtISO: String?
    public let connectedAtISO: String

    public init(
        providerId: StorageProviderId,
        accountLabel: String,
        destinationPath: String,
        endpointURL: String? = nil,
        bucketName: String? = nil,
        cdnBaseURL: String? = nil,
        region: String? = nil,
        customClientId: String? = nil,
        hasRefreshToken: Bool = false,
        expiresAtISO: String? = nil,
        connectedAtISO: String = FastTimestamp.iso8601UTC()
    ) {
        self.providerId = providerId
        self.accountLabel = accountLabel
        self.destinationPath = destinationPath
        self.endpointURL = endpointURL
        self.bucketName = bucketName
        self.cdnBaseURL = cdnBaseURL
        self.region = region
        self.customClientId = customClientId
        self.hasRefreshToken = hasRefreshToken
        self.expiresAtISO = expiresAtISO
        self.connectedAtISO = connectedAtISO
    }
}

public struct StorageHealthResult: Codable, Sendable, Equatable {
    public let providerId: StorageProviderId
    public let isHealthy: Bool
    public let requiresSignIn: Bool
    public let latencyMs: Int
    public let statusLabel: String
    public let detail: String
    public let checkedAtISO: String

    public init(
        providerId: StorageProviderId,
        isHealthy: Bool,
        requiresSignIn: Bool = false,
        latencyMs: Int,
        statusLabel: String,
        detail: String,
        checkedAtISO: String = FastTimestamp.iso8601UTC()
    ) {
        self.providerId = providerId
        self.isHealthy = isHealthy
        self.requiresSignIn = requiresSignIn
        self.latencyMs = latencyMs
        self.statusLabel = statusLabel
        self.detail = detail
        self.checkedAtISO = checkedAtISO
    }
}

public enum StorageError: LocalizedError, Sendable, Equatable {
    case unsupportedAuth(String)
    case missingCredentials(String)
    case missingTokenEndpoint(String)
    case loopbackStartFailed(String)
    case browserLaunchFailed(String)
    case authorizationCancelledOrTimedOut(String)
    case tokenExchangeFailed(Int, String)
    case invalidEndpoint(String)
    case uploadFailed(Int, String)
    case icloudUnavailable
    case fileMissing(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedAuth(let msg): return msg
        case .missingCredentials(let msg): return msg
        case .missingTokenEndpoint(let msg): return "No OAuth token endpoint configured for \(msg)."
        case .loopbackStartFailed(let msg): return "Could not start local OAuth callback listener: \(msg)"
        case .browserLaunchFailed(let msg): return "Could not open system browser for \(msg)."
        case .authorizationCancelledOrTimedOut(let msg): return "OAuth sign-in for \(msg) was cancelled or timed out."
        case .tokenExchangeFailed(let status, let msg): return "OAuth token exchange failed (HTTP \(status)): \(msg)"
        case .invalidEndpoint(let msg): return "Invalid storage endpoint URL: \(msg)"
        case .uploadFailed(let status, let msg): return "Upload failed (HTTP \(status)): \(msg)"
        case .icloudUnavailable: return "iCloud Drive folder is not available on this Mac."
        case .fileMissing(let name): return "Capture file not found on disk: \(name)"
        }
    }
}

// MARK: - Zero-Config OAuth App Credential Resolution

public enum OAuthCredentialSource: String, Sendable, Equatable {
    case userOverride = "User Override"
    case bundleInfoPlist = "Bundled App"
    case environment = "Environment"
}

public struct OAuthAppEntry: Sendable, Equatable {
    public let clientId: String
    public let clientSecret: String?

    public init(clientId: String, clientSecret: String? = nil) {
        self.clientId = clientId
        self.clientSecret = clientSecret
    }
}

public struct OAuthAppCredentials: Sendable, Equatable {
    public let clientId: String
    public let clientSecret: String?
    public let source: OAuthCredentialSource

    public init(clientId: String, clientSecret: String? = nil, source: OAuthCredentialSource) {
        self.clientId = clientId
        self.clientSecret = clientSecret
        self.source = source
    }
}

public enum StorageProviderAvailability: String, Codable, Sendable, Equatable {
    case available
    case comingSoon
}

public enum OAuthAppConfig: Sendable {
    public static let infoPlistKey = "FerroOAuthApps"

    public static func plistKey(for providerId: StorageProviderId) -> String? {
        switch providerId {
        case .googleDrive, .googlePhotos: return "google"
        case .oneDrive: return "onedrive"
        case .dropbox: return "dropbox"
        case .box: return "box"
        case .local, .icloud, .nextcloud, .s3: return nil
        }
    }

    public static func envClientIdKey(for providerId: StorageProviderId) -> String? {
        switch providerId {
        case .googleDrive, .googlePhotos: return "FERRO_OAUTH_GOOGLE_CLIENT_ID"
        case .oneDrive: return "FERRO_OAUTH_ONEDRIVE_CLIENT_ID"
        case .dropbox: return "FERRO_OAUTH_DROPBOX_CLIENT_ID"
        case .box: return "FERRO_OAUTH_BOX_CLIENT_ID"
        case .local, .icloud, .nextcloud, .s3: return nil
        }
    }

    public static func envClientSecretKey(for providerId: StorageProviderId) -> String? {
        switch providerId {
        case .googleDrive, .googlePhotos: return "FERRO_OAUTH_GOOGLE_CLIENT_SECRET"
        case .oneDrive: return "FERRO_OAUTH_ONEDRIVE_CLIENT_SECRET"
        case .dropbox: return "FERRO_OAUTH_DROPBOX_CLIENT_SECRET"
        case .box: return "FERRO_OAUTH_BOX_CLIENT_SECRET"
        case .local, .icloud, .nextcloud, .s3: return nil
        }
    }

    /// Extracts string-typed OAuth app entries from `Bundle.main.infoDictionary` into a `Sendable` map.
    public static func extractPlistApps(from infoDictionary: [String: Any]?) -> [String: OAuthAppEntry] {
        guard let rawApps = infoDictionary?[infoPlistKey] as? [String: Any] else {
            return [:]
        }
        var result: [String: OAuthAppEntry] = [:]
        for (key, value) in rawApps {
            guard let dict = value as? [String: Any] else { continue }
            let rawId = (dict["clientId"] as? String) ?? (dict["client_id"] as? String)
            guard let clientId = trimmedNonEmpty(rawId) else { continue }
            let rawSecret = (dict["clientSecret"] as? String) ?? (dict["client_secret"] as? String)
            result[key] = OAuthAppEntry(clientId: clientId, clientSecret: trimmedNonEmpty(rawSecret))
        }
        return result
    }

    /// Resolves `(clientId, clientSecret)` in strict priority order:
    /// 1) User BYO override, 2) Build-injected `Info.plist["FerroOAuthApps"]`, 3) `FERRO_OAUTH_*` env vars.
    public static func resolve(
        for providerId: StorageProviderId,
        customClientId: String? = nil,
        customClientSecret: String? = nil,
        plistApps: [String: OAuthAppEntry] = extractPlistApps(from: Bundle.main.infoDictionary),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> OAuthAppCredentials? {
        if let overrideId = trimmedNonEmpty(customClientId) {
            return OAuthAppCredentials(
                clientId: overrideId,
                clientSecret: trimmedNonEmpty(customClientSecret),
                source: .userOverride
            )
        }
        if let key = plistKey(for: providerId), let entry = plistApps[key],
           let plistId = trimmedNonEmpty(entry.clientId) {
            return OAuthAppCredentials(
                clientId: plistId,
                clientSecret: trimmedNonEmpty(entry.clientSecret),
                source: .bundleInfoPlist
            )
        }
        if let idKey = envClientIdKey(for: providerId),
           let envId = trimmedNonEmpty(environment[idKey]) {
            let envSecret = envClientSecretKey(for: providerId).flatMap { trimmedNonEmpty(environment[$0]) }
            return OAuthAppCredentials(
                clientId: envId,
                clientSecret: envSecret,
                source: .environment
            )
        }
        return nil
    }

    public static func availability(
        for providerId: StorageProviderId,
        customClientId: String? = nil,
        customClientSecret: String? = nil,
        plistApps: [String: OAuthAppEntry] = extractPlistApps(from: Bundle.main.infoDictionary),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> StorageProviderAvailability {
        switch providerId {
        case .local, .icloud, .nextcloud, .s3, .googleDrive, .googlePhotos:
            return .available
        case .oneDrive, .dropbox, .box:
            return resolve(
                for: providerId,
                customClientId: customClientId,
                customClientSecret: customClientSecret,
                plistApps: plistApps,
                environment: environment
            ) != nil ? .available : .comingSoon
        }
    }

    public static func missingConfigError(for provider: StorageProviderDescriptor) -> StorageError {
        let envKey = envClientIdKey(for: provider.id) ?? "FERRO_OAUTH_<PROVIDER>_CLIENT_ID"
        return .missingCredentials(
            "\(provider.displayName) OAuth is not configured in this build. Set \(envKey) or enter your own Client ID in Settings → Storage Providers (see docs/OAUTH_APP_REGISTRATION.md)."
        )
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

// MARK: - @ferro/storage@1 Default-Enabled Provider Catalog

public enum StorageProviderCatalog {
    public static func defaultProviders(isAppleOS: Bool = true) -> [StorageProviderDescriptor] {
        var list: [StorageProviderDescriptor] = [
            StorageProviderDescriptor(
                id: .local,
                code: "FS",
                displayName: "Local Folder",
                defaultDestination: "~/Pictures/\(BuildIdentity.dataFolder)",
                note: "Offline SQLite vault with filename templates & retention rules.",
                authKind: .none,
                supportsShareLink: false
            ),
            StorageProviderDescriptor(
                id: .googleDrive,
                code: "GD",
                displayName: "Google Drive",
                defaultDestination: "/FerroCapture",
                note: "Least-privilege drive.file scope with instant share links.",
                authKind: .oauthPkce,
                supportsShareLink: true,
                scopes: ["https://www.googleapis.com/auth/drive.file"],
                authorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth",
                defaultClientId: nil
            ),
            StorageProviderDescriptor(
                id: .googlePhotos,
                code: "GP",
                displayName: "Google Photos",
                defaultDestination: "FerroCapture album",
                note: "App-album upload (appendonly); opens in Google Photos to share.",
                authKind: .oauthPkce,
                supportsShareLink: false,
                scopes: [
                    "https://www.googleapis.com/auth/photoslibrary.appendonly",
                    "https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata",
                ],
                authorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth",
                defaultClientId: nil
            ),
            StorageProviderDescriptor(
                id: .oneDrive,
                code: "OD",
                displayName: "Microsoft OneDrive",
                defaultDestination: "/Apps/FerroCapture",
                note: "Personal Microsoft accounts & M365 Work/School tenants.",
                authKind: .oauthPkce,
                supportsShareLink: true,
                scopes: ["Files.ReadWrite.AppFolder", "offline_access"],
                authorizeEndpoint: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
                defaultClientId: nil
            ),
            StorageProviderDescriptor(
                id: .dropbox,
                code: "DB",
                displayName: "Dropbox",
                defaultDestination: "/Apps/FerroCapture",
                note: "Scoped app folder upload with optional shared link copy.",
                authKind: .oauthPkce,
                supportsShareLink: true,
                scopes: ["files.content.write", "sharing.write"],
                authorizeEndpoint: "https://www.dropbox.com/oauth2/authorize",
                defaultClientId: nil
            ),
            StorageProviderDescriptor(
                id: .box,
                code: "BX",
                displayName: "Box",
                defaultDestination: "/FerroCapture",
                note: "Personal & enterprise Box folders via OAuth 2.0 PKCE.",
                authKind: .oauthPkce,
                supportsShareLink: true,
                scopes: ["root_readwrite"],
                authorizeEndpoint: "https://account.box.com/api/oauth2/authorize",
                defaultClientId: nil
            ),
        ]
        if isAppleOS {
            list.append(StorageProviderDescriptor(
                id: .icloud,
                code: "iC",
                displayName: "Apple iCloud Drive / Photos",
                defaultDestination: "iCloud Drive/FerroCapture",
                note: "Native macOS sync with zero extra sign-in required.",
                authKind: .nativeOs,
                supportsShareLink: false
            ))
        }
        list.append(StorageProviderDescriptor(
            id: .nextcloud,
            code: "NC",
            displayName: "Nextcloud / WebDAV",
            defaultDestination: "Custom server URL",
            note: "Self-hosted OAuth or app password with OCS share links.",
            authKind: .appPassword,
            supportsShareLink: true
        ))
        list.append(StorageProviderDescriptor(
            id: .s3,
            code: "S3",
            displayName: "S3-Compatible BYO",
            defaultDestination: "AWS S3 · R2 · B2 · MinIO",
            note: "Bucket upload with custom CDN base URL for instant links.",
            authKind: .accessKey,
            supportsShareLink: true
        ))
        return list
    }

    public static func provider(for id: StorageProviderId) -> StorageProviderDescriptor? {
        defaultProviders(isAppleOS: true).first { $0.id == id }
    }

    public static func tokenEndpoint(for id: StorageProviderId) -> String? {
        switch id {
        case .googleDrive, .googlePhotos:
            return "https://oauth2.googleapis.com/token"
        case .oneDrive:
            return "https://login.microsoftonline.com/common/oauth2/v2.0/token"
        case .dropbox:
            return "https://api.dropboxapi.com/oauth2/token"
        case .box:
            return "https://api.box.com/oauth2/token"
        case .local, .icloud, .nextcloud, .s3:
            return nil
        }
    }

    public static func authorizationURL(
        for provider: StorageProviderDescriptor,
        customClientId: String? = nil,
        redirectPort: Int,
        state: String,
        pkce: PkceChallenge
    ) -> URL? {
        guard let endpoint = provider.authorizeEndpoint,
              var comps = URLComponents(string: endpoint) else {
            return nil
        }
        let clientId = resolvedClientId(for: provider, customClientId: customClientId)
        guard !clientId.isEmpty else { return nil }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: "http://127.0.0.1:\(redirectPort)/callback"),
            URLQueryItem(name: "scope", value: provider.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
        ]
        if provider.id == .googleDrive || provider.id == .googlePhotos {
            items.append(URLQueryItem(name: "access_type", value: "offline"))
            items.append(URLQueryItem(name: "prompt", value: "consent"))
        } else if provider.id == .dropbox {
            items.append(URLQueryItem(name: "token_access_type", value: "offline"))
        }
        comps.queryItems = items
        return comps.url
    }

    public static func resolvedClientId(
        for provider: StorageProviderDescriptor,
        customClientId: String?,
        plistApps: [String: OAuthAppEntry] = OAuthAppConfig.extractPlistApps(from: Bundle.main.infoDictionary),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let creds = OAuthAppConfig.resolve(
            for: provider.id,
            customClientId: customClientId,
            plistApps: plistApps,
            environment: environment
        ) {
            return creds.clientId
        }
        return provider.defaultClientId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public static func icloudDriveDirectory(dataFolder: String = BuildIdentity.dataFolder) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/\(dataFolder)", isDirectory: true)
    }

    public static func defaultStateDirectory(dataFolder: String = BuildIdentity.dataFolder) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/\(dataFolder)", isDirectory: true)
    }
}

// MARK: - Connection Metadata Store (Non-Secret)

public final class ProviderConnectionStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = OSAllocatedUnfairLock()
    private var connections: [StorageProviderId: StoredProviderConnection] = [:]

    public init(stateDirectory: URL = StorageProviderCatalog.defaultStateDirectory()) {
        self.fileURL = stateDirectory.appendingPathComponent("provider-connections.json")
        try? FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        loadLocked()
    }

    public func save(_ connection: StoredProviderConnection) throws {
        try lock.withLock {
            connections[connection.providerId] = connection
            try persistLocked()
        }
    }

    public func connection(for providerId: StorageProviderId) -> StoredProviderConnection? {
        lock.withLock { connections[providerId] }
    }

    public func allConnections() -> [StoredProviderConnection] {
        lock.withLock { Array(connections.values) }
    }

    public func remove(providerId: StorageProviderId) throws {
        try lock.withLock {
            connections.removeValue(forKey: providerId)
            try persistLocked()
        }
    }

    private func loadLocked() {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([StoredProviderConnection].self, from: data) else {
            return
        }
        var map: [StorageProviderId: StoredProviderConnection] = [:]
        for c in list {
            map[c.providerId] = c
        }
        connections = map
    }

    private func persistLocked() throws {
        let data = try JSONEncoder().encode(Array(connections.values))
        try data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - OAuth 2.0 PKCE Orchestrator (Browser + Loopback + Keychain)

public struct OAuthSignInSessionInfo: Sendable, Equatable {
    public let providerId: StorageProviderId
    public let authorizeURL: URL
    public let redirectPort: Int
    public let state: String
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport, Sendable {
    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StorageError.invalidEndpoint(request.url?.absoluteString ?? "unknown")
        }
        return (data, http)
    }
}

public final class OAuthPkceOrchestrator: @unchecked Sendable {
    public let secretStore: SecretStore
    public let connectionStore: ProviderConnectionStore
    private let http: HTTPTransport
    private let browserOpener: @Sendable (URL) -> Bool
    private let plistApps: [String: OAuthAppEntry]
    private let environment: [String: String]
    private let lock = OSAllocatedUnfairLock()
    private var activeServers: [StorageProviderId: OAuthLoopbackServer] = [:]
    private var cachedFolderIds: [StorageProviderId: String] = [:]

    public init(
        secretStore: SecretStore = KeychainSecretStore(),
        connectionStore: ProviderConnectionStore = ProviderConnectionStore(),
        http: HTTPTransport = URLSessionHTTPTransport(),
        browserOpener: @escaping @Sendable (URL) -> Bool = { url in
            NSWorkspace.shared.open(url)
        },
        plistApps: [String: OAuthAppEntry] = OAuthAppConfig.extractPlistApps(from: Bundle.main.infoDictionary),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.secretStore = secretStore
        self.connectionStore = connectionStore
        self.http = http
        self.browserOpener = browserOpener
        self.plistApps = plistApps
        self.environment = environment
    }

    public static func tokenAccount(for providerId: StorageProviderId) -> String {
        "oauth.\(providerId.rawValue)"
    }

    public static func credentialAccount(for providerId: StorageProviderId) -> String {
        "cred.\(providerId.rawValue)"
    }

    public static func customClientIdAccount(for providerId: StorageProviderId) -> String {
        "oauth.client_id.\(providerId.rawValue)"
    }

    public static func customClientSecretAccount(for providerId: StorageProviderId) -> String {
        "oauth.client_secret.\(providerId.rawValue)"
    }

    /// Saves a user's BYO OAuth override. Client secret is stored exclusively in `SecretStore` (Keychain).
    public func saveCustomOAuthOverride(
        for providerId: StorageProviderId,
        clientId: String,
        clientSecret: String? = nil
    ) throws {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedId.isEmpty {
            secretStore.delete(forAccount: Self.customClientIdAccount(for: providerId))
        } else {
            try secretStore.save(secret: trimmedId, forAccount: Self.customClientIdAccount(for: providerId))
        }
        let trimmedSecret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedSecret.isEmpty {
            secretStore.delete(forAccount: Self.customClientSecretAccount(for: providerId))
        } else {
            try secretStore.save(secret: trimmedSecret, forAccount: Self.customClientSecretAccount(for: providerId))
        }
    }

    public func readCustomOAuthClientId(for providerId: StorageProviderId) -> String? {
        if let fromConn = connectionStore.connection(for: providerId)?.customClientId?
            .trimmingCharacters(in: .whitespacesAndNewlines), !fromConn.isEmpty {
            return fromConn
        }
        guard let fromStore = secretStore.read(forAccount: Self.customClientIdAccount(for: providerId))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !fromStore.isEmpty else {
            return nil
        }
        return fromStore
    }

    public func readCustomOAuthClientSecret(for providerId: StorageProviderId) -> String? {
        guard let raw = secretStore.read(forAccount: Self.customClientSecretAccount(for: providerId))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public func clearCustomOAuthOverride(for providerId: StorageProviderId) {
        secretStore.delete(forAccount: Self.customClientIdAccount(for: providerId))
        secretStore.delete(forAccount: Self.customClientSecretAccount(for: providerId))
        if let prev = connectionStore.connection(for: providerId), prev.customClientId != nil {
            let cleared = StoredProviderConnection(
                providerId: prev.providerId,
                accountLabel: prev.accountLabel,
                destinationPath: prev.destinationPath,
                endpointURL: prev.endpointURL,
                bucketName: prev.bucketName,
                cdnBaseURL: prev.cdnBaseURL,
                region: prev.region,
                customClientId: nil,
                hasRefreshToken: prev.hasRefreshToken,
                expiresAtISO: prev.expiresAtISO,
                connectedAtISO: prev.connectedAtISO
            )
            try? connectionStore.save(cleared)
        }
    }

    public func resolvedCredentials(
        for providerId: StorageProviderId,
        customClientId: String? = nil,
        customClientSecret: String? = nil
    ) -> OAuthAppCredentials? {
        let effectiveId: String? = {
            let trimmed = customClientId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? readCustomOAuthClientId(for: providerId) : trimmed
        }()
        let effectiveSecret: String? = {
            let trimmed = customClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? readCustomOAuthClientSecret(for: providerId) : trimmed
        }()
        return OAuthAppConfig.resolve(
            for: providerId,
            customClientId: effectiveId,
            customClientSecret: effectiveSecret,
            plistApps: plistApps,
            environment: environment
        )
    }

    public func availability(for providerId: StorageProviderId) -> StorageProviderAvailability {
        if connectedProviderIds().contains(providerId) {
            return .available
        }
        return OAuthAppConfig.availability(
            for: providerId,
            customClientId: readCustomOAuthClientId(for: providerId),
            customClientSecret: readCustomOAuthClientSecret(for: providerId),
            plistApps: plistApps,
            environment: environment
        )
    }

    /// Reads the stored OAuth token bundle from Keychain without ever exposing it to logs.
    public func readTokenBundle(for providerId: StorageProviderId) -> OAuthTokenBundle? {
        guard let raw = secretStore.read(forAccount: Self.tokenAccount(for: providerId)),
              let data = raw.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(OAuthTokenBundle.self, from: data)
    }

    public func saveTokenBundle(_ bundle: OAuthTokenBundle, for providerId: StorageProviderId) throws {
        let data = try JSONEncoder().encode(bundle)
        guard let str = String(data: data, encoding: .utf8) else {
            throw StorageError.missingCredentials("Failed to encode token bundle.")
        }
        try secretStore.save(secret: str, forAccount: Self.tokenAccount(for: providerId))
    }

    /// Returns true if `bundle.expiresAtISO` is expired or within `skewSeconds` of `now`.
    public func isTokenExpiring(_ bundle: OAuthTokenBundle, withinSeconds skewSeconds: TimeInterval = 60, now: Date = Date()) -> Bool {
        guard let iso = bundle.expiresAtISO,
              let expiry = FastTimestamp.parseISO8601UTC(iso) else {
            return false
        }
        return expiry <= now.addingTimeInterval(skewSeconds)
    }

    /// Automatically refreshes an OAuth 2.0 token via `grant_type=refresh_token` if expired
    /// or within `skewSeconds` of expiry, persisting the updated bundle in `SecretStore`.
    public func refreshTokenIfNeeded(
        for providerId: StorageProviderId,
        customClientId: String? = nil,
        customClientSecret: String? = nil,
        skewSeconds: TimeInterval = 60,
        now: Date = Date()
    ) async throws -> OAuthTokenBundle {
        guard let existing = readTokenBundle(for: providerId) else {
            throw StorageError.missingCredentials("Not signed in to \(providerId.rawValue). Click Sign In for OAuth 2.0 PKCE.")
        }
        guard isTokenExpiring(existing, withinSeconds: skewSeconds, now: now) else {
            return existing
        }
        guard let refreshToken = existing.refreshToken, !refreshToken.isEmpty else {
            throw StorageError.tokenExchangeFailed(401, "Stored token expired and no refresh token is available — please sign in again.")
        }
        guard let provider = StorageProviderCatalog.provider(for: providerId),
              let tokenURLStr = StorageProviderCatalog.tokenEndpoint(for: providerId),
              let tokenURL = URL(string: tokenURLStr) else {
            throw StorageError.missingTokenEndpoint(providerId.rawValue)
        }
        guard let creds = resolvedCredentials(
            for: providerId,
            customClientId: customClientId,
            customClientSecret: customClientSecret
        ) else {
            throw OAuthAppConfig.missingConfigError(for: provider)
        }

        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        var pairs: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", creds.clientId),
        ]
        if let secret = creds.clientSecret, !secret.isEmpty {
            pairs.append(("client_secret", secret))
        }
        req.httpBody = formEncode(pairs).data(using: .utf8)

        let (data, httpResp) = try await http.send(req)
        guard (200...299).contains(httpResp.statusCode) else {
            throw StorageError.tokenExchangeFailed(httpResp.statusCode, "Provider rejected token refresh.")
        }
        let decoded = try JSONDecoder().decode(OAuthTokenHTTPResponse.self, from: data)
        let expiresISO = decoded.expiresIn.map { FastTimestamp.iso8601UTC(now.addingTimeInterval(TimeInterval($0))) }
        let refreshed = OAuthTokenBundle(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken ?? refreshToken,
            tokenType: decoded.tokenType ?? existing.tokenType,
            scope: decoded.scope ?? existing.scope,
            expiresAtISO: expiresISO
        )
        try saveTokenBundle(refreshed, for: providerId)

        if let prev = connectionStore.connection(for: providerId) {
            let updatedConn = StoredProviderConnection(
                providerId: prev.providerId,
                accountLabel: prev.accountLabel,
                destinationPath: prev.destinationPath,
                endpointURL: prev.endpointURL,
                bucketName: prev.bucketName,
                cdnBaseURL: prev.cdnBaseURL,
                region: prev.region,
                customClientId: prev.customClientId,
                hasRefreshToken: refreshed.refreshToken != nil,
                expiresAtISO: refreshed.expiresAtISO,
                connectedAtISO: prev.connectedAtISO
            )
            try? connectionStore.save(updatedConn)
        }
        return refreshed
    }

    public func connectedProviderIds() -> Set<StorageProviderId> {
        var ids: Set<StorageProviderId> = [.local]
        let icloudURL = StorageProviderCatalog.icloudDriveDirectory().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: icloudURL.path) {
            ids.insert(.icloud)
        }
        for provider in StorageProviderCatalog.defaultProviders(isAppleOS: true) {
            switch provider.authKind {
            case .oauthPkce:
                if readTokenBundle(for: provider.id) != nil {
                    ids.insert(provider.id)
                }
            case .appPassword, .accessKey:
                if secretStore.read(forAccount: Self.credentialAccount(for: provider.id)) != nil,
                   connectionStore.connection(for: provider.id) != nil {
                    ids.insert(provider.id)
                }
            case .none, .nativeOs:
                break
            }
        }
        return ids
    }

    /// Cancels an in-flight loopback listener for a provider.
    public func cancelSignIn(for providerId: StorageProviderId) {
        let server = lock.withLock { activeServers.removeValue(forKey: providerId) }
        server?.stop()
    }

    /// Runs full OAuth 2.0 PKCE (`S256`) flow: resolve credentials -> loopback server -> browser -> code callback -> token exchange -> profile fetch -> Keychain.
    public func signIn(
        provider: StorageProviderDescriptor,
        customClientId: String? = nil,
        customClientSecret: String? = nil,
        preferredPort: UInt16? = nil,
        onSessionReady: (@Sendable (OAuthSignInSessionInfo) -> Void)? = nil
    ) async throws -> StoredProviderConnection {
        guard provider.authKind == .oauthPkce else {
            throw StorageError.unsupportedAuth("\(provider.displayName) does not use OAuth 2.0 PKCE.")
        }
        guard let tokenURLStr = StorageProviderCatalog.tokenEndpoint(for: provider.id),
              let tokenURL = URL(string: tokenURLStr) else {
            throw StorageError.missingTokenEndpoint(provider.displayName)
        }
        // Fail closed before starting loopback listener or opening a browser.
        guard let creds = resolvedCredentials(
            for: provider.id,
            customClientId: customClientId,
            customClientSecret: customClientSecret
        ) else {
            throw OAuthAppConfig.missingConfigError(for: provider)
        }

        let pkce = PkceChallenge.generate()
        let state = PkceChallenge.randomState()
        let server = OAuthLoopbackServer()
        let port: Int
        do {
            port = try server.start(preferredPort: preferredPort)
        } catch {
            throw StorageError.loopbackStartFailed(error.localizedDescription)
        }

        guard let authURL = StorageProviderCatalog.authorizationURL(
            for: provider,
            customClientId: creds.clientId,
            redirectPort: port,
            state: state,
            pkce: pkce
        ) else {
            server.stop()
            throw OAuthAppConfig.missingConfigError(for: provider)
        }

        lock.withLock {
            activeServers[provider.id]?.stop()
            activeServers[provider.id] = server
        }
        onSessionReady?(OAuthSignInSessionInfo(
            providerId: provider.id,
            authorizeURL: authURL,
            redirectPort: port,
            state: state
        ))

        guard browserOpener(authURL) else {
            cancelSignIn(for: provider.id)
            throw StorageError.browserLaunchFailed(provider.displayName)
        }

        let code = await Task.detached(priority: .userInitiated) {
            server.awaitAuthorizationCode(expectedState: state)
        }.value

        lock.withLock {
            _ = activeServers.removeValue(forKey: provider.id)
        }

        guard let authCode = code, !authCode.isEmpty else {
            throw StorageError.authorizationCancelledOrTimedOut(provider.displayName)
        }

        let redirectURI = "http://127.0.0.1:\(port)/callback"
        let bundle = try await exchangeCodeForToken(
            tokenURL: tokenURL,
            clientId: creds.clientId,
            code: authCode,
            redirectURI: redirectURI,
            codeVerifier: pkce.verifier,
            clientSecret: creds.clientSecret
        )

        try saveTokenBundle(bundle, for: provider.id)
        let trimmedCustom = customClientId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let customSecret = customClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !customSecret.isEmpty {
            try? secretStore.save(secret: customSecret, forAccount: Self.customClientSecretAccount(for: provider.id))
        }
        let accountIdentity = await fetchAccountIdentity(providerId: provider.id, token: bundle) ?? "Connected"
        let conn = StoredProviderConnection(
            providerId: provider.id,
            accountLabel: accountIdentity,
            destinationPath: provider.defaultDestination,
            customClientId: (trimmedCustom?.isEmpty == false) ? trimmedCustom : (creds.source == .userOverride ? creds.clientId : nil),
            hasRefreshToken: bundle.refreshToken != nil,
            expiresAtISO: bundle.expiresAtISO
        )
        try connectionStore.save(conn)
        return conn
    }

    public func exchangeCodeForToken(
        tokenURL: URL,
        clientId: String,
        code: String,
        redirectURI: String,
        codeVerifier: String,
        clientSecret: String? = nil
    ) async throws -> OAuthTokenBundle {
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        var pairs: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", clientId),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("code_verifier", codeVerifier),
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            pairs.append(("client_secret", secret))
        }
        req.httpBody = formEncode(pairs).data(using: .utf8)

        let (data, httpResp) = try await http.send(req)
        guard (200...299).contains(httpResp.statusCode) else {
            // Never echo response body verbatim if it could reflect sensitive parameters
            throw StorageError.tokenExchangeFailed(httpResp.statusCode, "Provider rejected authorization code exchange.")
        }
        let decoded = try JSONDecoder().decode(OAuthTokenHTTPResponse.self, from: data)
        let expiresISO = decoded.expiresIn.map { FastTimestamp.iso8601UTC(Date().addingTimeInterval(TimeInterval($0))) }
        return OAuthTokenBundle(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            tokenType: decoded.tokenType ?? "Bearer",
            scope: decoded.scope,
            expiresAtISO: expiresISO
        )
    }

    /// Fetches the signed-in user's real display name / email from the provider's lightweight profile endpoint.
    /// Returns `nil` when offline, unauthorized for profile scope, or malformed (caller falls back to `"Connected"`).
    public func fetchAccountIdentity(providerId: StorageProviderId, token: OAuthTokenBundle) async -> String? {
        let endpoint: (method: String, url: String)? = {
            switch providerId {
            case .googleDrive:
                return ("GET", "https://www.googleapis.com/drive/v3/about?fields=user(displayName,emailAddress)")
            case .googlePhotos:
                return ("GET", "https://www.googleapis.com/oauth2/v2/userinfo")
            case .oneDrive:
                return ("GET", "https://graph.microsoft.com/v1.0/me?$select=displayName,userPrincipalName,mail")
            case .dropbox:
                return ("POST", "https://api.dropboxapi.com/2/users/get_current_account")
            case .box:
                return ("GET", "https://api.box.com/2.0/users/me?fields=name,login")
            case .local, .icloud, .nextcloud, .s3:
                return nil
            }
        }()
        guard let spec = endpoint, let url = URL(string: spec.url) else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = spec.method
        req.timeoutInterval = 8
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        if spec.method == "POST" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("null".utf8)
        }
        do {
            let (data, resp) = try await http.send(req)
            guard (200...299).contains(resp.statusCode) else { return nil }
            return Self.parseAccountIdentity(providerId: providerId, data: data)
        } catch {
            return nil
        }
    }

    public static func parseAccountIdentity(providerId: StorageProviderId, data: Data) -> String? {
        func format(name: String?, email: String?) -> String? {
            let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let e = email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !n.isEmpty && !e.isEmpty && n.caseInsensitiveCompare(e) != .orderedSame {
                return "\(n) (\(e))"
            }
            if !n.isEmpty { return n }
            if !e.isEmpty { return e }
            return nil
        }

        switch providerId {
        case .googleDrive:
            struct Resp: Decodable {
                struct User: Decodable { let displayName: String?; let emailAddress: String? }
                let user: User?
            }
            guard let parsed = try? JSONDecoder().decode(Resp.self, from: data) else { return nil }
            return format(name: parsed.user?.displayName, email: parsed.user?.emailAddress)

        case .googlePhotos:
            struct Resp: Decodable { let name: String?; let email: String? }
            guard let parsed = try? JSONDecoder().decode(Resp.self, from: data) else { return nil }
            return format(name: parsed.name, email: parsed.email)

        case .oneDrive:
            struct Resp: Decodable {
                let displayName: String?
                let mail: String?
                let userPrincipalName: String?
            }
            guard let parsed = try? JSONDecoder().decode(Resp.self, from: data) else { return nil }
            return format(name: parsed.displayName, email: parsed.mail ?? parsed.userPrincipalName)

        case .dropbox:
            struct Resp: Decodable {
                struct Name: Decodable { let displayName: String?
                    enum CodingKeys: String, CodingKey { case displayName = "display_name" }
                }
                let email: String?
                let name: Name?
            }
            guard let parsed = try? JSONDecoder().decode(Resp.self, from: data) else { return nil }
            return format(name: parsed.name?.displayName, email: parsed.email)

        case .box:
            struct Resp: Decodable { let name: String?; let login: String? }
            guard let parsed = try? JSONDecoder().decode(Resp.self, from: data) else { return nil }
            return format(name: parsed.name, email: parsed.login)

        case .local, .icloud, .nextcloud, .s3:
            return nil
        }
    }

    /// Saves app-password (Nextcloud/WebDAV) or access-key (S3) credentials securely into SecretStore.
    public func saveCustomCredentials(
        providerId: StorageProviderId,
        endpointURL: String,
        destinationOrBucket: String,
        region: String? = nil,
        cdnBaseURL: String? = nil,
        identity: String,
        secret: String
    ) throws -> StoredProviderConnection {
        let cleanEndpoint = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleanEndpoint), let scheme = url.scheme, scheme == "https" || scheme == "http" else {
            throw StorageError.invalidEndpoint(cleanEndpoint)
        }
        let cleanId = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty, !cleanSecret.isEmpty else {
            throw StorageError.missingCredentials("Username/access key and password/secret are required.")
        }

        let payload = CustomCredentialSecret(identity: cleanId, secret: cleanSecret)
        let encoded = try JSONEncoder().encode(payload)
        guard let jsonStr = String(data: encoded, encoding: .utf8) else {
            throw StorageError.missingCredentials("Failed to serialize credentials.")
        }
        try secretStore.save(secret: jsonStr, forAccount: Self.credentialAccount(for: providerId))

        let cleanDest = destinationOrBucket.trimmingCharacters(in: .whitespacesAndNewlines)
        let conn = StoredProviderConnection(
            providerId: providerId,
            accountLabel: cleanId,
            destinationPath: cleanDest.isEmpty ? "/FerroCapture" : cleanDest,
            endpointURL: cleanEndpoint,
            bucketName: providerId == .s3 ? cleanDest : nil,
            cdnBaseURL: cdnBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            region: region?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        try connectionStore.save(conn)
        return conn
    }

    public func readCustomCredentials(for providerId: StorageProviderId) -> CustomCredentialSecret? {
        guard let raw = secretStore.read(forAccount: Self.credentialAccount(for: providerId)),
              let data = raw.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(CustomCredentialSecret.self, from: data)
    }

    public func disconnect(providerId: StorageProviderId) {
        cancelSignIn(for: providerId)
        lock.withLock {
            _ = cachedFolderIds.removeValue(forKey: providerId)
        }
        secretStore.delete(forAccount: Self.tokenAccount(for: providerId))
        secretStore.delete(forAccount: Self.credentialAccount(for: providerId))
        try? connectionStore.remove(providerId: providerId)
    }

    func cachedFolderId(for providerId: StorageProviderId) -> String? {
        lock.withLock { cachedFolderIds[providerId] }
    }

    func cacheFolderId(_ folderId: String, for providerId: StorageProviderId) {
        lock.withLock { cachedFolderIds[providerId] = folderId }
    }

    // MARK: - Live Provider Health Checks

    public func testProviderHealth(
        providerId: StorageProviderId,
        localVaultDirectory: URL = StorageProviderCatalog.defaultStateDirectory(),
        vaultItemCount: Int = 0
    ) async -> StorageHealthResult {
        let start = ContinuousClock.now
        func elapsedMs() -> Int {
            let dur = start.duration(to: .now)
            let secs = Double(dur.components.seconds)
            let attos = Double(dur.components.attoseconds) / 1e18
            return max(0, Int(((secs + attos) * 1000.0).rounded()))
        }

        switch providerId {
        case .local:
            let fm = FileManager.default
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: localVaultDirectory.path, isDirectory: &isDir) && isDir.boolValue
            let writable = exists && fm.isWritableFile(atPath: localVaultDirectory.path)
            return StorageHealthResult(
                providerId: .local,
                isHealthy: writable,
                latencyMs: elapsedMs(),
                statusLabel: writable ? "Healthy" : "Unavailable",
                detail: writable
                    ? "Local Vault healthy · \(vaultItemCount) items indexed · macOS Keychain ready"
                    : "Vault folder is missing or not writable: \(localVaultDirectory.path)"
            )

        case .icloud:
            let icloudDir = StorageProviderCatalog.icloudDriveDirectory()
            let rootExists = FileManager.default.fileExists(atPath: icloudDir.deletingLastPathComponent().path)
            if rootExists {
                try? FileManager.default.createDirectory(at: icloudDir, withIntermediateDirectories: true)
            }
            return StorageHealthResult(
                providerId: .icloud,
                isHealthy: rootExists,
                latencyMs: elapsedMs(),
                statusLabel: rootExists ? "Healthy" : "Unavailable",
                detail: rootExists
                    ? "iCloud Drive reachable at \(icloudDir.lastPathComponent)"
                    : "iCloud Drive container not found on this Mac."
            )

        case .googleDrive, .googlePhotos, .oneDrive, .dropbox, .box:
            guard let existing = readTokenBundle(for: providerId) else {
                let name = StorageProviderCatalog.provider(for: providerId)?.displayName ?? providerId.rawValue
                return StorageHealthResult(
                    providerId: providerId,
                    isHealthy: false,
                    requiresSignIn: true,
                    latencyMs: elapsedMs(),
                    statusLabel: "Sign In Required",
                    detail: "\(name) is not signed in yet. Click Sign In to run OAuth 2.0 PKCE."
                )
            }
            let activeToken = (try? await refreshTokenIfNeeded(for: providerId)) ?? existing
            return await probeOAuthProvider(providerId: providerId, token: activeToken, elapsedMs: elapsedMs)

        case .nextcloud:
            guard let conn = connectionStore.connection(for: .nextcloud),
                  let endpoint = conn.endpointURL,
                  let baseURL = URL(string: endpoint),
                  let creds = readCustomCredentials(for: .nextcloud) else {
                return StorageHealthResult(
                    providerId: .nextcloud,
                    isHealthy: false,
                    requiresSignIn: true,
                    latencyMs: elapsedMs(),
                    statusLabel: "Configure Required",
                    detail: "Enter Nextcloud server URL and app password to test WebDAV connectivity."
                )
            }
            var req = URLRequest(url: baseURL)
            req.httpMethod = "OPTIONS"
            req.timeoutInterval = 8
            let basic = Data("\(creds.identity):\(creds.secret)".utf8).base64EncodedString()
            req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
            do {
                let (_, resp) = try await http.send(req)
                let ok = (200...399).contains(resp.statusCode)
                return StorageHealthResult(
                    providerId: .nextcloud,
                    isHealthy: ok,
                    latencyMs: elapsedMs(),
                    statusLabel: ok ? "Healthy" : "HTTP \(resp.statusCode)",
                    detail: ok ? "Nextcloud WebDAV responded in \(elapsedMs()) ms" : "WebDAV returned HTTP \(resp.statusCode)"
                )
            } catch {
                return StorageHealthResult(
                    providerId: .nextcloud,
                    isHealthy: false,
                    latencyMs: elapsedMs(),
                    statusLabel: "Unreachable",
                    detail: "Could not reach Nextcloud server."
                )
            }

        case .s3:
            guard let conn = connectionStore.connection(for: .s3),
                  let endpoint = conn.endpointURL,
                  let bucket = conn.bucketName,
                  let creds = readCustomCredentials(for: .s3) else {
                return StorageHealthResult(
                    providerId: .s3,
                    isHealthy: false,
                    requiresSignIn: true,
                    latencyMs: elapsedMs(),
                    statusLabel: "Configure Required",
                    detail: "Configure S3 endpoint, bucket, access key, and secret to test connectivity."
                )
            }
            guard let base = URL(string: endpoint) else {
                return StorageHealthResult(providerId: .s3, isHealthy: false, latencyMs: elapsedMs(), statusLabel: "Invalid URL", detail: "S3 endpoint URL is invalid.")
            }
            let targetURL = base.appendingPathComponent(bucket)
            var req = URLRequest(url: targetURL)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 8
            AwsSigV4Signer.sign(
                request: &req,
                accessKey: creds.identity,
                secretKey: creds.secret,
                region: conn.region ?? "us-east-1",
                payloadData: Data()
            )
            do {
                let (_, resp) = try await http.send(req)
                let ok = (200...299).contains(resp.statusCode)
                return StorageHealthResult(
                    providerId: .s3,
                    isHealthy: ok,
                    latencyMs: elapsedMs(),
                    statusLabel: ok ? "Healthy" : "HTTP \(resp.statusCode)",
                    detail: ok ? "S3 bucket '\(bucket)' reachable in \(elapsedMs()) ms" : "S3 HEAD returned HTTP \(resp.statusCode)"
                )
            } catch {
                return StorageHealthResult(
                    providerId: .s3,
                    isHealthy: false,
                    latencyMs: elapsedMs(),
                    statusLabel: "Unreachable",
                    detail: "Could not reach S3 endpoint."
                )
            }
        }
    }

    private func probeOAuthProvider(
        providerId: StorageProviderId,
        token: OAuthTokenBundle,
        elapsedMs: () -> Int
    ) async -> StorageHealthResult {
        let probe: (String, String)? = {
            switch providerId {
            case .googleDrive: return ("GET", "https://www.googleapis.com/drive/v3/about?fields=user(displayName)")
            case .googlePhotos: return ("GET", "https://photoslibrary.googleapis.com/v1/albums?pageSize=1")
            case .oneDrive: return ("GET", "https://graph.microsoft.com/v1.0/me/drive?$select=id,driveType")
            case .dropbox: return ("POST", "https://api.dropboxapi.com/2/users/get_current_account")
            case .box: return ("GET", "https://api.box.com/2.0/users/me")
            default: return nil
            }
        }()
        guard let (method, urlStr) = probe, let url = URL(string: urlStr) else {
            return StorageHealthResult(providerId: providerId, isHealthy: true, latencyMs: elapsedMs(), statusLabel: "Ready", detail: "OAuth token present in Keychain.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 8
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        if method == "POST" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("null".utf8)
        }
        do {
            let (_, resp) = try await http.send(req)
            let ok = (200...299).contains(resp.statusCode)
            let needsReauth = resp.statusCode == 401
            return StorageHealthResult(
                providerId: providerId,
                isHealthy: ok,
                requiresSignIn: needsReauth,
                latencyMs: elapsedMs(),
                statusLabel: ok ? "Healthy" : (needsReauth ? "Token Expired" : "HTTP \(resp.statusCode)"),
                detail: ok
                    ? "\(providerId.rawValue) API reachable (\(elapsedMs()) ms)"
                    : (needsReauth ? "Stored token expired — click Sign In to reconnect." : "Provider returned HTTP \(resp.statusCode).")
            )
        } catch {
            return StorageHealthResult(
                providerId: providerId,
                isHealthy: false,
                latencyMs: elapsedMs(),
                statusLabel: "Offline",
                detail: "Network unavailable; uploads will queue safely in the offline DLQ."
            )
        }
    }

    private func formEncode(_ pairs: [(String, String)]) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return pairs.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }
}

public struct CustomCredentialSecret: Codable, Sendable, Equatable {
    public let identity: String
    public let secret: String

    public init(identity: String, secret: String) {
        self.identity = identity
        self.secret = secret
    }
}

// MARK: - AWS SigV4 Signer (Zero-Dep CryptoKit HMAC-SHA256)

enum AwsSigV4Signer {
    static func sign(
        request: inout URLRequest,
        accessKey: String,
        secretKey: String,
        region: String,
        payloadData: Data,
        service: String = "s3",
        date: Date = Date()
    ) {
        guard let url = request.url, let host = url.host else { return }
        let iso = compactAmzDate(date)
        let dateStamp = String(iso.prefix(8))
        let payloadHash = sha256Hex(payloadData)

        let hostHeader = url.port.map { "\($0)" }.map { "\(host):\($0)" } ?? host
        request.setValue(hostHeader, forHTTPHeaderField: "Host")
        request.setValue(iso, forHTTPHeaderField: "x-amz-date")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")

        let method = request.httpMethod ?? "PUT"
        let canonicalURI = url.path.isEmpty ? "/" : url.path
        let canonicalQuery = url.query ?? ""
        let canonicalHeaders = "host:\(hostHeader)\nx-amz-content-sha256:\(payloadHash)\nx-amz-date:\(iso)\n"
        let signedHeaders = "host;x-amz-content-sha256;x-amz-date"
        let canonicalRequest = "\(method)\n\(canonicalURI)\n\(canonicalQuery)\n\(canonicalHeaders)\n\(signedHeaders)\n\(payloadHash)"

        let scope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = "AWS4-HMAC-SHA256\n\(iso)\n\(scope)\n\(sha256Hex(Data(canonicalRequest.utf8)))"

        let kDate = hmac(key: Data("AWS4\(secretKey)".utf8), data: Data(dateStamp.utf8))
        let kRegion = hmac(key: kDate, data: Data(region.utf8))
        let kService = hmac(key: kRegion, data: Data(service.utf8))
        let kSigning = hmac(key: kService, data: Data("aws4_request".utf8))
        let signature = hmac(key: kSigning, data: Data(stringToSign.utf8)).map { String(format: "%02x", $0) }.joined()

        request.setValue(
            "AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization"
        )
    }

    private static func hmac(key: Data, data: Data) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(mac)
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func compactAmzDate(_ date: Date) -> String {
        FastTimestamp.iso8601UTC(date)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
    }
}

// MARK: - Provider Upload Adapters (All 9 Providers)

public struct AdapterUploadOutcome: Sendable, Equatable {
    public let remotePath: String
    public let shareLink: String?

    public init(remotePath: String, shareLink: String? = nil) {
        self.remotePath = remotePath
        self.shareLink = shareLink
    }
}

public protocol StorageUploadAdapter: Sendable {
    var providerId: StorageProviderId { get }
    func upload(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome
}

public struct LocalFolderUploadAdapter: StorageUploadAdapter, Sendable {
    public let providerId: StorageProviderId = .local
    public let destinationDirectory: URL

    public init(destinationDirectory: URL = StorageProviderCatalog.defaultStateDirectory()) {
        self.destinationDirectory = destinationDirectory
    }

    public func upload(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let dest = destinationDirectory.appendingPathComponent(envelope.fileName)
        if !FileManager.default.fileExists(atPath: dest.path) {
            try data.write(to: dest, options: .atomic)
        }
        return AdapterUploadOutcome(remotePath: dest.path, shareLink: nil)
    }
}

public struct ICloudDriveUploadAdapter: StorageUploadAdapter, Sendable {
    public let providerId: StorageProviderId = .icloud
    public let destinationDirectory: URL

    public init(destinationDirectory: URL = StorageProviderCatalog.icloudDriveDirectory()) {
        self.destinationDirectory = destinationDirectory
    }

    public func upload(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let root = destinationDirectory.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw StorageError.icloudUnavailable
        }
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let dest = destinationDirectory.appendingPathComponent(envelope.fileName)
        try data.write(to: dest, options: .atomic)
        return AdapterUploadOutcome(remotePath: dest.path, shareLink: nil)
    }
}

public struct RemoteProviderUploadAdapter: StorageUploadAdapter, Sendable {
    public let providerId: StorageProviderId
    private let orchestrator: OAuthPkceOrchestrator
    private let http: HTTPTransport

    public init(
        providerId: StorageProviderId,
        orchestrator: OAuthPkceOrchestrator,
        http: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.providerId = providerId
        self.orchestrator = orchestrator
        self.http = http
    }

    public func upload(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        switch providerId {
        case .googleDrive:
            return try await uploadGoogleDrive(envelope: envelope, data: data)
        case .googlePhotos:
            return try await uploadGooglePhotos(envelope: envelope, data: data)
        case .oneDrive:
            return try await uploadOneDrive(envelope: envelope, data: data)
        case .dropbox:
            return try await uploadDropbox(envelope: envelope, data: data)
        case .box:
            return try await uploadBox(envelope: envelope, data: data)
        case .nextcloud:
            return try await uploadNextcloud(envelope: envelope, data: data)
        case .s3:
            return try await uploadS3(envelope: envelope, data: data)
        case .local, .icloud:
            throw StorageError.unsupportedAuth("Use local or iCloud adapter for \(providerId.rawValue).")
        }
    }

    private func requireToken() async throws -> OAuthTokenBundle {
        try await orchestrator.refreshTokenIfNeeded(for: providerId)
    }

    private static let oneDriveSinglePutLimitBytes = 4 * 1024 * 1024
    /// 3.2 MiB (10 × 320 KiB), matching Microsoft Graph resumable upload alignment requirements.
    private static let oneDriveChunkSizeBytes = 3_276_800
    private static let defaultFolderName = "FerroCapture"

    private func uploadGoogleDrive(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let token = try await requireToken()
        let folderId = await resolveGoogleDriveFolderId(token: token)
        let boundary = "ferro-\(UUID().uuidString)"
        let meta: String
        if let folderId, !folderId.isEmpty {
            meta = #"{"name":"\#(escapeJSON(envelope.fileName))","parents":["\#(escapeJSON(folderId))"]}"#
        } else {
            meta = #"{"name":"\#(escapeJSON(envelope.fileName))"}"#
        }
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n\(meta)\r\n".utf8))
        body.append(Data("--\(boundary)\r\nContent-Type: \(mimeType(for: envelope.fileName))\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,webViewLink")!)
        req.httpMethod = "POST"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (respData, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "Google Drive rejected upload.")
        }
        struct DriveResp: Decodable { let id: String?; let webViewLink: String? }
        let parsed = try? JSONDecoder().decode(DriveResp.self, from: respData)
        return AdapterUploadOutcome(
            remotePath: "google-drive://\(parsed?.id ?? envelope.fileName)",
            shareLink: parsed?.webViewLink
        )
    }

    private func resolveGoogleDriveFolderId(token: OAuthTokenBundle) async -> String? {
        if let cached = orchestrator.cachedFolderId(for: .googleDrive) {
            return cached
        }
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")
        let query = "mimeType = 'application/vnd.google-apps.folder' and name = '\(Self.defaultFolderName)' and trashed = false"
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name)"),
            URLQueryItem(name: "spaces", value: "drive"),
        ]
        guard let listURL = comps?.url else { return nil }
        var listReq = URLRequest(url: listURL)
        listReq.httpMethod = "GET"
        listReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (listData, listResp) = try await http.send(listReq)
            guard (200...299).contains(listResp.statusCode) else { return nil }
            struct DriveFileList: Decodable {
                struct Entry: Decodable { let id: String? }
                let files: [Entry]?
            }
            if let existingId = (try? JSONDecoder().decode(DriveFileList.self, from: listData))?.files?.first?.id,
               !existingId.isEmpty {
                orchestrator.cacheFolderId(existingId, for: .googleDrive)
                return existingId
            }
        } catch {
            return nil
        }

        var createReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?fields=id")!)
        createReq.httpMethod = "POST"
        createReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = Data(
            #"{"name":"\#(Self.defaultFolderName)","mimeType":"application/vnd.google-apps.folder"}"#.utf8
        )
        do {
            let (createData, createResp) = try await http.send(createReq)
            guard (200...299).contains(createResp.statusCode) else { return nil }
            struct CreatedFolder: Decodable { let id: String? }
            if let newId = (try? JSONDecoder().decode(CreatedFolder.self, from: createData))?.id,
               !newId.isEmpty {
                orchestrator.cacheFolderId(newId, for: .googleDrive)
                return newId
            }
        } catch {
            return nil
        }
        return nil
    }

    private func uploadGooglePhotos(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let token = try await requireToken()
        // Step 1: Raw bytes upload (photoslibrary.appendonly scope; supportsShareLink == false)
        var uploadReq = URLRequest(url: URL(string: "https://photoslibrary.googleapis.com/v1/uploads")!)
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        uploadReq.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        uploadReq.setValue("raw", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        uploadReq.setValue(mimeType(for: envelope.fileName), forHTTPHeaderField: "X-Goog-Upload-Content-Type")
        uploadReq.httpBody = data

        let (tokenData, uploadResp) = try await http.send(uploadReq)
        guard (200...299).contains(uploadResp.statusCode),
              let uploadToken = String(data: tokenData, encoding: .utf8),
              !uploadToken.isEmpty else {
            throw StorageError.uploadFailed(uploadResp.statusCode, "Google Photos upload bytes step failed.")
        }

        // Step 2: Create media item in app-created scope
        struct BatchCreateReq: Encodable {
            struct NewItem: Encodable {
                struct SimpleItem: Encodable {
                    let uploadToken: String
                    let fileName: String
                }
                let description: String
                let simpleMediaItem: SimpleItem
            }
            let newMediaItems: [NewItem]
        }
        var createReq = URLRequest(url: URL(string: "https://photoslibrary.googleapis.com/v1/mediaItems:batchCreate")!)
        createReq.httpMethod = "POST"
        createReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = try JSONEncoder().encode(BatchCreateReq(newMediaItems: [
            .init(description: "Captured by FerroCapture", simpleMediaItem: .init(uploadToken: uploadToken, fileName: envelope.fileName)),
        ]))
        let (_, createResp) = try await http.send(createReq)
        guard (200...299).contains(createResp.statusCode) else {
            throw StorageError.uploadFailed(createResp.statusCode, "Google Photos media item creation failed.")
        }
        // Google Photos removed API share links in 2025; always return nil shareLink.
        return AdapterUploadOutcome(remotePath: "google-photos://FerroCapture/\(envelope.fileName)", shareLink: nil)
    }

    private func uploadOneDrive(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let token = try await requireToken()
        let encodedName = envelope.fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? envelope.fileName
        if data.count > Self.oneDriveSinglePutLimitBytes {
            return try await uploadOneDriveChunked(
                envelope: envelope,
                encodedName: encodedName,
                data: data,
                token: token
            )
        }
        let url = URL(string: "https://graph.microsoft.com/v1.0/me/drive/special/approot:/\(encodedName):/content")!
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue(mimeType(for: envelope.fileName), forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (respData, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "OneDrive rejected upload.")
        }
        struct GraphItem: Decodable { let id: String?; let webUrl: String? }
        let parsed = try? JSONDecoder().decode(GraphItem.self, from: respData)
        return AdapterUploadOutcome(
            remotePath: "/Apps/FerroCapture/\(envelope.fileName)",
            shareLink: parsed?.webUrl
        )
    }

    private func uploadOneDriveChunked(
        envelope: UploadEnvelope,
        encodedName: String,
        data: Data,
        token: OAuthTokenBundle
    ) async throws -> AdapterUploadOutcome {
        let sessionURL = URL(string: "https://graph.microsoft.com/v1.0/me/drive/special/approot:/\(encodedName):/createUploadSession")!
        var sessionReq = URLRequest(url: sessionURL)
        sessionReq.httpMethod = "POST"
        sessionReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        sessionReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        sessionReq.httpBody = Data(
            #"{"item":{"@microsoft.graph.conflictBehavior":"rename","name":"\#(escapeJSON(envelope.fileName))"}}"#.utf8
        )

        let (sessionData, sessionResp) = try await http.send(sessionReq)
        guard (200...299).contains(sessionResp.statusCode) else {
            throw StorageError.uploadFailed(sessionResp.statusCode, "OneDrive failed to create upload session.")
        }
        struct UploadSessionResp: Decodable { let uploadUrl: String? }
        guard let uploadUrlString = (try? JSONDecoder().decode(UploadSessionResp.self, from: sessionData))?.uploadUrl,
              let uploadURL = URL(string: uploadUrlString) else {
            throw StorageError.uploadFailed(sessionResp.statusCode, "OneDrive upload session response missing uploadUrl.")
        }

        let total = data.count
        var offset = 0
        var finalData = Data()
        while offset < total {
            let end = min(offset + Self.oneDriveChunkSizeBytes, total)
            let chunk = data.subdata(in: offset..<end)
            var chunkReq = URLRequest(url: uploadURL)
            chunkReq.httpMethod = "PUT"
            chunkReq.setValue("\(chunk.count)", forHTTPHeaderField: "Content-Length")
            chunkReq.setValue("bytes \(offset)-\(end - 1)/\(total)", forHTTPHeaderField: "Content-Range")
            chunkReq.httpBody = chunk

            let (chunkData, chunkResp) = try await http.send(chunkReq)
            guard (200...299).contains(chunkResp.statusCode) else {
                throw StorageError.uploadFailed(chunkResp.statusCode, "OneDrive chunk upload failed at byte offset \(offset).")
            }
            finalData = chunkData
            offset = end
        }

        struct GraphItem: Decodable { let id: String?; let webUrl: String? }
        let parsed = try? JSONDecoder().decode(GraphItem.self, from: finalData)
        return AdapterUploadOutcome(
            remotePath: "/Apps/FerroCapture/\(envelope.fileName)",
            shareLink: parsed?.webUrl
        )
    }

    private func uploadDropbox(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let token = try await requireToken()
        let dbPath = "/Apps/FerroCapture/\(envelope.fileName)"
        var req = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/upload")!)
        req.httpMethod = "POST"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue(#"{"path":"\#(escapeJSON(dbPath))","mode":"add","autorename":true}"#, forHTTPHeaderField: "Dropbox-API-Arg")
        req.httpBody = data

        let (respData, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "Dropbox rejected upload.")
        }
        struct DropboxFileMeta: Decodable {
            let pathDisplay: String?
            let pathLower: String?
            enum CodingKeys: String, CodingKey {
                case pathDisplay = "path_display"
                case pathLower = "path_lower"
            }
        }
        let uploadedMeta = try? JSONDecoder().decode(DropboxFileMeta.self, from: respData)
        let actualPath = uploadedMeta?.pathDisplay ?? uploadedMeta?.pathLower ?? dbPath
        let shareLink = await createDropboxShareLink(path: actualPath, token: token)
        return AdapterUploadOutcome(remotePath: actualPath, shareLink: shareLink)
    }

    private func createDropboxShareLink(path: String, token: OAuthTokenBundle) async -> String? {
        var req = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/sharing/create_shared_link_with_settings")!)
        req.httpMethod = "POST"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(
            #"{"path":"\#(escapeJSON(path))","settings":{"requested_visibility":"public"}}"#.utf8
        )
        do {
            let (respData, resp) = try await http.send(req)
            if (200...299).contains(resp.statusCode) {
                struct SharedLinkResp: Decodable { let url: String? }
                if let url = (try? JSONDecoder().decode(SharedLinkResp.self, from: respData))?.url,
                   !url.isEmpty {
                    return url
                }
                return nil
            }
            if resp.statusCode == 409 {
                struct ConflictResp: Decodable {
                    struct ErrorDetail: Decodable {
                        struct AlreadyExists: Decodable {
                            struct Meta: Decodable { let url: String? }
                            let metadata: Meta?
                        }
                        let sharedLinkAlreadyExists: AlreadyExists?
                        enum CodingKeys: String, CodingKey {
                            case sharedLinkAlreadyExists = "shared_link_already_exists"
                        }
                    }
                    let error: ErrorDetail?
                }
                if let existing = (try? JSONDecoder().decode(ConflictResp.self, from: respData))?
                    .error?.sharedLinkAlreadyExists?.metadata?.url,
                   !existing.isEmpty {
                    return existing
                }
                return await listExistingDropboxShareLink(path: path, token: token)
            }
        } catch {
            return nil
        }
        return nil
    }

    private func listExistingDropboxShareLink(path: String, token: OAuthTokenBundle) async -> String? {
        var req = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/sharing/list_shared_links")!)
        req.httpMethod = "POST"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"path":"\#(escapeJSON(path))","direct_only":true}"#.utf8)
        do {
            let (respData, resp) = try await http.send(req)
            guard (200...299).contains(resp.statusCode) else { return nil }
            struct ListLinksResp: Decodable {
                struct LinkEntry: Decodable { let url: String? }
                let links: [LinkEntry]?
            }
            if let url = (try? JSONDecoder().decode(ListLinksResp.self, from: respData))?.links?.first?.url,
               !url.isEmpty {
                return url
            }
        } catch {
            return nil
        }
        return nil
    }

    private func uploadBox(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        let token = try await requireToken()
        let folderId = await resolveBoxFolderId(token: token)
        let boundary = "ferro-\(UUID().uuidString)"
        let attrs = #"{"name":"\#(escapeJSON(envelope.fileName))","parent":{"id":"\#(escapeJSON(folderId))"}}"#
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"attributes\"\r\n\r\n\(attrs)\r\n".utf8))
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(envelope.fileName)\"\r\nContent-Type: \(mimeType(for: envelope.fileName))\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: URL(string: "https://upload.box.com/api/2.0/files/content")!)
        req.httpMethod = "POST"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (respData, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "Box rejected upload.")
        }
        struct BoxUploadResp: Decodable {
            struct Entry: Decodable { let id: String? }
            let entries: [Entry]?
        }
        let fileId = (try? JSONDecoder().decode(BoxUploadResp.self, from: respData))?.entries?.first?.id
        let shareLink: String?
        if let fileId, !fileId.isEmpty {
            shareLink = await createBoxShareLink(fileId: fileId, token: token)
        } else {
            shareLink = nil
        }
        return AdapterUploadOutcome(remotePath: "/FerroCapture/\(envelope.fileName)", shareLink: shareLink)
    }

    private func resolveBoxFolderId(token: OAuthTokenBundle) async -> String {
        if let cached = orchestrator.cachedFolderId(for: .box) {
            return cached
        }
        let listURL = URL(string: "https://api.box.com/2.0/folders/0/items?fields=id,name,type&limit=100")!
        var listReq = URLRequest(url: listURL)
        listReq.httpMethod = "GET"
        listReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (listData, listResp) = try await http.send(listReq)
            guard (200...299).contains(listResp.statusCode) else { return "0" }
            struct BoxItemsResp: Decodable {
                struct Entry: Decodable {
                    let id: String?
                    let name: String?
                    let type: String?
                }
                let entries: [Entry]?
            }
            if let existing = (try? JSONDecoder().decode(BoxItemsResp.self, from: listData))?
                .entries?.first(where: { $0.type == "folder" && $0.name == Self.defaultFolderName })?.id,
               !existing.isEmpty {
                orchestrator.cacheFolderId(existing, for: .box)
                return existing
            }
        } catch {
            return "0"
        }

        var createReq = URLRequest(url: URL(string: "https://api.box.com/2.0/folders")!)
        createReq.httpMethod = "POST"
        createReq.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        createReq.httpBody = Data(#"{"name":"\#(Self.defaultFolderName)","parent":{"id":"0"}}"#.utf8)
        do {
            let (createData, createResp) = try await http.send(createReq)
            if (200...299).contains(createResp.statusCode) {
                struct BoxFolderResp: Decodable { let id: String? }
                if let newId = (try? JSONDecoder().decode(BoxFolderResp.self, from: createData))?.id,
                   !newId.isEmpty {
                    orchestrator.cacheFolderId(newId, for: .box)
                    return newId
                }
            } else if createResp.statusCode == 409 {
                struct BoxConflictResp: Decodable {
                    struct ContextInfo: Decodable {
                        struct Conflict: Decodable { let id: String? }
                        let conflicts: [Conflict]?
                    }
                    let contextInfo: ContextInfo?
                    enum CodingKeys: String, CodingKey {
                        case contextInfo = "context_info"
                    }
                }
                if let conflictId = (try? JSONDecoder().decode(BoxConflictResp.self, from: createData))?
                    .contextInfo?.conflicts?.first?.id,
                   !conflictId.isEmpty {
                    orchestrator.cacheFolderId(conflictId, for: .box)
                    return conflictId
                }
            }
        } catch {
            return "0"
        }
        return "0"
    }

    private func createBoxShareLink(fileId: String, token: OAuthTokenBundle) async -> String? {
        let encodedId = fileId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileId
        guard let url = URL(string: "https://api.box.com/2.0/files/\(encodedId)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("\(token.tokenType) \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"shared_link":{"access":"open"}}"#.utf8)
        do {
            let (respData, resp) = try await http.send(req)
            guard (200...299).contains(resp.statusCode) else { return nil }
            struct BoxShareResp: Decodable {
                struct SharedLink: Decodable { let url: String? }
                let sharedLink: SharedLink?
                enum CodingKeys: String, CodingKey {
                    case sharedLink = "shared_link"
                }
            }
            if let shareURL = (try? JSONDecoder().decode(BoxShareResp.self, from: respData))?.sharedLink?.url,
               !shareURL.isEmpty {
                return shareURL
            }
        } catch {
            return nil
        }
        return nil
    }

    private func uploadNextcloud(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        guard let conn = orchestrator.connectionStore.connection(for: .nextcloud),
              let endpoint = conn.endpointURL,
              let creds = orchestrator.readCustomCredentials(for: .nextcloud),
              let base = URL(string: endpoint) else {
            throw StorageError.missingCredentials("Configure Nextcloud server URL and app password first.")
        }
        let basic = Data("\(creds.identity):\(creds.secret)".utf8).base64EncodedString()
        let folderURL = base
            .appendingPathComponent("remote.php/dav/files")
            .appendingPathComponent(creds.identity)
            .appendingPathComponent(Self.defaultFolderName, isDirectory: true)

        var mkcolReq = URLRequest(url: folderURL)
        mkcolReq.httpMethod = "MKCOL"
        mkcolReq.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let (_, mkcolResp) = try await http.send(mkcolReq)
        guard mkcolResp.statusCode == 201 || mkcolResp.statusCode == 405 || (200...299).contains(mkcolResp.statusCode) else {
            throw StorageError.uploadFailed(mkcolResp.statusCode, "Nextcloud WebDAV MKCOL failed.")
        }

        let target = folderURL.appendingPathComponent(envelope.fileName)
        var req = URLRequest(url: target)
        req.httpMethod = "PUT"
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        req.setValue(mimeType(for: envelope.fileName), forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (_, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "Nextcloud WebDAV PUT failed.")
        }
        let ocsLink = await createNextcloudOcsShareLink(
            base: base,
            remoteFilePath: "/\(Self.defaultFolderName)/\(envelope.fileName)",
            basicAuth: basic
        )
        return AdapterUploadOutcome(remotePath: target.absoluteString, shareLink: ocsLink ?? target.absoluteString)
    }

    private func createNextcloudOcsShareLink(
        base: URL,
        remoteFilePath: String,
        basicAuth: String
    ) async -> String? {
        var comps = URLComponents(
            url: base.appendingPathComponent("ocs/v2.php/apps/files_sharing/api/v1/shares"),
            resolvingAgainstBaseURL: false
        )
        comps?.queryItems = [URLQueryItem(name: "format", value: "json")]
        guard let ocsURL = comps?.url else { return nil }

        var req = URLRequest(url: ocsURL)
        req.httpMethod = "POST"
        req.setValue("Basic \(basicAuth)", forHTTPHeaderField: "Authorization")
        req.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encodedPath = remoteFilePath.addingPercentEncoding(withAllowedCharacters: allowed) ?? remoteFilePath
        req.httpBody = Data("path=\(encodedPath)&shareType=3".utf8)
        do {
            let (respData, resp) = try await http.send(req)
            guard (200...299).contains(resp.statusCode) else { return nil }
            struct OcsShareResp: Decodable {
                struct Ocs: Decodable {
                    struct DataPayload: Decodable { let url: String? }
                    let data: DataPayload?
                }
                let ocs: Ocs?
            }
            if let shareURL = (try? JSONDecoder().decode(OcsShareResp.self, from: respData))?.ocs?.data?.url,
               !shareURL.isEmpty {
                return shareURL
            }
        } catch {
            return nil
        }
        return nil
    }

    private func uploadS3(envelope: UploadEnvelope, data: Data) async throws -> AdapterUploadOutcome {
        guard let conn = orchestrator.connectionStore.connection(for: .s3),
              let endpoint = conn.endpointURL,
              let bucket = conn.bucketName,
              let creds = orchestrator.readCustomCredentials(for: .s3),
              let base = URL(string: endpoint) else {
            throw StorageError.missingCredentials("Configure S3 endpoint, bucket, and access key first.")
        }
        let target = base
            .appendingPathComponent(bucket)
            .appendingPathComponent(envelope.fileName)
        var req = URLRequest(url: target)
        req.httpMethod = "PUT"
        req.setValue(mimeType(for: envelope.fileName), forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        AwsSigV4Signer.sign(
            request: &req,
            accessKey: creds.identity,
            secretKey: creds.secret,
            region: conn.region ?? "us-east-1",
            payloadData: data
        )

        let (_, resp) = try await http.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw StorageError.uploadFailed(resp.statusCode, "S3 upload rejected.")
        }
        let shareURL: String? = conn.cdnBaseURL.flatMap { cdn in
            let trimmed = cdn.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return trimmed.isEmpty ? nil : "\(trimmed)/\(envelope.fileName)"
        }
        return AdapterUploadOutcome(remotePath: "s3://\(bucket)/\(envelope.fileName)", shareLink: shareURL)
    }

    private func mimeType(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "pdf": return "application/pdf"
        case "srt", "txt", "md": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private func escapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

// MARK: - EIP Idempotent Upload Router + Persistent Offline Dead Letter Queue

private struct PersistedUploadRouterState: Codable {
    let completedDigests: [String]
    let receipts: [UploadReceipt]
    let dlq: [UploadEnvelope]
}

public struct IdempotentUploadRouter: Sendable {
    public private(set) var completedDigests: Set<String> = []
    public private(set) var receipts: [UploadReceipt] = []
    public private(set) var dlq: [UploadEnvelope] = []

    public init() {}

    public mutating func enqueue(_ envelope: UploadEnvelope, isOnline: Bool, remotePathOverride: String? = nil) -> UploadReceipt {
        let now = FastTimestamp.iso8601UTC()
        let key = "\(envelope.providerId.rawValue):\(envelope.sha256)"
        if completedDigests.contains(key) {
            let dup = UploadReceipt(
                correlationId: envelope.correlationId,
                providerId: envelope.providerId,
                fileName: envelope.fileName,
                sha256: envelope.sha256,
                status: .deduplicated,
                remotePath: remotePathOverride ?? "\(envelope.providerId.rawValue)/\(envelope.fileName)",
                timestampISO: now
            )
            receipts.append(dup)
            return dup
        }
        guard isOnline else {
            if !dlq.contains(where: { $0.providerId == envelope.providerId && $0.sha256 == envelope.sha256 }) {
                dlq.append(envelope)
            }
            let queued = UploadReceipt(
                correlationId: envelope.correlationId,
                providerId: envelope.providerId,
                fileName: envelope.fileName,
                sha256: envelope.sha256,
                status: .queuedOffline,
                remotePath: "pending://\(envelope.providerId.rawValue)/\(envelope.fileName)",
                timestampISO: now
            )
            receipts.append(queued)
            return queued
        }
        completedDigests.insert(key)
        let ok = UploadReceipt(
            correlationId: envelope.correlationId,
            providerId: envelope.providerId,
            fileName: envelope.fileName,
            sha256: envelope.sha256,
            status: .uploaded,
            remotePath: remotePathOverride ?? "\(envelope.providerId.rawValue)/\(envelope.fileName)",
            timestampISO: now
        )
        receipts.append(ok)
        return ok
    }

    public mutating func retryDlq(isOnline: Bool) -> [UploadReceipt] {
        guard isOnline else { return [] }
        let pending = dlq
        dlq.removeAll()
        return pending.map { enqueue($0, isOnline: true) }
    }

    public func save(to fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let state = PersistedUploadRouterState(
            completedDigests: Array(completedDigests).sorted(),
            receipts: Array(receipts.suffix(200)),
            dlq: dlq
        )
        let data = try JSONEncoder().encode(state)
        try data.write(to: fileURL, options: .atomic)
    }

    public static func load(from fileURL: URL) -> IdempotentUploadRouter {
        var router = IdempotentUploadRouter()
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(PersistedUploadRouterState.self, from: data) else {
            return router
        }
        router.completedDigests = Set(state.completedDigests)
        router.receipts = state.receipts
        router.dlq = state.dlq
        return router
    }
}

// MARK: - Live Upload Coordinator (Adapter Dispatch + Persistent DLQ)

public final class StorageUploadService: @unchecked Sendable {
    public let orchestrator: OAuthPkceOrchestrator
    private let stateURL: URL
    private let localFolder: URL
    private let http: HTTPTransport
    private let lock = OSAllocatedUnfairLock()
    private var router: IdempotentUploadRouter

    public init(
        orchestrator: OAuthPkceOrchestrator = OAuthPkceOrchestrator(),
        stateDirectory: URL = StorageProviderCatalog.defaultStateDirectory(),
        http: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.orchestrator = orchestrator
        self.localFolder = stateDirectory
        self.stateURL = stateDirectory.appendingPathComponent("upload-queue.json")
        self.http = http
        self.router = IdempotentUploadRouter.load(from: stateURL)
    }

    public func queuedCount() -> Int {
        lock.withLock { router.dlq.count }
    }

    public func receiptCount() -> Int {
        lock.withLock { router.receipts.count }
    }

    public func adapter(for providerId: StorageProviderId) -> StorageUploadAdapter {
        switch providerId {
        case .local:
            return LocalFolderUploadAdapter(destinationDirectory: localFolder)
        case .icloud:
            return ICloudDriveUploadAdapter()
        default:
            return RemoteProviderUploadAdapter(providerId: providerId, orchestrator: orchestrator, http: http)
        }
    }

    public func upload(
        envelope: UploadEnvelope,
        fileURL: URL,
        isOnline: Bool
    ) async -> (receipt: UploadReceipt, shareLink: String?, errorMessage: String?) {
        let key = "\(envelope.providerId.rawValue):\(envelope.sha256)"
        let alreadyDone = lock.withLock { router.completedDigests.contains(key) }
        if alreadyDone {
            let dup = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(envelope, isOnline: true)
                try? router.save(to: stateURL)
                return r
            }
            return (dup, nil, nil)
        }

        guard isOnline else {
            let queued = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(envelope, isOnline: false)
                try? router.save(to: stateURL)
                return r
            }
            return (queued, nil, nil)
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            let queued = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(envelope, isOnline: false)
                try? router.save(to: stateURL)
                return r
            }
            return (queued, nil, StorageError.fileMissing(envelope.fileName).localizedDescription)
        }

        do {
            let outcome = try await adapter(for: envelope.providerId).upload(envelope: envelope, data: data)
            let receipt = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(envelope, isOnline: true, remotePathOverride: outcome.remotePath)
                try? router.save(to: stateURL)
                return r
            }
            return (receipt, outcome.shareLink, nil)
        } catch {
            let queued = lock.withLock { () -> UploadReceipt in
                let r = router.enqueue(envelope, isOnline: false)
                try? router.save(to: stateURL)
                return r
            }
            return (queued, nil, error.localizedDescription)
        }
    }

    public func retryPendingQueue(isOnline: Bool) -> [UploadReceipt] {
        lock.withLock {
            let out = router.retryDlq(isOnline: isOnline)
            try? router.save(to: stateURL)
            return out
        }
    }
}
