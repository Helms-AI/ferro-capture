using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace FerroCapture.Windows;

public enum StorageAuthKind
{
    None,
    OAuthPkce,
    NativeOs,
    AppPassword,
    AccessKey,
}

public enum UploadStatus
{
    Uploaded,
    Deduplicated,
    QueuedOffline,
}

public enum StorageProviderAvailability
{
    Available,
    ComingSoon,
}

public sealed record OAuthAppCredentials(string ClientId, string? ClientSecret = null);

/// <summary>
/// Resolves public desktop OAuth credentials strictly from runtime environment variables
/// (<c>FERRO_OAUTH_*</c>) or optional user-supplied BYO overrides. Zero placeholder IDs are committed.
/// </summary>
public static class OAuthAppConfig
{
    public static string? EnvClientIdKey(string providerId) => providerId switch
    {
        "google-drive" or "google-photos" => "FERRO_OAUTH_GOOGLE_CLIENT_ID",
        "onedrive" => "FERRO_OAUTH_ONEDRIVE_CLIENT_ID",
        "dropbox" => "FERRO_OAUTH_DROPBOX_CLIENT_ID",
        "box" => "FERRO_OAUTH_BOX_CLIENT_ID",
        _ => null,
    };

    public static string? EnvClientSecretKey(string providerId) => providerId switch
    {
        "google-drive" or "google-photos" => "FERRO_OAUTH_GOOGLE_CLIENT_SECRET",
        "onedrive" => "FERRO_OAUTH_ONEDRIVE_CLIENT_SECRET",
        "dropbox" => "FERRO_OAUTH_DROPBOX_CLIENT_SECRET",
        "box" => "FERRO_OAUTH_BOX_CLIENT_SECRET",
        _ => null,
    };

    public static OAuthAppCredentials? Resolve(
        string providerId,
        string? customClientId = null,
        string? customClientSecret = null,
        IReadOnlyDictionary<string, string>? environment = null)
    {
        var custom = customClientId?.Trim();
        if (!string.IsNullOrEmpty(custom))
        {
            var secret = string.IsNullOrWhiteSpace(customClientSecret) ? null : customClientSecret.Trim();
            return new OAuthAppCredentials(custom, secret);
        }

        var idKey = EnvClientIdKey(providerId);
        if (idKey is null) return null;
        string? envId = null;
        string? envSecret = null;
        var secretKey = EnvClientSecretKey(providerId);
        if (environment is not null)
        {
            environment.TryGetValue(idKey, out envId);
            if (secretKey is not null) environment.TryGetValue(secretKey, out envSecret);
        }
        else
        {
            envId = Environment.GetEnvironmentVariable(idKey);
            if (secretKey is not null) envSecret = Environment.GetEnvironmentVariable(secretKey);
        }

        envId = envId?.Trim();
        if (string.IsNullOrEmpty(envId)) return null;
        envSecret = string.IsNullOrWhiteSpace(envSecret) ? null : envSecret.Trim();
        return new OAuthAppCredentials(envId, envSecret);
    }

    public static StorageProviderAvailability Availability(
        string providerId,
        string? customClientId = null,
        string? customClientSecret = null,
        IReadOnlyDictionary<string, string>? environment = null,
        bool isConnected = false)
    {
        if (isConnected) return StorageProviderAvailability.Available;
        return providerId switch
        {
            "local" or "icloud" or "nextcloud" or "s3" or "google-drive" or "google-photos"
                => StorageProviderAvailability.Available,
            "onedrive" or "dropbox" or "box"
                => Resolve(providerId, customClientId, customClientSecret, environment) is not null
                    ? StorageProviderAvailability.Available
                    : StorageProviderAvailability.ComingSoon,
            _ => StorageProviderAvailability.ComingSoon,
        };
    }

    public static string MissingConfigMessage(string providerId)
    {
        var envKey = EnvClientIdKey(providerId) ?? "FERRO_OAUTH_<PROVIDER>_CLIENT_ID";
        return $"OAuth app credentials are not configured for '{providerId}'. Set {envKey} or enter a custom Client ID in Settings > Storage Providers.";
    }
}

public sealed record StorageProviderDescriptor(
    string Id,
    string Code,
    string DisplayName,
    string DefaultDestination,
    string Note,
    StorageAuthKind AuthKind,
    bool EnabledByDefault,
    bool SupportsShareLink,
    bool AvailableOnWindows,
    IReadOnlyList<string> Scopes,
    string? AuthorizeEndpoint = null,
    string? DefaultClientId = null);

public sealed record OAuthTokenBundle(
    string AccessToken,
    string? RefreshToken = null,
    string TokenType = "Bearer",
    string? Scope = null,
    DateTimeOffset? ExpiresAtUtc = null)
{
    public bool IsExpiring(TimeSpan skew, DateTimeOffset? now = null)
        => ExpiresAtUtc is { } exp && (now ?? DateTimeOffset.UtcNow) >= (exp - skew);
}

