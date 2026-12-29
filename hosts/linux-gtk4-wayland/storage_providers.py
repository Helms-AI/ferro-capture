#!/usr/bin/env python3
"""`@ferro/storage@1` provider contracts, RFC 7636 PKCE (S256), libsecret store, and EIP router."""
from __future__ import annotations

import base64
import hashlib
import secrets
import shutil
import subprocess
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
from threading import Lock
from typing import Optional, Protocol
from urllib.parse import urlencode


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


class LibsecretSecretStore:
    """Secret Service (`libsecret`) adapter backed by `secret-tool` (never logs secrets)."""

    def __init__(self, service: str = "ai.helms.ferro-capture.oauth") -> None:
        self._service = service

    @property
    def service(self) -> str:
        return self._service

    @staticmethod
    def is_available() -> bool:
        return shutil.which("secret-tool") is not None

    def save(self, secret: str, account: str) -> None:
        if not self.is_available():
            raise RuntimeError("secret-tool (libsecret) is not available on this host.")
        subprocess.run(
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
            check=True,
            capture_output=True,
        )

    def read(self, account: str) -> Optional[str]:
        if not self.is_available():
            return None
        res = subprocess.run(
            ["secret-tool", "lookup", "service", self._service, "account", account],
            text=True,
            capture_output=True,
            check=False,
        )
        return res.stdout.strip() if res.returncode == 0 and res.stdout else None

    def delete(self, account: str) -> None:
        if not self.is_available():
            return
        subprocess.run(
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
        default_destination="~/Pictures/FerroCapture",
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
        default_client_id="ferro-capture-google.apps.googleusercontent.com",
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
        default_client_id="ferro-capture-google.apps.googleusercontent.com",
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
        default_client_id="ferro-capture-msgraph-app-id",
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
        default_client_id="ferro-capture-dropbox-app-key",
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
        default_client_id="ferro-capture-box-client-id",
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


def build_authorization_url(
    provider: StorageProviderDescriptor,
    redirect_port: int,
    state: str,
    pkce: PkceChallenge,
    custom_client_id: Optional[str] = None,
) -> Optional[str]:
    if not provider.authorize_endpoint:
        return None
    override = custom_client_id.strip() if custom_client_id else ""
    client_id = override or (provider.default_client_id or "")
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


class IdempotentUploadRouter:
    """EIP Idempotent Upload Router + Dead Letter Queue matching macOS/Windows."""

    def __init__(self, secret_store: Optional[SecretStore] = None) -> None:
        self._secret_store: SecretStore = (
            secret_store if secret_store is not None else InMemorySecretStore()
        )
        self._completed: set[str] = set()
        self._receipts: list[UploadReceipt] = []
        self._dlq: list[UploadEnvelope] = []

    @property
    def receipts(self) -> tuple[UploadReceipt, ...]:
        return tuple(self._receipts)

    @property
    def dlq(self) -> tuple[UploadEnvelope, ...]:
        return tuple(self._dlq)

    def store_token(self, provider_id: str, access_token: str) -> None:
        self._secret_store.save(access_token, f"oauth:{provider_id}")

    def has_token(self, provider_id: str) -> bool:
        return bool(self._secret_store.read(f"oauth:{provider_id}"))

    def disconnect(self, provider_id: str) -> None:
        self._secret_store.delete(f"oauth:{provider_id}")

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
