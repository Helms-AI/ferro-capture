#!/usr/bin/env python3
"""Unit tests for FerroCapture Linux GTK4 / Wayland + X11 host backends, state, CLI, and MCP."""
from __future__ import annotations

import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import ferro_capture_gtk4 as host  # noqa: E402
import ferro_capture_state as state  # noqa: E402
import storage_providers as sp  # noqa: E402
import hotkeys_and_tray as ht  # noqa: E402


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
        for theme in host.FERRO_THEMES:
            css = theme.to_gtk4_css()
            self.assertIn(f"@define-color ferro_accent {theme.accent};", css)
            self.assertIn("@define-color ferro_bg_canvas", css)
        dark = host.resolve_theme("ferro")
        css = dark.to_gtk4_css()
        self.assertIn("@define-color ferro_accent #dc2626;", css)
        self.assertEqual(host.resolve_theme("unknown-id").id, "ferro")

    def test_full_app_stylesheet_contains_all_tokens(self) -> None:
        for theme in host.FERRO_THEMES:
            css = host.build_app_stylesheet(theme)
            self.assertIn("ferro-topbar", css)
            self.assertIn("ferro-primary-btn", css)
            self.assertIn("ferro-card", css)
            self.assertIn(theme.accent, css)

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

    def test_capture_x11_display_and_region_via_import(self) -> None:
        calls: list[list[str]] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            calls.append(argv)
            return _FakeCompleted(0)

        caps = host.LinuxCaptureCapabilities(
            session_type="x11",
            has_xdg_portal=True,
            has_grim=False,
            has_slurp=False,
            has_wf_recorder=False,
            has_tesseract=False,
            has_secret_tool=False,
            has_zbarimg=False,
            has_import=True,
            has_ffmpeg=True,
            has_xdotool=True,
            has_xclip=True,
            display_env=":0",
        )
        engine = host.WaylandCaptureEngine(caps=caps, runner=fake_run)
        self.assertEqual(caps.preferred_still_backend, host.LinuxCaptureBackendKind.X11_IMPORT)
        self.assertEqual(caps.preferred_video_backend, host.LinuxCaptureBackendKind.X11_FFMPEG)
        with tempfile.TemporaryDirectory() as tmp:
            disp_out = Path(tmp) / "disp.png"
            art = engine.capture_display(disp_out)
            self.assertTrue(art.executed)
            self.assertEqual(art.backend, host.LinuxCaptureBackendKind.X11_IMPORT)
            self.assertEqual(calls[0], ["import", "-window", "root", str(disp_out)])

            reg_out = Path(tmp) / "reg.png"
            art2 = engine.capture_region(reg_out, region=host.CaptureRegion(15, 25, 400, 300))
            self.assertTrue(art2.executed)
            self.assertEqual(calls[1], ["import", "-window", "root", "-crop", "400x300+15+25", "+repage", str(reg_out)])

    def test_x11_ffmpeg_video_start_stop_pid_tracking(self) -> None:
        spawned: list[list[str]] = []
        fake_proc = _FakePopen(pid=5555)

        def fake_popen(argv: list[str], **kwargs: object) -> _FakePopen:
            spawned.append(argv)
            return fake_proc

        caps = host.LinuxCaptureCapabilities(
            session_type="x11",
            has_xdg_portal=False,
            has_grim=False,
            has_slurp=False,
            has_wf_recorder=False,
            has_tesseract=False,
            has_secret_tool=False,
            has_zbarimg=False,
            has_import=True,
            has_ffmpeg=True,
            display_env=":0",
        )
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "rec.pid.json"
            out = Path(tmp) / "clip.mp4"
            engine = host.WaylandCaptureEngine(caps=caps, popen_factory=fake_popen, pid_file=pid_file)
            started = engine.start_video_recording(out, region=host.CaptureRegion(10, 20, 640, 480), audio=False)
            self.assertTrue(started.executed)
            self.assertEqual(started.backend, host.LinuxCaptureBackendKind.X11_FFMPEG)
            self.assertEqual(started.pid, 5555)
            self.assertIn("x11grab", spawned[0])
            self.assertIn(":0.0+10,20", spawned[0])
            self.assertIn("640x480", spawned[0])

            stopped = engine.stop_video_recording()
            self.assertIsNotNone(stopped)
            assert stopped is not None
            self.assertEqual(stopped.pid, 5555)
            self.assertEqual(fake_proc.signals, [signal.SIGINT])
            self.assertFalse(pid_file.exists())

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

    def test_missing_optional_tools_return_actionable_install_hint(self) -> None:
        caps = host.LinuxCaptureCapabilities("wayland", False, False, False, False, False, False, False)
        engine = host.WaylandCaptureEngine(caps=caps)
        with self.assertRaises(RuntimeError) as ocr_err:
            engine.extract_text_offline(Path("/tmp/x.png"))
        self.assertIn("tesseract-ocr", str(ocr_err.exception))
        with self.assertRaises(RuntimeError) as qr_err:
            engine.decode_qr_codes(Path("/tmp/x.png"))
        self.assertIn("zbar-tools", str(qr_err.exception))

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

    def test_no_fake_oauth_placeholders_and_coming_soon_providers(self) -> None:
        for provider in sp.ALL_PROVIDER_CONTRACTS:
            if provider.default_client_id is not None:
                self.assertNotIn("ferro-capture-google", provider.default_client_id)
                self.assertNotIn("ferro-capture-msgraph", provider.default_client_id)
                self.assertNotIn("ferro-capture-dropbox", provider.default_client_id)
                self.assertNotIn("ferro-capture-box", provider.default_client_id)
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(sp.provider_availability("google-drive"), "active")
            self.assertEqual(sp.provider_availability("google-photos"), "active")
            self.assertEqual(sp.provider_availability("onedrive"), "coming_soon")
            self.assertEqual(sp.provider_availability("dropbox"), "coming_soon")
            self.assertEqual(sp.provider_availability("box"), "coming_soon")
            self.assertEqual(sp.provider_availability("icloud"), "macos_only")
            self.assertEqual(sp.provider_availability("onedrive", custom_client_id="custom-id"), "active")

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
        auth_url = sp.build_authorization_url(
            sp.find_provider("onedrive"),  # type: ignore[arg-type]
            49152,
            "st-1",
            pkce,
            custom_client_id="test-client-id",
        )
        self.assertIsNotNone(auth_url)
        assert auth_url is not None
        self.assertIn("code_challenge_method=S256", auth_url)

        initial = router.exchange_code_for_token(
            "onedrive",
            "code-1",
            "http://127.0.0.1:49152/callback",
            pkce.verifier,
            custom_client_id="test-client-id",
        )
        self.assertEqual(initial.access_token, "tok-initial")
        refreshed = router.refresh_token_if_needed(
            "onedrive",
            skew_seconds=60.0,
            now=time.time() + 1,
            custom_client_id="test-client-id",
        )
        self.assertEqual(refreshed.access_token, "tok-refreshed")
        self.assertEqual(refreshed.refresh_token, "ref-keep")
        before_count = len(requests)
        cached = router.refresh_token_if_needed(
            "onedrive",
            skew_seconds=60.0,
            now=time.time(),
            custom_client_id="test-client-id",
        )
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

            dup = router.upload_file(env_local, b"data")
            self.assertEqual(dup.status, sp.UploadStatus.DEDUPLICATED)

    def test_gtk4_headless_graceful_exit_without_gi(self) -> None:
        try:
            import gi  # type: ignore[import-not-found]  # noqa: F401
        except Exception:
            self.assertEqual(host.run_gtk4_app(), 1)