public sealed record CustomProviderConfig(
    string EndpointUrl,
    string DestinationOrBucket,
    string Identity,
    string Secret,
    string Region = "us-east-1",
    string? CdnBaseUrl = null);

/// <summary>
/// RFC 7636 PKCE (<c>S256</c>) challenge/verifier pair for desktop OAuth loopback login.
/// </summary>
public sealed record PkceChallenge(string Verifier, string Challenge, string Method)
{
    public static PkceChallenge Generate()
    {
        var bytes = RandomNumberGenerator.GetBytes(32);
        var verifier = Base64UrlEncode(bytes);
        var digest = SHA256.HashData(Encoding.UTF8.GetBytes(verifier));
        var challenge = Base64UrlEncode(digest);
        return new PkceChallenge(verifier, challenge, "S256");
    }

    private static string Base64UrlEncode(byte[] data)
        => Convert.ToBase64String(data).Replace('+', '-').Replace('/', '_').TrimEnd('=');
}

public sealed record UploadEnvelope(
    string CorrelationId,
    string VaultEntryId,
    string ProviderId,
    string FileName,
    string Sha256,
    long ByteCount);

public sealed record UploadReceipt(
    string CorrelationId,
    string ProviderId,
    string FileName,
    string Sha256,
    UploadStatus Status,
    string RemotePath,
    string TimestampIso,
    string? ShareLink = null);

public interface ISecretStore
{
    void Save(string secret, string account);
    string? Read(string account);
    void Delete(string account);
}

public sealed class InMemorySecretStore : ISecretStore
{
    private readonly object _gate = new();
    private readonly Dictionary<string, string> _values = new(StringComparer.Ordinal);

    public void Save(string secret, string account)
    {
        lock (_gate) _values[account] = secret;
    }

    public string? Read(string account)
    {
        lock (_gate) return _values.TryGetValue(account, out var v) ? v : null;
    }

    public void Delete(string account)
    {
        lock (_gate) _values.Remove(account);
    }
}

/// <summary>
/// Real Windows Credential Manager adapter via <c>advapi32.dll</c> (<c>CredWriteW</c>/<c>CredReadW</c>/<c>CredDeleteW</c>).
/// Secrets are never written to stdout, telemetry, or audit logs.
/// </summary>
public sealed class CredentialLockerSecretStore : ISecretStore
{
    private const uint CredTypeGeneric = 1;
    private const uint CredPersistLocalMachine = 2;

    public string ResourceName { get; }

    public CredentialLockerSecretStore(string resourceName = BuildIdentity.IsPreview ? BuildIdentity.DataFolder + ".oauth" : "ai.helms.ferro-capture.oauth")
    {
        ResourceName = resourceName;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NativeCredential
    {
        public uint Flags;
        public uint Type;
        public string TargetName;
        public string? Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint CredentialBlobSize;
        public IntPtr CredentialBlob;
        public uint Persist;
        public uint AttributeCount;
        public IntPtr Attributes;
        public string? TargetAlias;
        public string UserName;
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredWriteW(ref NativeCredential userCredential, uint flags);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredReadW(string target, uint type, uint reservedFlag, out IntPtr credentialPtr);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredDeleteW(string target, uint type, uint flags);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern void CredFree(IntPtr cred);

    private string TargetFor(string account) => $"{ResourceName}:{account}";

    public void Save(string secret, string account)
    {
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Credential Locker requires Windows 10/11.");
        }
        var blob = Encoding.UTF8.GetBytes(secret);
        var blobPtr = Marshal.AllocHGlobal(blob.Length);
        try
        {
            Marshal.Copy(blob, 0, blobPtr, blob.Length);
            var cred = new NativeCredential
            {
                Type = CredTypeGeneric,
                TargetName = TargetFor(account),
                CredentialBlobSize = (uint)blob.Length,
                CredentialBlob = blobPtr,
                Persist = CredPersistLocalMachine,
                UserName = account,
            };
            if (!CredWriteW(ref cred, 0))
            {
                throw new InvalidOperationException($"CredWriteW failed (Win32 error {Marshal.GetLastWin32Error()}).");
            }
        }
        finally
        {
            Marshal.FreeHGlobal(blobPtr);
        }
    }

    public string? Read(string account)
    {
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Credential Locker requires Windows 10/11.");
        }
        if (!CredReadW(TargetFor(account), CredTypeGeneric, 0, out var credPtr))
        {
            return null;
        }
        try
        {
            var cred = Marshal.PtrToStructure<NativeCredential>(credPtr);
            if (cred.CredentialBlob == IntPtr.Zero || cred.CredentialBlobSize == 0) return null;
            var blob = new byte[cred.CredentialBlobSize];
            Marshal.Copy(cred.CredentialBlob, blob, 0, blob.Length);
            return Encoding.UTF8.GetString(blob);
        }
        finally
        {
            CredFree(credPtr);
        }
    }

