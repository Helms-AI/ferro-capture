#!/usr/bin/env python3
"""`@ferro/storage@1` provider contracts, RFC 7636 PKCE (S256), libsecret store,
real OAuth token exchange/refresh, HTTP/WebDAV/S3 SigV4 upload adapters, and EIP router.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import shutil
import subprocess
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from threading import Lock
from typing import Any, Callable, Optional, Protocol
from urllib.parse import quote, urlencode, urlparse

from ferro_capture_identity import DATA_FOLDER, IS_PREVIEW


class StorageAuthKind(Enum):
    NONE = "none"
    OAUTH_PKCE = "oauth_pkce"
    NATIVE_OS = "native_os"
    APP_PASSWORD = "app_password"
    ACCESS_KEY = "access_key"


class UploadStatus(Enum):
    UPLOADED = "uploaded"
    DEDUPLICATED = "deduplicated"
    QUEUED_OFFLINE = "queued_offline"


@dataclass(frozen=True)
class StorageProviderDescriptor:
    id: str
    code: str
    display_name: str
    default_destination: str
    note: str
    auth_kind: StorageAuthKind
    enabled_by_default: bool
    supports_share_link: bool
    available_on_linux: bool
    scopes: tuple[str, ...] = ()
    authorize_endpoint: Optional[str] = None
    default_client_id: Optional[str] = None


TOKEN_ENDPOINTS: dict[str, str] = {
    "google-drive": "https://oauth2.googleapis.com/token",
    "google-photos": "https://oauth2.googleapis.com/token",
    "onedrive": "https://login.microsoftonline.com/common/oauth2/v2.0/token",
    "dropbox": "https://api.dropboxapi.com/oauth2/token",
    "box": "https://api.box.com/oauth2/token",
}


@dataclass(frozen=True)
class OAuthTokenBundle:
    access_token: str
    refresh_token: Optional[str] = None
    token_type: str = "Bearer"
    scope: Optional[str] = None
    expires_at_epoch: Optional[float] = None

    def to_json(self) -> str:
        return json.dumps(
            {
                "access_token": self.access_token,
                "refresh_token": self.refresh_token,
                "token_type": self.token_type,
                "scope": self.scope,
                "expires_at_epoch": self.expires_at_epoch,
            }
        )

    @staticmethod
    def from_json(raw: str) -> OAuthTokenBundle:
        data = json.loads(raw)
        return OAuthTokenBundle(
            access_token=str(data["access_token"]),
            refresh_token=data.get("refresh_token"),
            token_type=str(data.get("token_type", "Bearer")),
            scope=data.get("scope"),
            expires_at_epoch=float(data["expires_at_epoch"]) if data.get("expires_at_epoch") is not None else None,
        )

    def is_expiring(self, skew_seconds: float = 60.0, now: Optional[float] = None) -> bool:
        if self.expires_at_epoch is None:
            return False
        current = time.time() if now is None else now
        return current >= (self.expires_at_epoch - skew_seconds)


@dataclass(frozen=True)
class PkceChallenge:
    verifier: str
    challenge: str
    method: str = "S256"

    @staticmethod
    def generate() -> PkceChallenge:
        verifier = _base64url(secrets.token_bytes(32))
        digest = hashlib.sha256(verifier.encode("utf-8")).digest()
        return PkceChallenge(verifier=verifier, challenge=_base64url(digest), method="S256")


def _base64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


@dataclass(frozen=True)
class UploadEnvelope:
    correlation_id: str
    vault_entry_id: str
    provider_id: str
    file_name: str
    sha256: str
    byte_count: int


@dataclass(frozen=True)
class UploadReceipt:
    correlation_id: str
    provider_id: str
    file_name: str
    sha256: str
    status: UploadStatus
    remote_path: str
    timestamp_iso: str
    share_link: Optional[str] = None


@dataclass(frozen=True)
class CustomProviderConfig:
    endpoint_url: str
    destination_or_bucket: str
    identity: str
    secret: str
    region: str = "us-east-1"
    cdn_base_url: Optional[str] = None


class SecretStore(Protocol):
    def save(self, secret: str, account: str) -> None: ...
    def read(self, account: str) -> Optional[str]: ...
    def delete(self, account: str) -> None: ...


class InMemorySecretStore:
    """Thread-safe test/fallback secret store."""

    def __init__(self) -> None:
        self._lock = Lock()
        self._values: dict[str, str] = {}

    def save(self, secret: str, account: str) -> None:
        with self._lock:
            self._values[account] = secret

    def read(self, account: str) -> Optional[str]:
        with self._lock:
            return self._values.get(account)

    def delete(self, account: str) -> None:
        with self._lock:
            self._values.pop(account, None)


def secret_service(data_folder: str, is_preview: bool) -> str:
    """The normal program keeps its first name, so saved sign-ins stay valid. A preview never reads them."""
    return f"{data_folder}.oauth" if is_preview else "ai.helms.ferro-capture.oauth"


class LibsecretSecretStore:
    """Secret Service (`libsecret`) adapter backed by `secret-tool` (never passes secrets in argv)."""

    def __init__(
        self,
        service: str = secret_service(DATA_FOLDER, IS_PREVIEW),
        runner: Optional[Callable[..., subprocess.CompletedProcess[str]]] = None,
        availability_check: Optional[Callable[[], bool]] = None,
    ) -> None:
        self._service = service
        self._run = runner if runner is not None else subprocess.run
        self._available = availability_check if availability_check is not None else (lambda: shutil.which("secret-tool") is not None)

    @property
    def service(self) -> str:
        return self._service

    def is_available(self) -> bool:
        return bool(self._available())

    def save(self, secret: str, account: str) -> None:
        if not self.is_available():
            raise RuntimeError("secret-tool (libsecret) is not available on this host.")
        res = self._run(
            [
                "secret-tool",
                "store",
                f"--label=FerroCapture ({account})",
                "service",
                self._service,
                "account",
                account,
            ],
            input=secret,
            text=True,
            check=False,
            capture_output=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"secret-tool store failed (exit {res.returncode}).")

    def read(self, account: str) -> Optional[str]:
        if not self.is_available():
            return None
        res = self._run(
            ["secret-tool", "lookup", "service", self._service, "account", account],
            text=True,
            capture_output=True,
            check=False,
        )
        return res.stdout.strip() if res.returncode == 0 and res.stdout else None

    def delete(self, account: str) -> None:
        if not self.is_available():
            return
        self._run(
            ["secret-tool", "clear", "service", self._service, "account", account],
            text=True,
            capture_output=True,
            check=False,
        )


# All 9 canonical @ferro/storage@1 provider contracts (all enabled by default).
# Google Photos enforces 2025 appendonly/appcreateddata scopes with supports_share_link=False.
ALL_PROVIDER_CONTRACTS: tuple[StorageProviderDescriptor, ...] = (
    StorageProviderDescriptor(
        id="local",
        code="FS",
        display_name="Local Folder",
        default_destination=f"~/Pictures/{DATA_FOLDER}",
        note="Offline SQLite vault with filename templates & retention rules.",
        auth_kind=StorageAuthKind.NONE,
        enabled_by_default=True,
        supports_share_link=False,
        available_on_linux=True,
    ),
    StorageProviderDescriptor(
        id="google-drive",
        code="GD",
        display_name="Google Drive",
        default_destination="/FerroCapture",
        note="Least-privilege drive.file scope with instant share links.",
        auth_kind=StorageAuthKind.OAUTH_PKCE,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
        scopes=("https://www.googleapis.com/auth/drive.file",),
        authorize_endpoint="https://accounts.google.com/o/oauth2/v2/auth",
        default_client_id=None,
    ),
    StorageProviderDescriptor(
        id="google-photos",
        code="GP",
        display_name="Google Photos",
        default_destination="FerroCapture album",
        note="App-album upload (appendonly); opens in Google Photos to share.",
        auth_kind=StorageAuthKind.OAUTH_PKCE,
        enabled_by_default=True,
        supports_share_link=False,
        available_on_linux=True,
        scopes=(
            "https://www.googleapis.com/auth/photoslibrary.appendonly",
            "https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata",
        ),
        authorize_endpoint="https://accounts.google.com/o/oauth2/v2/auth",
        default_client_id=None,
    ),
    StorageProviderDescriptor(
        id="onedrive",
        code="OD",
        display_name="Microsoft OneDrive",
        default_destination="/Apps/FerroCapture",
        note="Personal Microsoft accounts & M365 Work/School tenants.",
        auth_kind=StorageAuthKind.OAUTH_PKCE,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
        scopes=("Files.ReadWrite.AppFolder", "offline_access"),
        authorize_endpoint="https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
        default_client_id=None,
    ),
    StorageProviderDescriptor(
        id="dropbox",
        code="DB",
        display_name="Dropbox",
        default_destination="/Apps/FerroCapture",
        note="Scoped app folder upload with optional shared link copy.",
        auth_kind=StorageAuthKind.OAUTH_PKCE,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
        scopes=("files.content.write", "sharing.write"),
        authorize_endpoint="https://www.dropbox.com/oauth2/authorize",
        default_client_id=None,
    ),
    StorageProviderDescriptor(
        id="box",
        code="BX",
        display_name="Box",
        default_destination="/FerroCapture",
        note="Personal & enterprise Box folders via OAuth 2.0 PKCE.",
        auth_kind=StorageAuthKind.OAUTH_PKCE,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
        scopes=("root_readwrite",),
        authorize_endpoint="https://account.box.com/api/oauth2/authorize",
        default_client_id=None,
    ),
    StorageProviderDescriptor(
        id="icloud",
        code="iC",
        display_name="Apple iCloud Drive / Photos",
        default_destination="iCloud Drive/FerroCapture",
        note="Native macOS sync; cleanly hidden in Linux pickers.",
        auth_kind=StorageAuthKind.NATIVE_OS,
        enabled_by_default=True,
        supports_share_link=False,
        available_on_linux=False,
    ),
    StorageProviderDescriptor(
        id="nextcloud",
        code="NC",
        display_name="Nextcloud / WebDAV",
        default_destination="Custom server URL",
        note="Self-hosted OAuth or app password with OCS share links.",
        auth_kind=StorageAuthKind.APP_PASSWORD,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
    ),
    StorageProviderDescriptor(
        id="s3",
        code="S3",
        display_name="S3-Compatible BYO",
        default_destination="AWS S3 · R2 · B2 · MinIO",
        note="Bucket upload with custom CDN base URL for instant links.",
        auth_kind=StorageAuthKind.ACCESS_KEY,
        enabled_by_default=True,
        supports_share_link=True,
        available_on_linux=True,
    ),
)


def linux_providers() -> tuple[StorageProviderDescriptor, ...]:
    return tuple(p for p in ALL_PROVIDER_CONTRACTS if p.available_on_linux)


def find_provider(provider_id: str) -> Optional[StorageProviderDescriptor]:
    for provider in ALL_PROVIDER_CONTRACTS:
        if provider.id == provider_id:
            return provider
    return None


_OAUTH_ENV_VARS: dict[str, str] = {
    "google-drive": "FERRO_OAUTH_GOOGLE_CLIENT_ID",
    "google-photos": "FERRO_OAUTH_GOOGLE_CLIENT_ID",
    "onedrive": "FERRO_OAUTH_ONEDRIVE_CLIENT_ID",
    "dropbox": "FERRO_OAUTH_DROPBOX_APP_KEY",
    "box": "FERRO_OAUTH_BOX_CLIENT_ID",
}

_COMING_SOON_WITHOUT_CLIENT_ID: frozenset[str] = frozenset({"onedrive", "dropbox", "box"})


def resolve_oauth_client_id(provider_id: str, custom_client_id: Optional[str] = None) -> Optional[str]:
    """Resolve OAuth client ID from explicit BYO override or build/runtime env var."""
    if custom_client_id and custom_client_id.strip():
        return custom_client_id.strip()
    env_var = _OAUTH_ENV_VARS.get(provider_id)
    if env_var:
        val = os.environ.get(env_var, "").strip()
        if val:
            return val
    provider = find_provider(provider_id)
    if provider is not None and provider.default_client_id:
        return provider.default_client_id
    return None


def provider_availability(provider_id: str, custom_client_id: Optional[str] = None) -> str:
    """Return 'active', 'coming_soon', or 'macos_only' matching cross-platform rollout."""
    provider = find_provider(provider_id)
    if provider is None:
        return "coming_soon"
    if not provider.available_on_linux:
        return "macos_only"
    if provider_id in _COMING_SOON_WITHOUT_CLIENT_ID and resolve_oauth_client_id(provider_id, custom_client_id) is None:
        return "coming_soon"
    return "active"


def build_authorization_url(
    provider: StorageProviderDescriptor,
    redirect_port: int,
    state: str,
    pkce: PkceChallenge,
    custom_client_id: Optional[str] = None,
) -> Optional[str]:
    if not provider.authorize_endpoint:
        return None
    client_id = resolve_oauth_client_id(provider.id, custom_client_id) or ""
    if not client_id:
        return None
    query = urlencode(
        {
            "response_type": "code",
            "client_id": client_id,
            "redirect_uri": f"http://127.0.0.1:{redirect_port}/callback",
            "scope": " ".join(provider.scopes),
            "state": state,
            "code_challenge": pkce.challenge,
            "code_challenge_method": pkce.method,
        }
    )
    return f"{provider.authorize_endpoint}?{query}"


HttpOpener = Callable[[urllib.request.Request, float], tuple[int, bytes]]


def _default_http_opener(req: urllib.request.Request, timeout: float) -> tuple[int, bytes]:
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return int(resp.status), resp.read()
    except urllib.error.HTTPError as err:
        return int(err.code), err.read() if err.fp is not None else b""


def _mime_type(file_name: str) -> str:
    ext = Path(file_name).suffix.lower()
    return {
        ".png": "image/png",
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".webp": "image/webp",
        ".gif": "image/gif",
        ".mp4": "video/mp4",
        ".mov": "video/quicktime",
        ".pdf": "application/pdf",
        ".srt": "text/plain; charset=utf-8",
        ".md": "text/plain; charset=utf-8",
    }.get(ext, "application/octet-stream")


def _sign_aws_sigv4(
    url: str,
    method: str,
    headers: dict[str, str],
    payload: bytes,
    access_key: str,
    secret_key: str,
    region: str,
    service: str = "s3",
    now_utc: Optional[datetime] = None,
) -> dict[str, str]:
    parsed = urlparse(url)
    host = parsed.netloc
    dt = now_utc if now_utc is not None else datetime.now(timezone.utc)
    amz_date = dt.strftime("%Y%m%dT%H%M%SZ")
    date_stamp = dt.strftime("%Y%m%d")
    payload_hash = hashlib.sha256(payload).hexdigest()

    signed_headers_map = {
        "host": host,
        "x-amz-content-sha256": payload_hash,
        "x-amz-date": amz_date,
    }
    canonical_headers = "".join(f"{k}:{v}\n" for k, v in sorted(signed_headers_map.items()))
    signed_headers = ";".join(sorted(signed_headers_map.keys()))
    canonical_uri = parsed.path or "/"
    canonical_request = f"{method}\n{canonical_uri}\n{parsed.query}\n{canonical_headers}\n{signed_headers}\n{payload_hash}"

    scope = f"{date_stamp}/{region}/{service}/aws4_request"
    string_to_sign = f"AWS4-HMAC-SHA256\n{amz_date}\n{scope}\n{hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()}"

    def _hmac(key: bytes, msg: str) -> bytes:
        return hmac.new(key, msg.encode("utf-8"), hashlib.sha256).digest()

    k_date = _hmac(f"AWS4{secret_key}".encode("utf-8"), date_stamp)
    k_region = _hmac(k_date, region)
    k_service = _hmac(k_region, service)
    k_signing = _hmac(k_service, "aws4_request")
    signature = hmac.new(k_signing, string_to_sign.encode("utf-8"), hashlib.sha256).hexdigest()

    out = dict(headers)
    out["Host"] = host
    out["x-amz-date"] = amz_date
    out["x-amz-content-sha256"] = payload_hash
    out["Authorization"] = f"AWS4-HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={signed_headers}, Signature={signature}"
    return out


class IdempotentUploadRouter:
    """EIP Idempotent Upload Router + Dead Letter Queue + real OAuth PKCE & HTTP/WebDAV/S3 adapters."""

    def __init__(
        self,
        secret_store: Optional[SecretStore] = None,
        http_opener: Optional[HttpOpener] = None,
        local_dir: Optional[Path] = None,
        custom_configs: Optional[dict[str, CustomProviderConfig]] = None,
    ) -> None:
        self._secret_store: SecretStore = secret_store if secret_store is not None else InMemorySecretStore()
        self._http: HttpOpener = http_opener if http_opener is not None else _default_http_opener
        self._local_dir: Path = local_dir if local_dir is not None else (Path.home() / "Pictures" / DATA_FOLDER)
        self._custom_configs: dict[str, CustomProviderConfig] = dict(custom_configs or {})
        self._completed: set[str] = set()
        self._receipts: list[UploadReceipt] = []
        self._dlq: list[UploadEnvelope] = []

    @property
    def receipts(self) -> tuple[UploadReceipt, ...]:
        return tuple(self._receipts)

    @property
    def dlq(self) -> tuple[UploadEnvelope, ...]:
        return tuple(self._dlq)

    def configure_custom_provider(self, provider_id: str, config: CustomProviderConfig) -> None:
        self._custom_configs[provider_id] = config
        self._secret_store.save(json.dumps({"identity": config.identity, "secret": config.secret}), f"cred:{provider_id}")

    def store_token(self, provider_id: str, access_token: str) -> None:
        self._secret_store.save(access_token, f"oauth:{provider_id}")

    def store_token_bundle(self, provider_id: str, bundle: OAuthTokenBundle) -> None:
        self._secret_store.save(bundle.to_json(), f"oauth:{provider_id}")

    def read_token_bundle(self, provider_id: str) -> Optional[OAuthTokenBundle]:
        raw = self._secret_store.read(f"oauth:{provider_id}")
        if not raw:
            return None
        try:
            if raw.lstrip().startswith("{"):
                return OAuthTokenBundle.from_json(raw)
        except (ValueError, KeyError, json.JSONDecodeError):
            pass
        return OAuthTokenBundle(access_token=raw)

    def has_token(self, provider_id: str) -> bool:
        return bool(self._secret_store.read(f"oauth:{provider_id}"))

    def disconnect(self, provider_id: str) -> None:
        self._secret_store.delete(f"oauth:{provider_id}")
        self._secret_store.delete(f"cred:{provider_id}")
        self._custom_configs.pop(provider_id, None)

    def exchange_code_for_token(
        self,
        provider_id: str,
        code: str,
        redirect_uri: str,
        code_verifier: str,
        custom_client_id: Optional[str] = None,
        timeout: float = 20.0,
    ) -> OAuthTokenBundle:
        provider = find_provider(provider_id)
        endpoint = TOKEN_ENDPOINTS.get(provider_id)
        if provider is None or endpoint is None:
            raise ValueError(f"Provider '{provider_id}' does not support OAuth token exchange.")
        client_id = resolve_oauth_client_id(provider_id, custom_client_id) or ""
        body = urlencode(
            {
                "grant_type": "authorization_code",
                "client_id": client_id,
                "code": code,
                "redirect_uri": redirect_uri,
                "code_verifier": code_verifier,
            }
        ).encode("utf-8")
        req = urllib.request.Request(
            endpoint,
            data=body,
            method="POST",
            headers={
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json",
            },
        )
        status, resp_bytes = self._http(req, timeout)
        if not (200 <= status <= 299):
            raise RuntimeError(f"OAuth token exchange failed for {provider_id} (HTTP {status}).")
        parsed = json.loads(resp_bytes.decode("utf-8"))
        expires_in = parsed.get("expires_in")
        expires_at = time.time() + float(expires_in) if isinstance(expires_in, (int, float)) else None
        bundle = OAuthTokenBundle(
            access_token=str(parsed["access_token"]),
            refresh_token=parsed.get("refresh_token"),
            token_type=str(parsed.get("token_type", "Bearer")),
            scope=parsed.get("scope"),
            expires_at_epoch=expires_at,
        )
        self.store_token_bundle(provider_id, bundle)
        return bundle

    def refresh_token_if_needed(
        self,
        provider_id: str,
        custom_client_id: Optional[str] = None,
        skew_seconds: float = 60.0,
        now: Optional[float] = None,
        timeout: float = 20.0,
    ) -> OAuthTokenBundle:
        current = self.read_token_bundle(provider_id)
        if current is None:
            raise RuntimeError(f"Not signed in to {provider_id}.")
        if not current.is_expiring(skew_seconds=skew_seconds, now=now):
            return current
        if not current.refresh_token:
            raise RuntimeError(f"Stored token for {provider_id} is expiring and has no refresh_token.")
        provider = find_provider(provider_id)
        endpoint = TOKEN_ENDPOINTS.get(provider_id)
        if provider is None or endpoint is None:
            raise ValueError(f"Provider '{provider_id}' does not support OAuth token refresh.")
        client_id = resolve_oauth_client_id(provider_id, custom_client_id) or ""
        body = urlencode(
            {
                "grant_type": "refresh_token",
                "client_id": client_id,
                "refresh_token": current.refresh_token,
            }
        ).encode("utf-8")
        req = urllib.request.Request(
            endpoint,
            data=body,
            method="POST",
            headers={
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json",
            },
        )
        status, resp_bytes = self._http(req, timeout)
        if not (200 <= status <= 299):
            raise RuntimeError(f"OAuth token refresh failed for {provider_id} (HTTP {status}).")
        parsed = json.loads(resp_bytes.decode("utf-8"))
        expires_in = parsed.get("expires_in")
        base_now = time.time() if now is None else now
        expires_at = base_now + float(expires_in) if isinstance(expires_in, (int, float)) else None
        updated = OAuthTokenBundle(
            access_token=str(parsed["access_token"]),
            refresh_token=parsed.get("refresh_token") or current.refresh_token,
            token_type=str(parsed.get("token_type", current.token_type)),
            scope=parsed.get("scope") or current.scope,
            expires_at_epoch=expires_at,
        )
        self.store_token_bundle(provider_id, updated)
        return updated

    def upload_file(
        self,
        envelope: UploadEnvelope,
        data: bytes,
        is_online: bool = True,
        timeout: float = 30.0,
    ) -> UploadReceipt:
        now_iso = datetime.now(timezone.utc).isoformat()
        key = f"{envelope.provider_id}:{envelope.sha256}"
        if key in self._completed:
            dup = UploadReceipt(
                correlation_id=envelope.correlation_id,
                provider_id=envelope.provider_id,
                file_name=envelope.file_name,
                sha256=envelope.sha256,
                status=UploadStatus.DEDUPLICATED,
                remote_path=f"{envelope.provider_id}/{envelope.file_name}",
                timestamp_iso=now_iso,
            )
            self._receipts.append(dup)
            return dup

        if not is_online:
            self._dlq.append(envelope)
            queued = UploadReceipt(
                correlation_id=envelope.correlation_id,
                provider_id=envelope.provider_id,
                file_name=envelope.file_name,
                sha256=envelope.sha256,
                status=UploadStatus.QUEUED_OFFLINE,
                remote_path=f"pending://{envelope.provider_id}/{envelope.file_name}",
                timestamp_iso=now_iso,
            )
            self._receipts.append(queued)
            return queued

        remote_path, share_link = self._dispatch_upload(envelope, data, timeout=timeout)
        self._completed.add(key)
        receipt = UploadReceipt(
            correlation_id=envelope.correlation_id,
            provider_id=envelope.provider_id,
            file_name=envelope.file_name,
            sha256=envelope.sha256,
            status=UploadStatus.UPLOADED,
            remote_path=remote_path,
            timestamp_iso=now_iso,
            share_link=share_link,
        )
        self._receipts.append(receipt)
        return receipt

    def _dispatch_upload(
        self,
        envelope: UploadEnvelope,
        data: bytes,
        timeout: float = 30.0,
    ) -> tuple[str, Optional[str]]:
        pid = envelope.provider_id
        mime = _mime_type(envelope.file_name)

        if pid == "local":
            self._local_dir.mkdir(parents=True, exist_ok=True)
            dest = self._local_dir / envelope.file_name
            dest.write_bytes(data)
            return str(dest), None

        if pid == "google-drive":
            token = self.refresh_token_if_needed(pid, timeout=timeout)
            boundary = f"ferro-{secrets.token_hex(8)}"
            meta = json.dumps({"name": envelope.file_name}).encode("utf-8")
            body = (
                f"--{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".encode("utf-8")
                + meta
                + f"\r\n--{boundary}\r\nContent-Type: {mime}\r\n\r\n".encode("utf-8")
                + data
                + f"\r\n--{boundary}--\r\n".encode("utf-8")
            )
            req = urllib.request.Request(
                "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,webViewLink",
                data=body,
                method="POST",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": f"multipart/related; boundary={boundary}",
                },
            )
            status, resp_bytes = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"Google Drive upload failed (HTTP {status}).")
            parsed = json.loads(resp_bytes.decode("utf-8")) if resp_bytes else {}
            return f"google-drive://{parsed.get('id', envelope.file_name)}", parsed.get("webViewLink")

        if pid == "google-photos":
            token = self.refresh_token_if_needed(pid, timeout=timeout)
            up_req = urllib.request.Request(
                "https://photoslibrary.googleapis.com/v1/uploads",
                data=data,
                method="POST",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": "application/octet-stream",
                    "X-Goog-Upload-Protocol": "raw",
                    "X-Goog-Upload-Content-Type": mime,
                },
            )
            up_status, up_bytes = self._http(up_req, timeout)
            if not (200 <= up_status <= 299) or not up_bytes:
                raise RuntimeError(f"Google Photos raw upload failed (HTTP {up_status}).")
            upload_token = up_bytes.decode("utf-8").strip()
            create_body = json.dumps(
                {
                    "newMediaItems": [
                        {
                            "description": "Captured by FerroCapture",
                            "simpleMediaItem": {
                                "uploadToken": upload_token,
                                "fileName": envelope.file_name,
                            },
                        }
                    ]
                }
            ).encode("utf-8")
            cr_req = urllib.request.Request(
                "https://photoslibrary.googleapis.com/v1/mediaItems:batchCreate",
                data=create_body,
                method="POST",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": "application/json",
                },
            )
            cr_status, _ = self._http(cr_req, timeout)
            if not (200 <= cr_status <= 299):
                raise RuntimeError(f"Google Photos batchCreate failed (HTTP {cr_status}).")
            return f"google-photos://FerroCapture/{envelope.file_name}", None

        if pid == "onedrive":
            token = self.refresh_token_if_needed(pid, timeout=timeout)
            encoded = quote(envelope.file_name, safe="")
            req = urllib.request.Request(
                f"https://graph.microsoft.com/v1.0/me/drive/special/approot:/{encoded}:/content",
                data=data,
                method="PUT",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": mime,
                },
            )
            status, resp_bytes = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"OneDrive upload failed (HTTP {status}).")
            parsed = json.loads(resp_bytes.decode("utf-8")) if resp_bytes else {}
            return f"/Apps/FerroCapture/{envelope.file_name}", parsed.get("webUrl")

        if pid == "dropbox":
            token = self.refresh_token_if_needed(pid, timeout=timeout)
            db_path = f"/Apps/FerroCapture/{envelope.file_name}"
            req = urllib.request.Request(
                "https://content.dropboxapi.com/2/files/upload",
                data=data,
                method="POST",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": "application/octet-stream",
                    "Dropbox-API-Arg": json.dumps({"path": db_path, "mode": "add", "autorename": True}),
                },
            )
            status, _ = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"Dropbox upload failed (HTTP {status}).")
            return db_path, None

        if pid == "box":
            token = self.refresh_token_if_needed(pid, timeout=timeout)
            boundary = f"ferro-{secrets.token_hex(8)}"
            attrs = json.dumps({"name": envelope.file_name, "parent": {"id": "0"}}).encode("utf-8")
            body = (
                f"--{boundary}\r\nContent-Disposition: form-data; name=\"attributes\"\r\n\r\n".encode("utf-8")
                + attrs
                + f"\r\n--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{envelope.file_name}\"\r\nContent-Type: {mime}\r\n\r\n".encode("utf-8")
                + data
                + f"\r\n--{boundary}--\r\n".encode("utf-8")
            )
            req = urllib.request.Request(
                "https://upload.box.com/api/2.0/files/content",
                data=body,
                method="POST",
                headers={
                    "Authorization": f"{token.token_type} {token.access_token}",
                    "Content-Type": f"multipart/form-data; boundary={boundary}",
                },
            )
            status, _ = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"Box upload failed (HTTP {status}).")
            return f"/FerroCapture/{envelope.file_name}", None

        if pid == "nextcloud":
            cfg = self._custom_configs.get("nextcloud")
            if cfg is None:
                raise RuntimeError("Nextcloud server URL and app password are not configured.")
            base = cfg.endpoint_url.rstrip("/")
            target = f"{base}/remote.php/dav/files/{quote(cfg.identity, safe='')}/FerroCapture/{quote(envelope.file_name, safe='')}"
            basic = base64.b64encode(f"{cfg.identity}:{cfg.secret}".encode("utf-8")).decode("ascii")
            req = urllib.request.Request(
                target,
                data=data,
                method="PUT",
                headers={"Authorization": f"Basic {basic}", "Content-Type": mime},
            )
            status, _ = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"Nextcloud WebDAV PUT failed (HTTP {status}).")
            return target, target

        if pid == "s3":
            cfg = self._custom_configs.get("s3")
            if cfg is None:
                raise RuntimeError("S3 endpoint, bucket, and credentials are not configured.")
            base = cfg.endpoint_url.rstrip("/")
            bucket = cfg.destination_or_bucket.strip("/")
            target = f"{base}/{quote(bucket, safe='')}/{quote(envelope.file_name, safe='')}"
            signed_headers = _sign_aws_sigv4(
                url=target,
                method="PUT",
                headers={"Content-Type": mime},
                payload=data,
                access_key=cfg.identity,
                secret_key=cfg.secret,
                region=cfg.region,
            )
            req = urllib.request.Request(target, data=data, method="PUT", headers=signed_headers)
            status, _ = self._http(req, timeout)
            if not (200 <= status <= 299):
                raise RuntimeError(f"S3 upload failed (HTTP {status}).")
            share = f"{cfg.cdn_base_url.rstrip('/')}/{envelope.file_name}" if cfg.cdn_base_url else None
            return f"s3://{bucket}/{envelope.file_name}", share

        raise ValueError(f"Unsupported upload provider '{pid}'.")

    def enqueue(self, envelope: UploadEnvelope, is_online: bool) -> UploadReceipt:
        now = datetime.now(timezone.utc).isoformat()
        key = f"{envelope.provider_id}:{envelope.sha256}"
        if key in self._completed:
            dup = UploadReceipt(
                correlation_id=envelope.correlation_id,
                provider_id=envelope.provider_id,
                file_name=envelope.file_name,
                sha256=envelope.sha256,
                status=UploadStatus.DEDUPLICATED,
                remote_path=f"{envelope.provider_id}/{envelope.file_name}",
                timestamp_iso=now,
            )
            self._receipts.append(dup)
            return dup
        if not is_online:
            self._dlq.append(envelope)
            queued = UploadReceipt(
                correlation_id=envelope.correlation_id,
                provider_id=envelope.provider_id,
                file_name=envelope.file_name,
                sha256=envelope.sha256,
                status=UploadStatus.QUEUED_OFFLINE,
                remote_path=f"pending://{envelope.provider_id}/{envelope.file_name}",
                timestamp_iso=now,
            )
            self._receipts.append(queued)
            return queued
        self._completed.add(key)
        ok = UploadReceipt(
            correlation_id=envelope.correlation_id,
            provider_id=envelope.provider_id,
            file_name=envelope.file_name,
            sha256=envelope.sha256,
            status=UploadStatus.UPLOADED,
            remote_path=f"{envelope.provider_id}/{envelope.file_name}",
            timestamp_iso=now,
        )
        self._receipts.append(ok)
        return ok

    def retry_dlq(self, is_online: bool) -> tuple[UploadReceipt, ...]:
        if not is_online or not self._dlq:
            return ()
        pending = tuple(self._dlq)
        self._dlq.clear()
        return tuple(self.enqueue(env, is_online=True) for env in pending)
