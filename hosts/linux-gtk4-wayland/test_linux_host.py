#!/usr/bin/env python3
"""Unit tests for FerroCapture Linux GTK4 / Wayland host backends."""
from __future__ import annotations

import json
import signal
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import ferro_capture_gtk4 as host  # noqa: E402
import storage_providers as sp  # noqa: E402


class _FakeCompleted:
    def __init__(self, returncode: int = 0, stdout: str = "", stderr: str = "") -> None:
        self.returncode = returncode
        self.stdout = stdout
        self.stderr = stderr


class _FakePopen:
    def __init__(self, pid: int = 4242) -> None:
        self.pid = pid
        self.signals: list[int] = []
        self._stopped = False

    def poll(self) -> int | None:
        return 0 if self._stopped else None

    def send_signal(self, sig: int) -> None:
        self.signals.append(sig)
        self._stopped = True

    def wait(self, timeout: float = 10.0) -> int:
        self._stopped = True
        return 0

    def terminate(self) -> None:
        self._stopped = True

    def kill(self) -> None:
        self._stopped = True


class LinuxHostTests(unittest.TestCase):
    def test_themes_and_gtk4_css(self) -> None:
        self.assertEqual(len(host.FERRO_THEMES), 6)
        dark = host.resolve_theme("ferro")
        css = dark.to_gtk4_css()
        self.assertIn("@define-color ferro_accent #dc2626;", css)
        self.assertEqual(host.resolve_theme("unknown-id").id, "ferro")

    def test_capture_region_grim_slurp_zero_shell(self) -> None:
        calls: list[list[str]] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            calls.append(argv)
            if argv[0] == "slurp":
                return _FakeCompleted(0, stdout="10,20 320x240\n")
            return _FakeCompleted(0)

        caps = host.LinuxCaptureCapabilities(
            session_type="wayland",
            has_xdg_portal=True,
            has_grim=True,
            has_slurp=True,
            has_wf_recorder=True,
            has_tesseract=True,
            has_secret_tool=True,
            has_zbarimg=True,
        )
        engine = host.WaylandCaptureEngine(caps=caps, runner=fake_run)
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "shot.png"
            art = engine.capture_region(out, interactive_slurp=True)
            self.assertTrue(art.executed)
            self.assertEqual(art.backend, host.LinuxCaptureBackendKind.GRIM_SLURP)
            self.assertEqual(calls[0], ["slurp"])
            self.assertEqual(calls[1], ["grim", "-g", "10,20 320x240", str(out)])

    def test_capture_region_portal_fallback(self) -> None:
        calls: list[list[str]] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            calls.append(argv)
            return _FakeCompleted(0)

        caps = host.LinuxCaptureCapabilities("wayland", True, False, False, False, False, False, False)
        engine = host.WaylandCaptureEngine(caps=caps, runner=fake_run)
        with tempfile.TemporaryDirectory() as tmp:
            art = engine.capture_region(Path(tmp) / "portal.png")
            self.assertTrue(art.executed)
            self.assertEqual(art.backend, host.LinuxCaptureBackendKind.XDG_PORTAL)
            self.assertEqual(calls[0][0], "gdbus")

    def test_wf_recorder_start_stop_pid_tracking(self) -> None:
        spawned: list[list[str]] = []
        fake_proc = _FakePopen(pid=9876)

        def fake_popen(argv: list[str], **kwargs: object) -> _FakePopen:
            spawned.append(argv)
            return fake_proc

        caps = host.LinuxCaptureCapabilities("wayland", True, True, True, True, True, True, True)
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "wf.pid.json"
            out = Path(tmp) / "clip.mp4"
            engine = host.WaylandCaptureEngine(caps=caps, popen_factory=fake_popen, pid_file=pid_file)
            started = engine.start_video_recording(out, region=host.CaptureRegion(0, 0, 1280, 720), audio=False)
            self.assertTrue(started.executed)
            self.assertEqual(started.pid, 9876)
            self.assertEqual(engine.active_recording_pid, 9876)
            self.assertTrue(pid_file.exists())
            self.assertNotIn("--audio", spawned[0])

            stopped = engine.stop_video_recording()
            self.assertIsNotNone(stopped)
            assert stopped is not None
            self.assertEqual(stopped.pid, 9876)
            self.assertEqual(fake_proc.signals, [signal.SIGINT])
            self.assertFalse(pid_file.exists())

    def test_tesseract_ocr_and_zbarimg_qr(self) -> None:
        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            if argv[0] == "tesseract":
                return _FakeCompleted(0, stdout="Hello Wayland OCR\n")
            if argv[0] == "zbarimg":
                return _FakeCompleted(0, stdout="https://example.org/qr\n")
            return _FakeCompleted(1, stderr="unexpected")

        caps = host.LinuxCaptureCapabilities("wayland", False, False, False, False, True, False, True)
        engine = host.WaylandCaptureEngine(caps=caps, runner=fake_run)
        self.assertEqual(engine.extract_text_offline(Path("/tmp/x.png")), "Hello Wayland OCR")
        self.assertEqual(engine.decode_qr_codes(Path("/tmp/qr.png")), ["https://example.org/qr"])

        def no_qr_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            return _FakeCompleted(4)

        empty_engine = host.WaylandCaptureEngine(caps=caps, runner=no_qr_run)
        self.assertEqual(empty_engine.decode_qr_codes(Path("/tmp/empty.png")), [])

    def test_libsecret_passes_secret_via_stdin_never_argv(self) -> None:
        seen_argv: list[str] = []
        seen_input: list[str] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            seen_argv.extend(argv)
            if "input" in kwargs and kwargs["input"] is not None:
                seen_input.append(str(kwargs["input"]))
            return _FakeCompleted(0, stdout="stored-token\n")

        store = sp.LibsecretSecretStore(runner=fake_run, availability_check=lambda: True)
        secret_val = "super-secret-oauth-token-123"
        store.save(secret_val, "oauth:onedrive")
        self.assertNotIn(secret_val, " ".join(seen_argv))
        self.assertEqual(seen_input, [secret_val])
        self.assertEqual(store.read("oauth:onedrive"), "stored-token")

    def test_oauth_pkce_exchange_and_refresh(self) -> None:
        requests: list[tuple[str, bytes]] = []

        def fake_http(req: object, timeout: float) -> tuple[int, bytes]:
            url = req.full_url  # type: ignore[attr-defined]
            data = req.data or b""  # type: ignore[attr-defined]
            requests.append((url, data))
            if b"grant_type=authorization_code" in data:
                return 200, json.dumps(
                    {
                        "access_token": "tok-initial",
                        "refresh_token": "ref-keep",
                        "expires_in": 10,
                    }
                ).encode("utf-8")
            return 200, json.dumps(
                {
                    "access_token": "tok-refreshed",
                    "expires_in": 3600,
                }
            ).encode("utf-8")

        router = sp.IdempotentUploadRouter(http_opener=fake_http)
        pkce = sp.PkceChallenge.generate()
        auth_url = sp.build_authorization_url(sp.find_provider("onedrive"), 49152, "st-1", pkce)  # type: ignore[arg-type]
        self.assertIsNotNone(auth_url)
        assert auth_url is not None
        self.assertIn("code_challenge_method=S256", auth_url)

        initial = router.exchange_code_for_token("onedrive", "code-1", "http://127.0.0.1:49152/callback", pkce.verifier)
        self.assertEqual(initial.access_token, "tok-initial")
        # Expiring within 60s skew -> triggers refresh and preserves refresh_token
        refreshed = router.refresh_token_if_needed("onedrive", skew_seconds=60.0, now=time.time() + 1)
        self.assertEqual(refreshed.access_token, "tok-refreshed")
        self.assertEqual(refreshed.refresh_token, "ref-keep")
        # Fresh token -> skips HTTP
        before_count = len(requests)
        cached = router.refresh_token_if_needed("onedrive", skew_seconds=60.0, now=time.time())
        self.assertEqual(cached.access_token, "tok-refreshed")
        self.assertEqual(len(requests), before_count)

    def test_upload_adapters_google_photos_and_s3_sigv4(self) -> None:
        captured_headers: dict[str, str] = {}

        def fake_http(req: object, timeout: float) -> tuple[int, bytes]:
            url = req.full_url  # type: ignore[attr-defined]
            if "photoslibrary.googleapis.com/v1/uploads" in url:
                return 200, b"upload-tok-1"
            if "mediaItems:batchCreate" in url:
                return 200, b"{}"
            if "s3.local" in url:
                captured_headers.update(dict(req.headers.items()))  # type: ignore[attr-defined]
                return 200, b""
            return 200, json.dumps({"id": "file-1", "webViewLink": "https://drive.google.com/file/d/file-1"}).encode("utf-8")

        with tempfile.TemporaryDirectory() as tmp:
            router = sp.IdempotentUploadRouter(
                http_opener=fake_http,
                local_dir=Path(tmp),
                custom_configs={
                    "s3": sp.CustomProviderConfig(
                        endpoint_url="https://s3.local",
                        destination_or_bucket="shots",
                        identity="AKIAEXAMPLE",
                        secret="secret-key",
                        region="us-west-2",
                        cdn_base_url="https://cdn.example.org",
                    )
                },
            )
            router.store_token_bundle("google-photos", sp.OAuthTokenBundle(access_token="gp-tok"))
            env_gp = sp.UploadEnvelope("c1", "v1", "google-photos", "shot.png", "aaa", 5)
            rec_gp = router.upload_file(env_gp, b"12345")
            self.assertEqual(rec_gp.status, sp.UploadStatus.UPLOADED)
            self.assertIsNone(rec_gp.share_link)

            env_s3 = sp.UploadEnvelope("c2", "v2", "s3", "shot.png", "bbb", 5)
            rec_s3 = router.upload_file(env_s3, b"12345")
            self.assertEqual(rec_s3.share_link, "https://cdn.example.org/shot.png")
            self.assertIn("Authorization", captured_headers)
            self.assertIn("AWS4-HMAC-SHA256", captured_headers["Authorization"])

            env_local = sp.UploadEnvelope("c3", "v3", "local", "local.png", "ccc", 4)
            rec_local = router.upload_file(env_local, b"data")
            self.assertTrue(Path(rec_local.remote_path).exists())

            # Dedup check
            dup = router.upload_file(env_local, b"data")
            self.assertEqual(dup.status, sp.UploadStatus.DEDUPLICATED)

    def test_gtk4_headless_graceful_exit_without_gi(self) -> None:
        # On macOS CI without PyGObject/GTK4, run_gtk4_app must return non-zero cleanly (no uncaught traceback)
        try:
            import gi  # type: ignore[import-not-found]  # noqa: F401
        except Exception:
            self.assertEqual(host.run_gtk4_app(), 1)


if __name__ == "__main__":
    unittest.main()