    public void Delete(string account)
    {
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Credential Locker requires Windows 10/11.");
        }
        _ = CredDeleteW(TargetFor(account), CredTypeGeneric, 0);
    }
}

/// <summary>
/// Canonical <c>@ferro/storage@1</c> catalog containing all 9 default-enabled storage provider contracts.
/// Google Photos strictly enforces 2025 appendonly/appcreateddata scopes with <c>SupportsShareLink: false</c>.
/// </summary>
public static class StorageProviderCatalog
{
    public static readonly IReadOnlyDictionary<string, string> TokenEndpoints = new Dictionary<string, string>(StringComparer.Ordinal)
    {
        ["google-drive"] = "https://oauth2.googleapis.com/token",
        ["google-photos"] = "https://oauth2.googleapis.com/token",
        ["onedrive"] = "https://login.microsoftonline.com/common/oauth2/v2.0/token",
        ["dropbox"] = "https://api.dropboxapi.com/oauth2/token",
        ["box"] = "https://api.box.com/oauth2/token",
    };

    public static readonly IReadOnlyList<StorageProviderDescriptor> AllContracts =
    [
        new(
            Id: "local",
            Code: "FS",
            DisplayName: "Local Folder",
            DefaultDestination: @"%USERPROFILE%\Pictures\" + BuildIdentity.DataFolder,
            Note: "Offline SQLite vault with filename templates & retention rules.",
            AuthKind: StorageAuthKind.None,
            EnabledByDefault: true,
            SupportsShareLink: false,
            AvailableOnWindows: true,
            Scopes: []),
        new(
            Id: "google-drive",
            Code: "GD",
            DisplayName: "Google Drive",
            DefaultDestination: "/FerroCapture",
            Note: "Least-privilege drive.file scope with instant share links.",
            AuthKind: StorageAuthKind.OAuthPkce,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: ["https://www.googleapis.com/auth/drive.file"],
            AuthorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth"),
        new(
            Id: "google-photos",
            Code: "GP",
            DisplayName: "Google Photos",
            DefaultDestination: "FerroCapture album",
            Note: "App-album upload (appendonly); opens in Google Photos to share.",
            AuthKind: StorageAuthKind.OAuthPkce,
            EnabledByDefault: true,
            SupportsShareLink: false,
            AvailableOnWindows: true,
            Scopes:
            [
                "https://www.googleapis.com/auth/photoslibrary.appendonly",
                "https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata",
            ],
            AuthorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth"),
        new(
            Id: "onedrive",
            Code: "OD",
            DisplayName: "Microsoft OneDrive",
            DefaultDestination: "/Apps/FerroCapture",
            Note: "Personal Microsoft accounts & M365 Work/School tenants.",
            AuthKind: StorageAuthKind.OAuthPkce,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: ["Files.ReadWrite.AppFolder", "offline_access"],
            AuthorizeEndpoint: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"),
        new(
            Id: "dropbox",
            Code: "DB",
            DisplayName: "Dropbox",
            DefaultDestination: "/Apps/FerroCapture",
            Note: "Scoped app folder upload with optional shared link copy.",
            AuthKind: StorageAuthKind.OAuthPkce,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: ["files.content.write", "sharing.write"],
            AuthorizeEndpoint: "https://www.dropbox.com/oauth2/authorize"),
        new(
            Id: "box",
            Code: "BX",
            DisplayName: "Box",
            DefaultDestination: "/FerroCapture",
            Note: "Personal & enterprise Box folders via OAuth 2.0 PKCE.",
            AuthKind: StorageAuthKind.OAuthPkce,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: ["root_readwrite"],
            AuthorizeEndpoint: "https://account.box.com/api/oauth2/authorize"),
        new(
            Id: "icloud",
            Code: "iC",
            DisplayName: "Apple iCloud Drive / Photos",
            DefaultDestination: "iCloud Drive/FerroCapture",
            Note: "Native macOS sync; cleanly hidden in Windows pickers.",
            AuthKind: StorageAuthKind.NativeOs,
            EnabledByDefault: true,
            SupportsShareLink: false,
            AvailableOnWindows: false,
            Scopes: []),
        new(
            Id: "nextcloud",
            Code: "NC",
            DisplayName: "Nextcloud / WebDAV",
            DefaultDestination: "Custom server URL",
            Note: "Self-hosted OAuth or app password with OCS share links.",
            AuthKind: StorageAuthKind.AppPassword,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: []),
        new(
            Id: "s3",
            Code: "S3",
            DisplayName: "S3-Compatible BYO",
            DefaultDestination: "AWS S3 · R2 · B2 · MinIO",
            Note: "Bucket upload with custom CDN base URL for instant links.",
            AuthKind: StorageAuthKind.AccessKey,
            EnabledByDefault: true,
            SupportsShareLink: true,
            AvailableOnWindows: true,
            Scopes: []),
    ];

    public static IReadOnlyList<StorageProviderDescriptor> ForWindows()
        => AllContracts.Where(p => p.AvailableOnWindows).ToArray();

    public static StorageProviderDescriptor? Find(string providerId)
        => AllContracts.FirstOrDefault(p => string.Equals(p.Id, providerId, StringComparison.Ordinal));

    public static Uri? BuildAuthorizationUri(
        StorageProviderDescriptor provider,
        int redirectPort,
        string state,
        PkceChallenge pkce,
        string? customClientId = null,
        IReadOnlyDictionary<string, string>? environment = null)
    {
        if (string.IsNullOrWhiteSpace(provider.AuthorizeEndpoint)) return null;
        var resolved = OAuthAppConfig.Resolve(provider.Id, customClientId, null, environment);
        var clientId = resolved?.ClientId ?? provider.DefaultClientId;
        if (string.IsNullOrWhiteSpace(clientId)) return null;

        var query = new Dictionary<string, string>
        {
            ["response_type"] = "code",
            ["client_id"] = clientId,
            ["redirect_uri"] = $"http://127.0.0.1:{redirectPort}/callback",
            ["scope"] = string.Join(' ', provider.Scopes),
            ["state"] = state,
            ["code_challenge"] = pkce.Challenge,
            ["code_challenge_method"] = pkce.Method,
        };
        var qs = string.Join('&', query.Select(kv =>
            $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(kv.Value)}"));
        return new Uri($"{provider.AuthorizeEndpoint}?{qs}");
    }
}

/// <summary>
/// EIP Idempotent Upload Router + Dead Letter Queue + real <c>HttpClient</c> OAuth PKCE exchange,
/// automatic refresh-token flow, and WebDAV / S3 SigV4 / OAuth REST upload adapters.
/// </summary>
public sealed class StorageProviderClient
{
    private readonly ISecretStore _secretStore;
    private readonly HttpClient _http;
    private readonly string _localDirectory;
    private readonly Dictionary<string, CustomProviderConfig> _customConfigs = new(StringComparer.Ordinal);
    private readonly HashSet<string> _completedDigests = new(StringComparer.Ordinal);
    private readonly List<UploadReceipt> _receipts = [];
    private readonly List<UploadEnvelope> _dlq = [];

    public IReadOnlyList<UploadReceipt> Receipts => _receipts;
    public IReadOnlyList<UploadEnvelope> DeadLetterQueue => _dlq;

    public StorageProviderClient(
        ISecretStore? secretStore = null,
        HttpClient? httpClient = null,
        string? localDirectory = null)
    {
        _secretStore = secretStore ?? new InMemorySecretStore();
        _http = httpClient ?? new HttpClient();
        _localDirectory = localDirectory ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
            BuildIdentity.DataFolder);
    }

    public Uri? BeginPkceSignIn(
        string providerId,
        int redirectPort,
        out PkceChallenge pkce,
        out string state,
        string? customClientId = null)
    {
        var provider = StorageProviderCatalog.Find(providerId)
            ?? throw new ArgumentException($"Unknown provider '{providerId}'.", nameof(providerId));
        if (provider.AuthKind != StorageAuthKind.OAuthPkce)
        {
            throw new InvalidOperationException($"Provider '{providerId}' does not use OAuth 2.0 PKCE.");
        }
        pkce = PkceChallenge.Generate();
        state = Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();
        return StorageProviderCatalog.BuildAuthorizationUri(provider, redirectPort, state, pkce, customClientId);
    }

    public void ConfigureCustomProvider(string providerId, CustomProviderConfig config)
    {
        _customConfigs[providerId] = config;
        _secretStore.Save(JsonSerializer.Serialize(new { config.Identity, config.Secret }), $"cred:{providerId}");
    }

    public void StoreToken(string providerId, string accessToken)
        => StoreTokenBundle(providerId, new OAuthTokenBundle(accessToken));

    public void StoreTokenBundle(string providerId, OAuthTokenBundle bundle)
        => _secretStore.Save(JsonSerializer.Serialize(bundle), $"oauth:{providerId}");

    public OAuthTokenBundle? ReadTokenBundle(string providerId)
    {
        var raw = _secretStore.Read($"oauth:{providerId}");
        if (string.IsNullOrWhiteSpace(raw)) return null;
        try
        {
            if (raw.TrimStart().StartsWith('{'))
            {
                return JsonSerializer.Deserialize<OAuthTokenBundle>(raw);
            }
        }
        catch
        {
            // Fall through to plain bearer string.
        }
        return new OAuthTokenBundle(raw);
    }

    public StorageProviderAvailability Availability(
        string providerId,
        IReadOnlyDictionary<string, string>? environment = null)
    {
        var customId = _secretStore.Read($"client_id:{providerId}");
        var customSecret = _secretStore.Read($"client_secret:{providerId}");
        return OAuthAppConfig.Availability(
            providerId,
            customClientId: customId,
            customClientSecret: customSecret,
            environment: environment,
            isConnected: HasStoredToken(providerId));
    }

    public void SaveCustomOAuthClientId(string providerId, string? clientId, string? clientSecret = null)
    {
        if (string.IsNullOrWhiteSpace(clientId))
        {
            _secretStore.Delete($"client_id:{providerId}");
            _secretStore.Delete($"client_secret:{providerId}");
            return;
        }
        _secretStore.Save(clientId.Trim(), $"client_id:{providerId}");
        if (!string.IsNullOrWhiteSpace(clientSecret))
        {
            _secretStore.Save(clientSecret.Trim(), $"client_secret:{providerId}");
        }
    }

    public bool HasStoredToken(string providerId)
        => !string.IsNullOrEmpty(_secretStore.Read($"oauth:{providerId}"));

    public void Disconnect(string providerId)
    {
        _secretStore.Delete($"oauth:{providerId}");
        _secretStore.Delete($"cred:{providerId}");
        _customConfigs.Remove(providerId);
    }

    public async Task<OAuthTokenBundle> ExchangeCodeForTokenAsync(
        string providerId,
        string code,
        string redirectUri,
        string codeVerifier,
        string? customClientId = null,
        CancellationToken ct = default)
    {
        var provider = StorageProviderCatalog.Find(providerId)
            ?? throw new ArgumentException($"Unknown provider '{providerId}'.", nameof(providerId));
        if (!StorageProviderCatalog.TokenEndpoints.TryGetValue(providerId, out var tokenEndpoint))
        {
            throw new InvalidOperationException($"Provider '{providerId}' does not have an OAuth token endpoint.");
        }
        var clientId = !string.IsNullOrWhiteSpace(customClientId) ? customClientId.Trim() : provider.DefaultClientId ?? "";
        var form = new FormUrlEncodedContent(
        [
            new("grant_type", "authorization_code"),
            new("client_id", clientId),
            new("code", code),
            new("redirect_uri", redirectUri),
            new("code_verifier", codeVerifier),
        ]);
        using var req = new HttpRequestMessage(HttpMethod.Post, tokenEndpoint) { Content = form };
        req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        using var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode)
        {
            throw new HttpRequestException($"OAuth token exchange failed for {providerId} (HTTP {(int)resp.StatusCode}).");
        }
        var json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        DateTimeOffset? expiresAt = root.TryGetProperty("expires_in", out var exp) && exp.TryGetInt32(out var secs)
            ? DateTimeOffset.UtcNow.AddSeconds(secs)
            : null;
        var bundle = new OAuthTokenBundle(
            AccessToken: root.GetProperty("access_token").GetString() ?? throw new InvalidOperationException("Missing access_token."),
            RefreshToken: root.TryGetProperty("refresh_token", out var rt) ? rt.GetString() : null,
            TokenType: root.TryGetProperty("token_type", out var tt) ? (tt.GetString() ?? "Bearer") : "Bearer",
            Scope: root.TryGetProperty("scope", out var sc) ? sc.GetString() : null,
            ExpiresAtUtc: expiresAt);
        StoreTokenBundle(providerId, bundle);
        return bundle;
    }

    public async Task<OAuthTokenBundle> RefreshTokenIfNeededAsync(
        string providerId,
        string? customClientId = null,
        TimeSpan? skew = null,
        CancellationToken ct = default)
    {
        var current = ReadTokenBundle(providerId)
            ?? throw new InvalidOperationException($"Not signed in to {providerId}.");
        if (!current.IsExpiring(skew ?? TimeSpan.FromSeconds(60)))
        {
            return current;
        }
        if (string.IsNullOrEmpty(current.RefreshToken))
        {
            throw new InvalidOperationException($"Stored token for {providerId} is expiring and has no refresh_token.");
        }
        var provider = StorageProviderCatalog.Find(providerId)
            ?? throw new ArgumentException($"Unknown provider '{providerId}'.", nameof(providerId));
        if (!StorageProviderCatalog.TokenEndpoints.TryGetValue(providerId, out var tokenEndpoint))
        {
            throw new InvalidOperationException($"Provider '{providerId}' does not have an OAuth token endpoint.");
        }
        var clientId = !string.IsNullOrWhiteSpace(customClientId) ? customClientId.Trim() : provider.DefaultClientId ?? "";
        var form = new FormUrlEncodedContent(
        [
            new("grant_type", "refresh_token"),
            new("client_id", clientId),
            new("refresh_token", current.RefreshToken),
        ]);
        using var req = new HttpRequestMessage(HttpMethod.Post, tokenEndpoint) { Content = form };
        req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        using var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode)
        {
            throw new HttpRequestException($"OAuth token refresh failed for {providerId} (HTTP {(int)resp.StatusCode}).");
        }
        var json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        DateTimeOffset? expiresAt = root.TryGetProperty("expires_in", out var exp) && exp.TryGetInt32(out var secs)
            ? DateTimeOffset.UtcNow.AddSeconds(secs)
            : null;
        var updated = new OAuthTokenBundle(
            AccessToken: root.GetProperty("access_token").GetString() ?? throw new InvalidOperationException("Missing access_token."),
            RefreshToken: (root.TryGetProperty("refresh_token", out var rt) ? rt.GetString() : null) ?? current.RefreshToken,
            TokenType: root.TryGetProperty("token_type", out var tt) ? (tt.GetString() ?? current.TokenType) : current.TokenType,
            Scope: (root.TryGetProperty("scope", out var sc) ? sc.GetString() : null) ?? current.Scope,
            ExpiresAtUtc: expiresAt);
        StoreTokenBundle(providerId, updated);
        return updated;
    }

    public async Task<UploadReceipt> UploadFileAsync(
        UploadEnvelope envelope,
        byte[] payload,
        bool isOnline = true,
        CancellationToken ct = default)
    {
        var now = DateTimeOffset.UtcNow.ToString("O");
        var key = $"{envelope.ProviderId}:{envelope.Sha256}";

        if (_completedDigests.Contains(key))
        {
            var dedup = new UploadReceipt(
                envelope.CorrelationId,
                envelope.ProviderId,
                envelope.FileName,
                envelope.Sha256,
                UploadStatus.Deduplicated,
                $"{envelope.ProviderId}/{envelope.FileName}",
                now);
            _receipts.Add(dedup);
            return dedup;
        }

        if (!isOnline)
        {
            _dlq.Add(envelope);
            var queued = new UploadReceipt(
                envelope.CorrelationId,
                envelope.ProviderId,
                envelope.FileName,
                envelope.Sha256,
                UploadStatus.QueuedOffline,
                $"pending://{envelope.ProviderId}/{envelope.FileName}",
                now);
            _receipts.Add(queued);
            return queued;
        }

        var (remotePath, shareLink) = await DispatchUploadAsync(envelope, payload, ct);
        _completedDigests.Add(key);
        var uploaded = new UploadReceipt(
            envelope.CorrelationId,
            envelope.ProviderId,
            envelope.FileName,
            envelope.Sha256,
            UploadStatus.Uploaded,
            remotePath,
            now,
            shareLink);
        _receipts.Add(uploaded);
        return uploaded;
    }

    private async Task<(string RemotePath, string? ShareLink)> DispatchUploadAsync(
        UploadEnvelope envelope,
        byte[] payload,
        CancellationToken ct)
    {
        var mime = MimeTypeFor(envelope.FileName);
        switch (envelope.ProviderId)
        {
            case "local":
            {
                Directory.CreateDirectory(_localDirectory);
                var dest = Path.Combine(_localDirectory, envelope.FileName);
                await File.WriteAllBytesAsync(dest, payload, ct);
                return (dest, null);
            }
            case "google-drive":
            {
                var token = await RefreshTokenIfNeededAsync("google-drive", ct: ct);
                using var multi = new MultipartContent("related");
                multi.Add(new StringContent(JsonSerializer.Serialize(new { name = envelope.FileName }), Encoding.UTF8, "application/json"));
                var filePart = new ByteArrayContent(payload);
                filePart.Headers.ContentType = new MediaTypeHeaderValue(mime);
                multi.Add(filePart);
                using var req = new HttpRequestMessage(HttpMethod.Post, "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,webViewLink")
                {
                    Content = multi,
                };
                req.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"Google Drive upload failed (HTTP {(int)resp.StatusCode}).");
                using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
                var id = doc.RootElement.TryGetProperty("id", out var idEl) ? idEl.GetString() : envelope.FileName;
                var link = doc.RootElement.TryGetProperty("webViewLink", out var linkEl) ? linkEl.GetString() : null;
                return ($"google-drive://{id}", link);
            }
            case "google-photos":
            {
                var token = await RefreshTokenIfNeededAsync("google-photos", ct: ct);
                using var upReq = new HttpRequestMessage(HttpMethod.Post, "https://photoslibrary.googleapis.com/v1/uploads")
                {
                    Content = new ByteArrayContent(payload),
                };
                upReq.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
                upReq.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                upReq.Headers.Add("X-Goog-Upload-Protocol", "raw");
                upReq.Headers.Add("X-Goog-Upload-Content-Type", mime);
                using var upResp = await _http.SendAsync(upReq, ct);
                if (!upResp.IsSuccessStatusCode) throw new HttpRequestException($"Google Photos raw upload failed (HTTP {(int)upResp.StatusCode}).");
                var uploadToken = (await upResp.Content.ReadAsStringAsync(ct)).Trim();

                var createBody = JsonSerializer.Serialize(new
                {
                    newMediaItems = new[]
                    {
                        new
                        {
                            description = "Captured by FerroCapture",
                            simpleMediaItem = new { uploadToken, fileName = envelope.FileName },
                        },
                    },
                });
                using var crReq = new HttpRequestMessage(HttpMethod.Post, "https://photoslibrary.googleapis.com/v1/mediaItems:batchCreate")
                {
                    Content = new StringContent(createBody, Encoding.UTF8, "application/json"),
                };
                crReq.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                using var crResp = await _http.SendAsync(crReq, ct);
                if (!crResp.IsSuccessStatusCode) throw new HttpRequestException($"Google Photos batchCreate failed (HTTP {(int)crResp.StatusCode}).");
                return ($"google-photos://FerroCapture/{envelope.FileName}", null);
            }
            case "onedrive":
            {
                var token = await RefreshTokenIfNeededAsync("onedrive", ct: ct);
                var encoded = Uri.EscapeDataString(envelope.FileName);
                using var req = new HttpRequestMessage(HttpMethod.Put, $"https://graph.microsoft.com/v1.0/me/drive/special/approot:/{encoded}:/content")
                {
                    Content = new ByteArrayContent(payload),
                };
                req.Content.Headers.ContentType = new MediaTypeHeaderValue(mime);
                req.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"OneDrive upload failed (HTTP {(int)resp.StatusCode}).");
                using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
                var webUrl = doc.RootElement.TryGetProperty("webUrl", out var w) ? w.GetString() : null;
                return ($"/Apps/FerroCapture/{envelope.FileName}", webUrl);
            }
            case "dropbox":
            {
                var token = await RefreshTokenIfNeededAsync("dropbox", ct: ct);
                var dbPath = $"/Apps/FerroCapture/{envelope.FileName}";
                using var req = new HttpRequestMessage(HttpMethod.Post, "https://content.dropboxapi.com/2/files/upload")
                {
                    Content = new ByteArrayContent(payload),
                };
                req.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
                req.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                req.Headers.Add("Dropbox-API-Arg", JsonSerializer.Serialize(new { path = dbPath, mode = "add", autorename = true }));
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"Dropbox upload failed (HTTP {(int)resp.StatusCode}).");
                return (dbPath, null);
            }
            case "box":
            {
                var token = await RefreshTokenIfNeededAsync("box", ct: ct);
                using var form = new MultipartFormDataContent();
                form.Add(new StringContent(JsonSerializer.Serialize(new { name = envelope.FileName, parent = new { id = "0" } })), "attributes");
                var fileContent = new ByteArrayContent(payload);
                fileContent.Headers.ContentType = new MediaTypeHeaderValue(mime);
                form.Add(fileContent, "file", envelope.FileName);
                using var req = new HttpRequestMessage(HttpMethod.Post, "https://upload.box.com/api/2.0/files/content") { Content = form };
                req.Headers.Authorization = new AuthenticationHeaderValue(token.TokenType, token.AccessToken);
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"Box upload failed (HTTP {(int)resp.StatusCode}).");
                return ($"/FerroCapture/{envelope.FileName}", null);
            }
            case "nextcloud":
            {
                if (!_customConfigs.TryGetValue("nextcloud", out var cfg))
                {
                    throw new InvalidOperationException("Nextcloud server URL and app password are not configured.");
                }
                var target = $"{cfg.EndpointUrl.TrimEnd('/')}/remote.php/dav/files/{Uri.EscapeDataString(cfg.Identity)}/FerroCapture/{Uri.EscapeDataString(envelope.FileName)}";
                using var req = new HttpRequestMessage(HttpMethod.Put, target) { Content = new ByteArrayContent(payload) };
                req.Content.Headers.ContentType = new MediaTypeHeaderValue(mime);
                var basic = Convert.ToBase64String(Encoding.UTF8.GetBytes($"{cfg.Identity}:{cfg.Secret}"));
                req.Headers.Authorization = new AuthenticationHeaderValue("Basic", basic);
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"Nextcloud WebDAV PUT failed (HTTP {(int)resp.StatusCode}).");
                return (target, target);
            }
            case "s3":
            {
                if (!_customConfigs.TryGetValue("s3", out var cfg))
                {
                    throw new InvalidOperationException("S3 endpoint, bucket, and credentials are not configured.");
                }
                var bucket = cfg.DestinationOrBucket.Trim('/');
                var target = $"{cfg.EndpointUrl.TrimEnd('/')}/{Uri.EscapeDataString(bucket)}/{Uri.EscapeDataString(envelope.FileName)}";
                using var req = new HttpRequestMessage(HttpMethod.Put, target) { Content = new ByteArrayContent(payload) };
                req.Content.Headers.ContentType = new MediaTypeHeaderValue(mime);
                SignAwsSigV4(req, cfg.Identity, cfg.Secret, cfg.Region, payload);
                using var resp = await _http.SendAsync(req, ct);
                if (!resp.IsSuccessStatusCode) throw new HttpRequestException($"S3 upload failed (HTTP {(int)resp.StatusCode}).");
                var share = !string.IsNullOrWhiteSpace(cfg.CdnBaseUrl)
                    ? $"{cfg.CdnBaseUrl.TrimEnd('/')}/{envelope.FileName}"
                    : null;
                return ($"s3://{bucket}/{envelope.FileName}", share);
            }
            default:
                throw new ArgumentException($"Unsupported upload provider '{envelope.ProviderId}'.");
        }
    }

    private static void SignAwsSigV4(HttpRequestMessage request, string accessKey, string secretKey, string region, byte[] payload, string service = "s3")
    {
        var uri = request.RequestUri ?? throw new InvalidOperationException("Request URI missing.");
        var now = DateTimeOffset.UtcNow;
        var amzDate = now.ToString("yyyyMMddTHHmmssZ");
        var dateStamp = now.ToString("yyyyMMdd");
        var payloadHash = Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant();
        var host = uri.IsDefaultPort ? uri.Host : $"{uri.Host}:{uri.Port}";

        request.Headers.Host = host;
        request.Headers.TryAddWithoutValidation("x-amz-date", amzDate);
        request.Headers.TryAddWithoutValidation("x-amz-content-sha256", payloadHash);

        var canonicalHeaders = $"host:{host}\nx-amz-content-sha256:{payloadHash}\nx-amz-date:{amzDate}\n";
        const string signedHeaders = "host;x-amz-content-sha256;x-amz-date";
        var canonicalRequest = $"{request.Method.Method}\n{uri.AbsolutePath}\n{uri.Query.TrimStart('?')}\n{canonicalHeaders}\n{signedHeaders}\n{payloadHash}";
        var scope = $"{dateStamp}/{region}/{service}/aws4_request";
        var stringToSign = $"AWS4-HMAC-SHA256\n{amzDate}\n{scope}\n{Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonicalRequest))).ToLowerInvariant()}";

        var kDate = HmacSha256(Encoding.UTF8.GetBytes($"AWS4{secretKey}"), dateStamp);
        var kRegion = HmacSha256(kDate, region);
        var kService = HmacSha256(kRegion, service);
        var kSigning = HmacSha256(kService, "aws4_request");
        var sig = Convert.ToHexString(HmacSha256(kSigning, stringToSign)).ToLowerInvariant();
        request.Headers.TryAddWithoutValidation("Authorization", $"AWS4-HMAC-SHA256 Credential={accessKey}/{scope}, SignedHeaders={signedHeaders}, Signature={sig}");
    }

    private static byte[] HmacSha256(byte[] key, string data)
        => HMACSHA256.HashData(key, Encoding.UTF8.GetBytes(data));

    private static string MimeTypeFor(string fileName) => Path.GetExtension(fileName).ToLowerInvariant() switch
    {
        ".png" => "image/png",
        ".jpg" or ".jpeg" => "image/jpeg",
        ".webp" => "image/webp",
        ".gif" => "image/gif",
        ".mp4" => "video/mp4",
        ".mov" => "video/quicktime",
        ".pdf" => "application/pdf",
        ".srt" or ".md" or ".txt" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    };

    public UploadReceipt Enqueue(UploadEnvelope envelope, bool isOnline)
    {
        var now = DateTimeOffset.UtcNow.ToString("O");
        var key = $"{envelope.ProviderId}:{envelope.Sha256}";

        if (_completedDigests.Contains(key))
        {
            var dedup = new UploadReceipt(
                envelope.CorrelationId,
                envelope.ProviderId,
                envelope.FileName,
                envelope.Sha256,
                UploadStatus.Deduplicated,
                $"{envelope.ProviderId}/{envelope.FileName}",
                now);
            _receipts.Add(dedup);
            return dedup;
        }

        if (!isOnline)
        {
            _dlq.Add(envelope);
            var queued = new UploadReceipt(
                envelope.CorrelationId,
                envelope.ProviderId,
                envelope.FileName,
                envelope.Sha256,
                UploadStatus.QueuedOffline,
                $"pending://{envelope.ProviderId}/{envelope.FileName}",
                now);
            _receipts.Add(queued);
            return queued;
        }

        _completedDigests.Add(key);
        var uploaded = new UploadReceipt(
            envelope.CorrelationId,
            envelope.ProviderId,
            envelope.FileName,
            envelope.Sha256,
            UploadStatus.Uploaded,
            $"{envelope.ProviderId}/{envelope.FileName}",
            now);
        _receipts.Add(uploaded);
        return uploaded;
    }

    public IReadOnlyList<UploadReceipt> RetryDeadLetterQueue(bool isOnline)
    {
        if (!isOnline || _dlq.Count == 0) return Array.Empty<UploadReceipt>();
        var pending = _dlq.ToArray();
        _dlq.Clear();
        return pending.Select(env => Enqueue(env, isOnline: true)).ToArray();
    }
}