class LinuxStateAndServicesTests(unittest.TestCase):
    def test_app_settings_persistence_roundtrip(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            store = state.AppSettingsStore(Path(tmp) / "settings.json")
            defaults = store.load()
            self.assertTrue(defaults.open_in_editor_after_capture)
            self.assertTrue(defaults.auto_copy_to_clipboard)
            self.assertTrue(defaults.auto_copy_video_to_clipboard)
            self.assertEqual(defaults.theme_id, "ferro")
            self.assertTrue(defaults.ai_offline_only)

            updated = state.AppSettings(
                open_in_editor_after_capture=False,
                auto_copy_to_clipboard=False,
                auto_copy_video_to_clipboard=True,
                theme_id="obsidian",
                default_image_format="WEBP",
                default_provider_id="google-drive",
                replay_seconds=120,
            )
            store.save(updated)
            reloaded = store.load()
            self.assertEqual(reloaded, updated)

    def test_vault_store_empty_and_crud_delete_modes(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            vault_dir = root / "vault"
            vault_dir.mkdir()
            store = state.LocalVaultStore(state_dir=root / "state", vault_dir=vault_dir)
            self.assertEqual(store.list_entries(), [])

            img = vault_dir / "shot.png"
            img.write_bytes(b"\x89PNG\r\n\x1a\nfake")
            entry = store.add_file(img, kind="image", app_name="Terminal", ocr_text="hello world")
            self.assertEqual(len(store.list_entries()), 1)
            self.assertEqual(len(store.search(query="hello")), 1)
            self.assertEqual(len(store.search(media_type="video")), 0)

            tagged = store.add_tags(entry.id, ["docs", "bug"])
            self.assertIsNotNone(tagged)
            assert tagged is not None
            self.assertIn("docs", tagged.tags)

            # DB-only delete leaves file on disk
            self.assertTrue(store.remove_entry(entry.id, delete_file=False))
            self.assertEqual(store.list_entries(), [])
            self.assertTrue(img.exists())

            # Full delete removes file on disk
            entry2 = store.add_file(img, kind="image", app_name="Terminal")
            self.assertTrue(store.remove_entry(entry2.id, delete_file=True))
            self.assertFalse(img.exists())

    def test_pipeline_store_crud_and_persistence(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            store = state.PipelineStore(Path(tmp) / "pipelines.json")
            items = store.load()
            self.assertGreaterEqual(len(items), 1)
            created = store.create(name="PR Screenshot", steps=["capture_region", "ocr_extract", "redact_pii"])
            store.rename(created.id, "PR Safe Shot")
            store.set_destination(created.id, "local")
            store.add_step(created.id, "copy_clipboard")
            store.move_step(created.id, 3, -1)
            store.remove_step(created.id, 0)
            store.toggle_enabled(created.id)

            reloaded = store.get(created.id)
            self.assertIsNotNone(reloaded)
            assert reloaded is not None
            self.assertEqual(reloaded.name, "PR Safe Shot")
            self.assertFalse(reloaded.enabled)
            self.assertEqual(reloaded.steps, ["ocr_extract", "copy_clipboard", "redact_pii"])

            self.assertTrue(store.delete(created.id))
            self.assertIsNone(store.get(created.id))

    def test_audit_log_empty_when_missing_and_redacts_pii(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            log = state.AuditLogStore(Path(tmp) / "audit.jsonl")
            self.assertEqual(log.read_recent(), [])
            log.append(harness="MCP", tool="ocr_extract", target="token=sk-1234567890abcdef123456", status="ok")
            entries = log.read_recent()
            self.assertEqual(len(entries), 1)
            self.assertNotIn("sk-1234567890abcdef123456", entries[0].target)
            self.assertIn("[REDACTED", entries[0].target)

    def test_desktop_entry_and_default_image_editor_service(self) -> None:
        import ferro_capture_state as state

        desktop = state.generate_desktop_entry(exec_path="/usr/local/bin/ferro-capture")
        self.assertIn("[Desktop Entry]", desktop)
        self.assertIn("Exec=/usr/local/bin/ferro-capture --gui %F", desktop)
        for mime in ("image/png", "image/jpeg", "image/webp", "image/gif", "image/tiff", "video/mp4"):
            self.assertIn(mime, desktop)

        calls: list[list[str]] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            calls.append(argv)
            if argv[:2] == ["xdg-mime", "query"]:
                return _FakeCompleted(0, stdout="ferro-capture.desktop\n")
            return _FakeCompleted(0)

        with tempfile.TemporaryDirectory() as tmp:
            svc = state.DefaultEditorService(
                applications_dir=Path(tmp) / "applications",
                runner=fake_run,
                which_fn=lambda name: "/usr/bin/xdg-mime" if name == "xdg-mime" else None,
            )
            desktop_path = svc.install_desktop_entry(exec_path="/opt/ferro/ferro-capture")
            self.assertTrue(desktop_path.exists())
            ok, msg = svc.set_as_default_image_editor()
            self.assertTrue(ok)
            self.assertIn("default", msg.lower())
            self.assertTrue(any(c[:3] == ["xdg-mime", "default", "ferro-capture.desktop"] for c in calls))
            statuses = svc.query_status()
            self.assertTrue(all(v == "ferro-capture.desktop" for v in statuses.values()))

    def test_clipboard_service_wayland_and_x11(self) -> None:
        import ferro_capture_state as state

        calls: list[tuple[list[str], bytes | None]] = []

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            # Verify clipboard commands never use capture_output=True (prevents xclip/wl-copy FD deadlock).
            self.assertEqual(kwargs.get("stdout"), subprocess.DEVNULL)
            self.assertEqual(kwargs.get("stderr"), subprocess.DEVNULL)
            raw = kwargs.get("input")
            calls.append((argv, raw if isinstance(raw, bytes) else (str(raw).encode("utf-8") if raw is not None else None)))
            return _FakeCompleted(0)

        with tempfile.TemporaryDirectory() as tmp:
            img = Path(tmp) / "cap.png"
            img.write_bytes(b"PNGDATA")

            wl = state.ClipboardService(
                session_type="wayland",
                wayland_display="wayland-0",
                runner=fake_run,
                which_fn=lambda n: f"/usr/bin/{n}" if n == "wl-copy" else None,
            )
            ok, _ = wl.copy_image(img)
            self.assertTrue(ok)
            self.assertEqual(calls[0][0], ["wl-copy", "--type", "image/png"])
            self.assertEqual(calls[0][1], b"PNGDATA")

            calls.clear()
            x11 = state.ClipboardService(
                session_type="x11",
                wayland_display="",
                runner=fake_run,
                which_fn=lambda n: f"/usr/bin/{n}" if n == "xclip" else None,
            )
            ok2, _ = x11.copy_image(img)
            self.assertTrue(ok2)
            self.assertEqual(calls[0][0], ["xclip", "-selection", "clipboard", "-t", "image/png", "-i", str(img)])

            calls.clear()
            ok3, _ = x11.copy_file_uri(img)
            self.assertTrue(ok3)
            self.assertEqual(calls[0][0], ["xclip", "-selection", "clipboard", "-t", "text/uri-list", "-i"])
            self.assertTrue(calls[0][1] is not None and calls[0][1].startswith(b"file://"))

    def test_pii_scanner_and_offline_ai_analyzer(self) -> None:
        import ferro_capture_state as state

        scan = state.scan_pii("Error with sk-abcdefghijklmnopqrstuvwxyz123456 and user@example.org")
        self.assertGreaterEqual(scan.finding_count, 2)
        self.assertNotIn("sk-abcdefghijklmnopqrstuvwxyz123456", scan.redacted_text)
        self.assertNotIn("user@example.org", scan.redacted_text)

        res = state.analyze_text_ai(
            mode="stacktrace-pack",
            text="panic: nil pointer with api_key=sk-1234567890abcdef123456",
            offline_only=True,
        )
        self.assertEqual(res.backend, "offline-deterministic")
        self.assertNotIn("sk-1234567890abcdef123456", res.summary)
        self.assertIn("stacktrace-pack", res.mode)

    def test_hotkeys_store_persistence_and_conflicts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "hotkeys.json"
            reg = ht.load_hotkeys_registry(path)
            self.assertEqual(len(reg.bindings), 26)
            self.assertEqual(reg.shortcut_for(ht.HotkeyAction.CAPTURE_REGION_IMAGE), "Alt+Super+4")
            self.assertEqual(reg.shortcut_for(ht.HotkeyAction.RECORD_REGION_VIDEO), "Alt+Super+5")
            self.assertEqual(reg.shortcut_for(ht.HotkeyAction.ASK_AI_REPLAY), "Alt+Super+A")
            for preset in ht.HotkeyPreset:
                preg = ht.HotkeyAndTrayRegistry(preset)
                self.assertEqual(len(preg.bindings), 26, f"preset {preset.value} binding count")
                self.assertEqual(preg.detect_conflicts(), (), f"preset {preset.value} conflicts")
            menu_ids = {
                item.id
                for section in reg.build_status_notifier_menu("Local Folder", 60, False, False, 0)
                for item in section.items
            }
            self.assertIn("capture_region_image", menu_ids)
            self.assertIn("record_region_video", menu_ids)
            self.assertIn("ask_ai_replay", menu_ids)
            reg.apply_preset(ht.HotkeyPreset.CLEANSHOT)
            reg.update_binding(ht.HotkeyAction.CAPTURE_REGION, "Ctrl+Shift+X")
            ht.save_hotkeys_registry(reg, path)

            reloaded = ht.load_hotkeys_registry(path)
            self.assertEqual(reloaded.preset, ht.HotkeyPreset.CLEANSHOT)
            self.assertEqual(reloaded.shortcut_for(ht.HotkeyAction.CAPTURE_REGION), "Ctrl+Shift+X")

    def test_split_editor_quick_shelf_and_live_privacy_settings(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "settings.json"
            # Legacy JSON with only open_in_editor_after_capture=False should default video flag to False too
            path.write_text(json.dumps({"open_in_editor_after_capture": False, "quick_shelf_auto_dismiss_seconds": 99}), encoding="utf-8")
            store = state.AppSettingsStore(path)
            legacy = store.load()
            self.assertFalse(legacy.open_in_editor_after_capture)
            self.assertFalse(legacy.open_video_in_editor_after_recording)
            self.assertEqual(legacy.quick_shelf_auto_dismiss_seconds, 6)
            self.assertEqual(len(legacy.live_privacy_rules), 3)
            self.assertFalse(legacy.include_cursor_in_still_capture)
            self.assertFalse(legacy.play_capture_sound)
            self.assertTrue(legacy.show_quick_shelf_after_capture)
            self.assertFalse(legacy.auto_upload_after_capture)
            self.assertTrue(legacy.show_cursor_in_video)

            for allowed in (3, 5, 6, 10, 15, 30, 0):
                self.assertEqual(state.normalize_quick_shelf_auto_dismiss_seconds(allowed), allowed)
            self.assertEqual(state.normalize_quick_shelf_auto_dismiss_seconds(42), 6)

            rules = [
                state.LivePrivacyRule(id="env-secrets", label=".env & API key buffers", match_pattern=".env", enabled=True),
                state.LivePrivacyRule(id="slack-dms", label="Slack DM windows", match_pattern="slack", enabled=False),
            ]
            self.assertIsNotNone(state.should_mask_window("prod.env - Vim", "kitty", rules))
            self.assertIsNone(state.should_mask_window("General", "Slack", rules))

            updated = state.AppSettings(
                open_in_editor_after_capture=True,
                open_video_in_editor_after_recording=False,
                include_cursor_in_still_capture=True,
                play_capture_sound=True,
                show_quick_shelf_after_capture=False,
                quick_shelf_auto_dismiss_seconds=15,
                auto_upload_after_capture=True,
                show_cursor_in_video=False,
                live_privacy_rules=rules,
            )
            store.save(updated)
            reloaded = store.load()
            self.assertEqual(reloaded, updated)

    def test_image_annotation_export_with_pil_if_available(self) -> None:
        import ferro_capture_state as state

        if not state.has_pillow():
            return
        from PIL import Image

        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "in.png"
            dst = Path(tmp) / "out.png"
            Image.new("RGB", (200, 120), (30, 40, 50)).save(src)
            doc = state.ImageDocument.from_file(src)
            doc.add_annotation(state.ImageAnnotation(kind="rect", x1=0.1, y1=0.1, x2=0.5, y2=0.5))
            doc.add_annotation(state.ImageAnnotation(kind="blur", x1=0.5, y1=0.5, x2=0.9, y2=0.9))
            doc.set_crop((0.05, 0.05, 0.95, 0.95))
            doc.drop_shadow = True
            saved = doc.export(dst, image_format="PNG")
            self.assertTrue(saved.exists())
            self.assertGreater(saved.stat().st_size, 0)


class LinuxCliAndMcpTests(unittest.TestCase):
    def _make_cli(self, tmp: str) -> object:
        import ferro_capture_cli as cli

        root = Path(tmp)
        state_dir = root / "state"
        vault_dir = root / "vault"
        vault_dir.mkdir(parents=True, exist_ok=True)
        caps = host.LinuxCaptureCapabilities(
            session_type="x11",
            has_xdg_portal=False,
            has_grim=False,
            has_slurp=False,
            has_wf_recorder=False,
            has_tesseract=False,
            has_secret_tool=False,
            has_zbarimg=False,
            has_import=True,
            has_ffmpeg=True,
            has_xclip=True,
            display_env=":0",
        )

        def fake_run(argv: list[str], **kwargs: object) -> _FakeCompleted:
            if argv[0] == "import":
                Path(argv[-1]).write_bytes(b"\x89PNG\r\n\x1a\nshot")
                return _FakeCompleted(0)
            return _FakeCompleted(0)

        engine = host.WaylandCaptureEngine(caps=caps, runner=fake_run)
        return cli.LinuxCliDispatcher(state_dir=state_dir, vault_dir=vault_dir, engine=engine)

    def test_help_json_schema(self) -> None:
        import ferro_capture_cli as cli

        catalog = cli.build_help_json()
        self.assertEqual(catalog["schema_version"], 1)
        self.assertEqual(catalog["tool"], "ferro-capture")
        self.assertIn("commands", catalog)
        self.assertEqual(len(catalog["commands"]), 45)
        cmd_names = {c["command"] for c in catalog["commands"]}
        expected_45 = {
            "status", "permissions", "list-displays", "list-windows",
            "capture-region", "capture-window", "capture-display",
            "capture-wait-for-change", "capture-assert-visual", "capture-annotate",
            "record-start", "record-stop", "record-status", "replay-save", "replay-ask-ai",
            "scroll-stitch", "studio-export", "video-silence-trim", "video-reframe", "sop-generate",
            "vault-sessions", "vault-diff", "vault-semantic-search", "vault-dedupe", "vault-retention",
            "ai-build-pipeline",
            "ocr-extract", "qr-decode", "redact-scan-pii",
            "vault-search", "vault-get", "vault-tag", "vault-delete",
            "storage-list-providers", "storage-upload", "storage-queue-status", "storage-retry-dlq",
            "pipeline-list", "pipeline-run",
            "hotkeys-list", "hotkeys-set", "hotkeys-preset",
            "ai-analyze", "settings-get", "settings-set",
        }
        self.assertEqual(cmd_names, expected_45)

    def test_v04_features_fts5_dhash_diff_retention_events_and_watch(self) -> None:
        import ferro_capture_state as state
        import ferro_capture_v04 as v04

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            state_dir = root / "state"
            vault_dir = root / "vault"
            watch_dir = root / "inbox"
            vault_dir.mkdir(parents=True)
            watch_dir.mkdir(parents=True)

            # Event bus PII scrubbing & schema_version
            bus = v04.CaptureEventBus(state_dir / "events.jsonl")
            evt = bus.emit("capture.created", {"note": "token=sk-abcdefghijklmnopqrstuvwxyz123456"})
            self.assertEqual(evt["schema_version"], 1)
            events = bus.read_recent()
            self.assertEqual(len(events), 1)
            self.assertNotIn("sk-abcdefghijklmnopqrstuvwxyz123456", json.dumps(events[0]))

            # Watch folder auto-ingest + dedupe
            vault = state.LocalVaultStore(state_dir=state_dir, vault_dir=vault_dir)
            sample = watch_dir / "incoming.png"
            sample.write_bytes(b"\x89PNG\r\n\x1a\nwatchdata")
            ingested = v04.scan_watch_folder_once(watch_dir, vault, bus)
            self.assertEqual(len(ingested), 1)
            ingested_again = v04.scan_watch_folder_once(watch_dir, vault, bus)
            self.assertEqual(len(ingested_again), 0)

            # SQLite FTS5 semantic search
            idx = v04.VaultIndexFts5(state_dir / "vault_fts.sqlite")
            e1 = vault.add_file(sample, kind="image", app_name="Terminal", ocr_text="oauth login error fatal")
            idx.index_entry(e1, window_title="Settings — OAuth")
            hits = idx.search("oauth error")
            self.assertEqual(len(hits), 1)
            self.assertEqual(hits[0]["id"], e1.id)

            # Retention planner (dry-run default, protects tagged entries)
            vault.add_tags(e1.id, ["pinned"])
            old_file = vault_dir / "old.png"
            old_file.write_bytes(b"\x89PNG\r\n\x1a\nold")
            e_old = vault.add_file(old_file, kind="image", app_name="Browser")
            entries = vault.list_entries()
            entries_backdated = []
            for e in entries:
                if e.id == e_old.id:
                    e.created_at_iso = "2020-01-01T00:00:00+00:00"
                entries_backdated.append(e)
            policy = v04.RetentionPolicy(max_age_days=30, protect_pinned_and_tagged=True, uploaded_only=False)
            plan = v04.plan_vault_retention(entries_backdated, policy=policy)
            self.assertIn(e_old.id, plan["delete_ids"])
            self.assertIn(e1.id, plan["protected_ids"])

            # SOP / PR / Bug document generator scrubs PII
            doc = v04.generate_workflow_document(
                fmt="bug",
                app_name="FerroCapture",
                notes="Crash with sk-abcdefghijklmnopqrstuvwxyz123456 on login",
            )
            self.assertNotIn("sk-abcdefghijklmnopqrstuvwxyz123456", doc["markdown"])
            self.assertIn("## ", doc["markdown"])

            # Replay Ask AI offline scrubs PII
            rp = v04.analyze_replay_ai(
                text="ERROR panic: nil token=sk-abcdefghijklmnopqrstuvwxyz123456",
                prompt="Why did it fail?",
                offline_only=True,
            )
            self.assertTrue(rp["used_offline_fallback"])
            self.assertNotIn("sk-abcdefghijklmnopqrstuvwxyz123456", rp["summary"])
            self.assertGreaterEqual(len(rp["error_lines"]), 1)

            # Wait-for-change polling helper
            frames = [b"AAAA", b"AAAA", b"BBBB"]
            call_idx = {"n": 0}

            def _fake_capture(out: Path) -> Path:
                i = min(call_idx["n"], len(frames) - 1)
                call_idx["n"] += 1
                out.write_bytes(frames[i])
                return out

            changed = v04.wait_for_display_change(_fake_capture, work_dir=root / "wfc", threshold_percent=0.1, timeout_sec=2.0, interval_sec=0.01)
            self.assertTrue(changed["changed"])

            # Pillow-backed dHash, pixel-diff, and annotate
            if state.has_pillow():
                from PIL import Image, ImageDraw

                im_a = root / "a.png"
                im_b = root / "b.png"
                im_c = root / "c.png"
                im_heat = root / "heat.png"
                im_ann = root / "ann.png"

                base = Image.new("RGB", (64, 64), (20, 30, 40))
                d = ImageDraw.Draw(base)
                d.rectangle([8, 8, 56, 32], fill=(220, 38, 38))
                base.save(im_a)
                base.save(im_b)

                diff_im = base.copy()
                ImageDraw.Draw(diff_im).rectangle([0, 0, 63, 63], fill=(250, 250, 250))
                diff_im.save(im_c)

                h_a = v04.compute_dhash(im_a)
                h_b = v04.compute_dhash(im_b)
                self.assertEqual(v04.hamming_distance(h_a, h_b), 0)

                ea = vault.add_file(im_a, kind="image")
                eb = vault.add_file(im_b, kind="image")
                idx.index_entry(ea, image_path=im_a)
                idx.index_entry(eb, image_path=im_b)
                clusters = idx.find_near_duplicates(max_distance=4)
                self.assertGreaterEqual(len(clusters), 1)

                diff_same = v04.compare_images_pixel_diff(im_a, im_b, max_diff_percent=0.5)
                self.assertTrue(diff_same["passed"])
                self.assertEqual(diff_same["diff_percent"], 0.0)

                diff_big = v04.compare_images_pixel_diff(im_a, im_c, max_diff_percent=1.0, heatmap_path=im_heat)
                self.assertFalse(diff_big["passed"])
                self.assertTrue(im_heat.exists())

                ann_out = v04.annotate_image_file(
                    im_a,
                    im_ann,
                    annotations=[{"kind": "rect", "x1": 0.1, "y1": 0.1, "x2": 0.8, "y2": 0.8, "color": "#dc2626"}],
                    drop_shadow=True,
                )
                self.assertTrue(ann_out.exists())

            # New AppSettings fields roundtrip
            s_store = state.AppSettingsStore(state_dir / "settings.json")
            s = s_store.load()
            s.clipboard_format_preset = "markdown_image"
            s.watch_folders = [str(watch_dir)]
            s.retention_max_age_days = 45
            s.retention_protect_tagged = True
            s_store.save(s)
            s2 = s_store.load()
            self.assertEqual(s2.clipboard_format_preset, "markdown_image")
            self.assertEqual(s2.watch_folders, [str(watch_dir)])
            self.assertEqual(s2.retention_max_age_days, 45)

    def test_pr_b_new_cli_verbs_and_settings_persistence(self) -> None:
        import ferro_capture_state as state

        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)

            # settings-get / settings-set
            sg = dispatcher.dispatch("settings-get", {})  # type: ignore[attr-defined]
            self.assertTrue(sg["ok"])
            self.assertEqual(sg["data"]["quick_shelf_auto_dismiss_seconds"], 6)

            ss = dispatcher.dispatch("settings-set", {"key": "quick_shelf_auto_dismiss_seconds", "value": "15"})  # type: ignore[attr-defined]
            self.assertTrue(ss["ok"])
            self.assertEqual(ss["data"]["quick_shelf_auto_dismiss_seconds"], 15)

            ss_clamp = dispatcher.dispatch("settings-set", {"key": "quickShelfAutoDismissSeconds", "value": "999"})  # type: ignore[attr-defined]
            self.assertTrue(ss_clamp["ok"])
            self.assertEqual(ss_clamp["data"]["quick_shelf_auto_dismiss_seconds"], 6)

            ss_split = dispatcher.dispatch("settings-set", {"key": "open_video_in_editor_after_recording", "value": "false"})  # type: ignore[attr-defined]
            self.assertTrue(ss_split["ok"])
            self.assertFalse(ss_split["data"]["open_video_in_editor_after_recording"])
            self.assertTrue(ss_split["data"]["open_in_editor_after_capture"])

            # video-reframe geometry
            vr = dispatcher.dispatch("video-reframe", {"width": "1920", "height": "1080", "aspect": "9:16"})  # type: ignore[attr-defined]
            self.assertTrue(vr["ok"])
            self.assertLess(vr["data"]["crop"]["width"], 1920)
            self.assertEqual(vr["data"]["crop"]["height"], 1080)

            # ai-build-pipeline
            abp = dispatcher.dispatch("ai-build-pipeline", {"prompt": "capture window redact secrets ocr"})  # type: ignore[attr-defined]
            self.assertTrue(abp["ok"])
            self.assertIn("capture_window", abp["data"]["steps"])
            self.assertIn("redact_pii", abp["data"]["steps"])

            # replay-save clean error when no active buffer
            rp = dispatcher.dispatch("replay-save", {})  # type: ignore[attr-defined]
            self.assertFalse(rp["ok"])
            self.assertEqual(rp["error"]["code"], "NO_REPLAY_BUFFER")

            # vault-sessions & vault-diff
            c1 = dispatcher.dispatch("capture-display", {})  # type: ignore[attr-defined]
            c2 = dispatcher.dispatch("capture-display", {})  # type: ignore[attr-defined]
            vs = dispatcher.dispatch("vault-sessions", {})  # type: ignore[attr-defined]
            self.assertTrue(vs["ok"])
            self.assertGreaterEqual(len(vs["data"]["sessions"]), 1)
            vd = dispatcher.dispatch("vault-diff", {"left": c1["data"]["id"], "right": c2["data"]["id"]})  # type: ignore[attr-defined]
            self.assertTrue(vd["ok"])
            self.assertIn("byte_delta", vd["data"])

            # default-editor-status remains callable on Linux
            de = dispatcher.dispatch("default-editor-status", {})  # type: ignore[attr-defined]
            self.assertTrue(de["ok"])

            # scroll-stitch when Pillow available
            if state.has_pillow():
                from PIL import Image

                p1 = Path(tmp) / "s1.png"
                p2 = Path(tmp) / "s2.png"
                out = Path(tmp) / "stitched.png"
                Image.new("RGB", (80, 40), (10, 20, 30)).save(p1)
                Image.new("RGB", (80, 40), (40, 50, 60)).save(p2)
                st = dispatcher.dispatch("scroll-stitch", {"paths": f"{p1},{p2}", "out": str(out), "direction": "vertical"})  # type: ignore[attr-defined]
                self.assertTrue(st["ok"])
                self.assertTrue(out.exists())
                self.assertEqual(st["data"]["width"], 80)

    def test_cli_status_capture_redact_and_policy_gates(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)
            res = dispatcher.dispatch("status", {})  # type: ignore[attr-defined]
            self.assertTrue(res["ok"])
            self.assertEqual(res["schema_version"], 1)

            cap = dispatcher.dispatch("capture-display", {})  # type: ignore[attr-defined]
            self.assertTrue(cap["ok"])
            entry_id = cap["data"]["id"]
            self.assertTrue(Path(cap["data"]["file_path"]).exists())

            # Policy gate blocks upload by default
            blocked = dispatcher.dispatch("storage-upload", {"id": entry_id, "provider": "local"})  # type: ignore[attr-defined]
            self.assertFalse(blocked["ok"])
            self.assertEqual(blocked["error"]["code"], "POLICY_UPLOAD_DISABLED")

            # Explicit override allows upload to local
            allowed = dispatcher.dispatch(  # type: ignore[attr-defined]
                "storage-upload",
                {"id": entry_id, "provider": "local"},
                allow_upload=True,
            )
            self.assertTrue(allowed["ok"])

            # PII redaction
            redacted = dispatcher.dispatch(  # type: ignore[attr-defined]
                "redact-scan-pii",
                {"text": "secret=sk-1234567890abcdef123456"},
            )
            self.assertTrue(redacted["ok"])
            self.assertGreaterEqual(redacted["data"]["finding_count"], 1)

            # Policy gate blocks mic/camera unless allowed
            av_blocked = dispatcher.dispatch("record-start", {"mic": "true"})  # type: ignore[attr-defined]
            self.assertFalse(av_blocked["ok"])
            self.assertEqual(av_blocked["error"]["code"], "POLICY_AV_DISABLED")

    def test_mcp_stdio_initialize_list_and_call(self) -> None:
        import ferro_capture_cli as cli

        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)
            server = cli.LinuxMcpServer(dispatcher)  # type: ignore[arg-type]

            init_resp = json.loads(server.handle_line(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize"})) or "{}")
            self.assertEqual(init_resp["result"]["serverInfo"]["name"], "ferro-capture")

            list_resp = json.loads(server.handle_line(json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})) or "{}")
            tools = list_resp["result"]["tools"]
            self.assertEqual(len(tools), 45)
            tool_names = {t["name"] for t in tools}
            for required_tool in (
                "capture_status", "capture_display", "storage_upload",
                "settings_get", "settings_set", "scroll_stitch",
                "video_reframe", "video_silence_trim", "replay_save",
                "capture_wait_for_change", "capture_assert_visual", "capture_annotate",
                "vault_semantic_search", "vault_dedupe", "vault_retention",
                "replay_ask_ai", "sop_generate",
            ):
                self.assertIn(required_tool, tool_names)

            call_ok = json.loads(
                server.handle_line(
                    json.dumps({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "capture_status", "arguments": {}}})
                )
                or "{}"
            )
            self.assertFalse(call_ok["result"]["isError"])

            call_denied = json.loads(
                server.handle_line(
                    json.dumps(
                        {
                            "jsonrpc": "2.0",
                            "id": 4,
                            "method": "tools/call",
                            "params": {"name": "storage_upload", "arguments": {"id": "x", "provider": "local"}},
                        }
                    )
                )
                or "{}"
            )
            self.assertTrue(call_denied["result"]["isError"])
            payload = json.loads(call_denied["result"]["content"][0]["text"])
            self.assertEqual(payload["error"]["code"], "POLICY_UPLOAD_DISABLED")

            # Notification returns None
            self.assertIsNone(server.handle_line(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"})))

    def test_launcher_path_points_at_the_single_file_runtime(self) -> None:
        import ferro_capture_gtk4 as gtk_host

        with tempfile.TemporaryDirectory() as tmp:
            runtime = Path(tmp).resolve() / "ferro-capture-linux-x86_64"
            runtime.write_bytes(b"archive")
            with mock.patch.object(Path, "home", return_value=Path(tmp)), mock.patch.object(
                gtk_host, "__file__", str(runtime / "ferro_capture_gtk4.py")
            ):
                self.assertEqual(gtk_host.launcher_exec_path(), str(runtime))

    def _fake_front(self, folder: str, script: str) -> Path:
        program = Path(folder) / "front"
        program.write_text(f"#!/bin/sh\n{script}\n", encoding="utf-8")
        program.chmod(0o755)
        return program

    def _main(self, argv: list[str], program: Path) -> tuple[int, str]:
        import ferro_capture_cli as cli

        out = io.StringIO()
        with mock.patch("sys.stdout", out):
            code = cli.main(argv, program)
        return code, out.getvalue()

    def test_main_runs_nothing_without_a_readable_front_end(self) -> None:
        with tempfile.TemporaryDirectory() as tmp, mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": tmp}):
            code, out = self._main(["status"], Path(tmp) / "missing")
            self.assertEqual((code, json.loads(out)["error"]["code"]), (1, "RUNTIME_MISSING"))
            for reply in ("", "garbage", "null", "{}", '{"command":"status","arguments":{"a":1}}', '{"reply":"x"}'):
                code, out = self._main(["status"], self._fake_front(tmp, f"printf '%s' '{reply}'"))
                self.assertEqual((code, json.loads(out)["error"]["code"]), (1, "INVALID_CHECKED_COMMAND"))

    def test_main_prints_replies_audits_refusals_and_rechecks_policy(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self._main(["x"], self._fake_front(tmp, """echo '{"reply":"card","exit_code":0}'""")), (0, "card\n"))
            refused = json.dumps({"reply": "no", "exit_code": 1, "state_dir": tmp, "refused_command": "storage-upload", "refused_target": "box"})
            self.assertEqual(self._main(["x"], self._fake_front(tmp, f"echo '{refused}'")), (1, "no\n"))
            self.assertIn("storage-upload", (Path(tmp) / "audit.jsonl").read_text(encoding="utf-8"))
            mic = json.dumps({"state_dir": tmp, "command": "record-start", "arguments": {"mic": "true"}})
            code, out = self._main(["x"], self._fake_front(tmp, f"echo '{mic}'"))
            self.assertEqual((code, json.loads(out)["error"]["code"]), (1, "POLICY_AV_DISABLED"))
            code, out = self._main(["help", "--json"], self._fake_front(tmp, """echo '{"command":"help","arguments":{}}'"""))
            self.assertEqual((code, json.loads(out)["schema_version"]), (0, 1))

    def test_checked_relay_lines(self) -> None:
        import ferro_capture_cli as cli

        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)
            server = cli.LinuxMcpServer(dispatcher)  # type: ignore[arg-type]
            self.assertEqual(server.handle_checked_line('={"id":1}'), '{"id":1}')
            self.assertEqual(server.handle_checked_line('!storage-upload\tbox\t{"id":3}'), '{"id":3}')
            self.assertIn("denied", (Path(tmp) / "state" / "audit.jsonl").read_text(encoding="utf-8"))
            self.assertIn("-32603", server.handle_checked_line("!broken") or "")

    def test_arguments_linux_would_ignore_are_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)
            for cmd, args in (("record-start", {"window_id": "4"}), ("record-start", {"camera": "true"}), ("vault-dedupe", {"apply": "true"}), ("capture-display", {"region": "1,2,3,4"})):
                res = dispatcher.dispatch(cmd, args, allow_av=True)  # type: ignore[attr-defined]
                self.assertEqual(res["error"]["code"], "UNSUPPORTED_ARGUMENT", cmd)

    def test_retention_keeps_captures_that_were_not_uploaded(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dispatcher = self._make_cli(tmp)
            vault = dispatcher.vault  # type: ignore[attr-defined]
            ids = {}
            for name in ("uploaded", "failed", "never"):
                file = vault.vault_dir / f"{name}.png"
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(name.encode())
                ids[name] = vault.add_file(file, kind="image").id
            vault.set_remote_link(ids["uploaded"], "box", "https://example.com/a")
            vault.set_remote_link(ids["failed"], "box", None)
            entries = vault.list_entries()
            for entry in entries:
                entry.created_at_iso = "2020-01-01T00:00:00+00:00"
            vault._save_unlocked(entries)
            run = lambda **args: dispatcher.dispatch("vault-retention", args)["data"]  # type: ignore[attr-defined]  # noqa: E731
            preview = run()
            self.assertEqual((preview["dry_run"], preview["delete_ids"]), (True, [ids["uploaded"]]))
            self.assertEqual(len(run(max_total_bytes="0")["delete_ids"]), 1)

            def trash(command: list[str], **_: object) -> subprocess.CompletedProcess[str]:
                Path(command[-1]).unlink()
                return subprocess.CompletedProcess(command, 0)

            with mock.patch("shutil.which", return_value="gio"), mock.patch("subprocess.run", side_effect=trash):
                self.assertEqual(run(apply="true")["deleted_count"], 1)
                self.assertEqual(run(apply="true", uploaded_only="false")["deleted_count"], 2)

    def test_policy_file_must_say_true_exactly(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "mcp-policy.json"
            path.write_text('{"allow_upload":"false","allowAv":"false","auto_redact_pii":"false"}', encoding="utf-8")
            policy = state.McpPolicyStore(path).load()
            self.assertEqual((policy.allow_upload, policy.allow_av, policy.auto_redact_pii), (False, False, True))

    def test_typed_recording_outlives_the_command_and_stop_waits_for_the_file(self) -> None:
        recorder = """
import signal, sys, time
def finish(*_):
    time.sleep(0.4)
    open(sys.argv[1], "w").write("done")
    sys.exit(0)
signal.signal(signal.SIGINT, finish)
open(sys.argv[1] + ".ready", "w").close()
for _ in range(100):
    print("frame", file=sys.stderr, flush=True)
    time.sleep(0.05)
"""
        starter = """
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import ferro_capture_gtk4 as host
folder, program = Path(sys.argv[2]), Path(sys.argv[3])
engine = host.WaylandCaptureEngine(pid_file=folder / "recording.json")
engine._caps = type("Caps", (), {"preferred_video_backend": host.LinuxCaptureBackendKind.X11_FFMPEG, "has_xdg_portal": False})()
engine.plan_video_recording = lambda output_path, **_: (sys.executable, str(program), str(output_path))
engine.start_video_recording(folder / "clip.mp4")
"""
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "recorder.py").write_text(recorder, encoding="utf-8")
            here = str(Path(host.__file__).resolve().parent)
            subprocess.run([sys.executable, "-B", "-c", starter, here, tmp, str(folder / "recorder.py")], check=True)
            for _ in range(60):
                if (folder / "clip.mp4.ready").exists():
                    break
                time.sleep(0.05)
            time.sleep(0.3)
            engine = host.WaylandCaptureEngine(pid_file=folder / "recording.json")
            self.assertIsNotNone(engine.active_recording_pid)
            self.assertIsNotNone(engine.stop_video_recording())
            self.assertEqual((folder / "clip.mp4").read_text(encoding="utf-8"), "done")


if __name__ == "__main__":
    unittest.main()
