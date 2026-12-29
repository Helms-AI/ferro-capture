using System.Security.Cryptography;
using System.Text;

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
    string TimestampIso);

/// <summary>
/// Platform secret store abstraction for OAuth tokens and BYO credentials.
/// Production Windows builds back this with Windows Credential Locker (<c>PasswordVault</c> / <c>CredWriteW</c>).
/// </summary>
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
/// Windows Credential Locker adapter contract (<c>Windows.Security.Credentials.PasswordVault</c>
/// / <c>CredWriteW</c>). Secrets are never written to stdout, telemetry, or audit logs.
/// </summary>
public sealed class CredentialLockerSecretStore : ISecretStore
{
    public string ResourceName { get; }

    public CredentialLockerSecretStore(string resourceName = "ai.helms.ferro-capture.oauth")
    {
        ResourceName = resourceName;
    }

    public void Save(string secret, string account)
    {
        // Native Windows build calls: new PasswordVault().Add(new PasswordCredential(ResourceName, account, secret)).
        throw new PlatformNotSupportedException("Credential Locker requires running on Windows 10/11.");
    }

    public string? Read(string account)
        => throw new PlatformNotSupportedException("Credential Locker requires running on Windows 10/11.");

    public void Delete(string account)
        => throw new PlatformNotSupportedException("Credential Locker requires running on Windows 10/11.");
}

/// <summary>
/// Canonical <c>@ferro/storage@1</c> catalog containing all 9 default-enabled storage provider contracts.
/// Google Photos strictly enforces 2025 appendonly/appcreateddata scopes with <c>SupportsShareLink: false</c>.
/// </summary>
public static class StorageProviderCatalog
{
    public static readonly IReadOnlyList<StorageProviderDescriptor> AllContracts =
    [
        new(
            Id: "local",
            Code: "FS",
            DisplayName: "Local Folder",
            DefaultDestination: @"%USERPROFILE%\Pictures\FerroCapture",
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
            AuthorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth",
            DefaultClientId: "ferro-capture-google.apps.googleusercontent.com"),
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
            AuthorizeEndpoint: "https://accounts.google.com/o/oauth2/v2/auth",
            DefaultClientId: "ferro-capture-google.apps.googleusercontent.com"),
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
            AuthorizeEndpoint: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
            DefaultClientId: "ferro-capture-msgraph-app-id"),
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
            AuthorizeEndpoint: "https://www.dropbox.com/oauth2/authorize",
            DefaultClientId: "ferro-capture-dropbox-app-key"),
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
            AuthorizeEndpoint: "https://account.box.com/api/oauth2/authorize",
            DefaultClientId: "ferro-capture-box-client-id"),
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
        string? customClientId = null)
    {
        if (string.IsNullOrWhiteSpace(provider.AuthorizeEndpoint)) return null;
        var clientId = !string.IsNullOrWhiteSpace(customClientId)
            ? customClientId.Trim()
            : provider.DefaultClientId;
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
/// EIP Idempotent Upload Router + Dead Letter Queue matching macOS <c>IdempotentUploadRouter</c>.
/// </summary>
public sealed class StorageProviderClient
{
    private readonly ISecretStore _secretStore;
    private readonly HashSet<string> _completedDigests = new(StringComparer.Ordinal);
    private readonly List<UploadReceipt> _receipts = [];
    private readonly List<UploadEnvelope> _dlq = [];

    public IReadOnlyList<UploadReceipt> Receipts => _receipts;
    public IReadOnlyList<UploadEnvelope> DeadLetterQueue => _dlq;

    public StorageProviderClient(ISecretStore? secretStore = null)
    {
        _secretStore = secretStore ?? new InMemorySecretStore();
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

    public void StoreToken(string providerId, string accessToken)
        => _secretStore.Save(accessToken, $"oauth:{providerId}");

    public bool HasStoredToken(string providerId)
        => !string.IsNullOrEmpty(_secretStore.Read($"oauth:{providerId}"));

    public void Disconnect(string providerId)
        => _secretStore.Delete($"oauth:{providerId}");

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
