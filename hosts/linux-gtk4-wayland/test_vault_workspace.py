from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import json
from dataclasses import replace
from datetime import datetime, timezone, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import ferro_capture_cli as cli
import ferro_capture_state as state


class VaultWorkspaceTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.files = self.root / "vault"
        self.files.mkdir()
        self.runtime = cli.LinuxCliDispatcher(state_dir=self.root, vault_dir=self.files)
        self.store = self.runtime.vault
        self.shot = self.files / "screen.png"
        self.shot.write_bytes(b"sample")
        self.entry = self.store.add_file(self.shot, app_name="Browser", ocr_text="Payment timeout")
        self.other = self.store.add_file(self.files / "later.png", app_name="Terminal", ocr_text="unrelated output")

    def test_failed_trash_keeps_link_and_original(self) -> None:
        with patch("shutil.which", return_value="gio"), patch("subprocess.run") as run:
            run.return_value.returncode = 1
            with self.assertRaises(OSError):
                self.store.remove_entry(self.entry.id, delete_file=True)
        self.assertTrue(self.shot.is_file())
        self.assertEqual(self.store.get(self.entry.id), self.entry)

    def test_default_removal_is_catalog_only(self) -> None:
        with patch("shutil.which", return_value=None):
            self.assertTrue(self.store.remove_entry(self.entry.id))
        self.assertTrue(self.shot.exists())
        self.assertIsNone(self.store.get(self.entry.id))

    def test_tool_describes_shared_brief_and_optional_id(self) -> None:
        response = cli.LinuxMcpServer(self.runtime).handle_line(json.dumps({"id":1,"method":"tools/list"}))
        assert response is not None
        tools = json.loads(response)["result"]["tools"]
        get = next(tool for tool in tools if tool["name"] == "vault_get")
        self.assertIn("brief", get["description"])
        self.assertNotIn("required", get["inputSchema"]["properties"]["id"]["description"])

    def test_linked_file_is_not_an_owned_capture(self) -> None:
        path = self.root / "watch.png"
        path.write_bytes(b"original")
        linked = self.store.add_file(path)
        with patch("subprocess.run") as run:
            with self.assertRaises(PermissionError):
                self.store.remove_entry(linked.id, delete_file=True)
            run.assert_not_called()
        self.assertTrue(self.store.remove_entry(linked.id, delete_file=False))
        self.assertTrue(path.exists())

    def test_catalog_only_remove_does_not_resurface_stale_search_or_hash(self) -> None:
        self.runtime.dispatch("vault-semantic-search", {"query":"timeout"})
        self.assertTrue(self.runtime.fts.search("timeout"))
        self.store.remove_entry(self.entry.id, delete_file=False)
        self.assertEqual(self.store.sync_vault_dir(), 0)
        self.assertEqual(self.runtime.fts.search("timeout"), [])
        self.assertFalse(self.runtime.dispatch("vault-semantic-search", {"query":"timeout"})["data"]["hits"])

    def test_parallel_stores_merge_tags(self) -> None:
        def tag(number: int) -> None:
            state.LocalVaultStore(self.root, self.files).add_tags(self.entry.id, [str(number)])
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(tag, range(10)))
        updated = self.store.get(self.entry.id)
        self.assertIsNotNone(updated)
        assert updated is not None
        self.assertEqual(set(updated.tags), {str(i) for i in range(10)})

    def test_explicit_selection_and_reviewed_brief(self) -> None:
        self.assertEqual(state.match_evidence(self.entry, "timeout"), "Screen text · Payment timeout")
        self.assertEqual(state.match_evidence(self.entry, "browser"), "App · Browser")
        with patch.object(state, "scan_pii", return_value=state.PiiScanResult("[masked]", 1, ("test",))) as scanner:
            self.assertIn("[masked]", state.vault_brief([self.entry]).markdown)
            scanner.assert_called()
        result = state.vault_brief([self.entry])
        self.assertIn("Payment timeout", result.markdown)
        self.assertNotIn(self.shot.as_posix(), result.markdown)
        self.assertNotIn("unrelated", result.markdown)
        self.assertTrue(state.vault_brief([replace(self.entry, ocr_text="x"*20000)]).isTruncated)
        with self.assertRaises(ValueError):
            state.vault_brief([])
        with self.assertRaises(ValueError):
            state.vault_brief([self.entry, self.entry])

    def test_app_sessions_end_at_time_gaps_and_manual_groups_can_span_apps(self) -> None:
        a = replace(self.entry, created_at_iso="2026-01-01T10:00:00Z")
        b = replace(a, id="b", created_at_iso="2026-01-01T10:01:00Z")
        c = replace(a, id="c", created_at_iso="2026-01-03T10:00:00Z")
        self.assertEqual(len(state.group_vault_sessions([c,b,a])), 2)
        current = self.store.update_details(self.entry, title="Checkout", session="Billing", notes="regression", kept=True)
        other = self.store.update_details(self.other, session="Billing")
        self.assertEqual(len(state.group_vault_sessions([current, other])), 1)
        self.assertEqual(self.store.search("Checkout"), [current])
        self.assertEqual(self.store.search("regression"), [current])
        self.assertEqual(self.store.search(media_type="kept"), [current])
        with self.assertRaises(ValueError):
            self.store.update_details(self.entry, title="stale")

    def test_mcp_checks_current_grant_and_returns_only_reviewed_text(self) -> None:
        def call(name:str, payload:str = "{}") -> str:
            server = cli.LinuxMcpServer(self.runtime)
            response = server.handle_line(json.dumps({"id":1,"method":"tools/call","params":{"name":name,"arguments":json.loads(payload)}}))
            assert response is not None
            return str(json.loads(response)["result"]["content"][0]["text"])
        self.assertFalse(json.loads(call("vault_search"))["ok"])
        self.store.grant([self.entry])
        status = json.loads(call("capture_status",'{"scope":"vault"}'))["data"]
        self.assertEqual(status["access"], "selection")
        self.assertEqual(status["sourceCount"], 1)
        self.assertNotIn(str(self.root), call("vault_search"))
        self.assertNotIn("unrelated", call("vault_search"))
        self.assertFalse(json.loads(call("vault_get", json.dumps({"id":self.other.id})))["ok"])
        refs = json.dumps({"sources":[{"id":self.entry.id,"revision":self.entry.revision}]})
        self.assertEqual(json.loads(call("vault_get",refs))["data"]["markdown"], state.vault_brief([self.entry]).markdown)
        self.assertIn("Payment timeout", call("ai_analyze",refs))
        self.assertFalse(json.loads(call("vault_delete", json.dumps({"id":self.entry.id})))["ok"])
        self.assertTrue(self.shot.exists())
        self.store.add_tags(self.entry.id, ["changed"])
        self.assertFalse(json.loads(call("vault_get",refs))["ok"])
        self.assertEqual(self.store.granted(), [])

    def test_checked_requests_carry_sources_as_text(self) -> None:
        """The shared relay (`cli/mcp.ferro`) checks each type and then passes every value as text."""
        self.store.grant([self.entry])
        server = cli.LinuxMcpServer(self.runtime)

        def call(name: str, arguments: dict[str, str]) -> str:
            line = json.dumps({"id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}})
            return str(json.loads(server.handle_checked_line(line) or "")["result"]["content"][0]["text"])

        refs = json.dumps([{"id": self.entry.id, "revision": self.entry.revision}])
        self.assertEqual(json.loads(call("vault_get", {"sources": refs}))["data"]["markdown"], state.vault_brief([self.entry]).markdown)
        tag = call("vault_tag", {"id": self.entry.id, "revision": "1", "tags": "a", "propose": "true"})
        self.assertEqual(json.loads(tag)["error"]["code"], "REVIEW_REQUIRED")

    def test_expiry_revoke_and_invalid_source(self) -> None:
        self.store.grant([self.entry], now=datetime.now(timezone.utc)-timedelta(hours=1))
        self.assertEqual(self.store.granted(), [])
        self.store.grant([self.entry])
        self.assertEqual(self.store.granted(), [self.entry])
        self.store.revoke()
        self.assertEqual(self.store.granted(), [])
        with self.assertRaises(ValueError):
            self.store.grant([self.entry,self.entry])

    def test_unreviewed_text_is_invisible_to_mcp_search_and_diff(self) -> None:
        long = self.store.update_details(self.entry, text="x" * 4000 + "\nprivate appendix")
        self.store.grant([long, self.other])
        self.assertNotIn("appendix", state.vault_brief([long]).markdown)
        found = self.runtime.dispatch("vault-search", {"query": "appendix"}, harness="MCP")
        self.assertEqual(found["data"]["count"], 0)
        diff = self.runtime.dispatch("vault-diff", {"left": long.id, "right": self.other.id}, harness="MCP")
        self.assertNotIn("appendix", str(diff))

    def test_stale_confirmation_does_not_remove_changed_capture(self) -> None:
        self.store.update_details(self.entry, kept=True)
        with self.assertRaises(ValueError):
            self.store.remove_entry(self.entry.id, delete_file=False, revision=self.entry.revision)
        self.assertIsNotNone(self.store.get(self.entry.id))

    def test_search_reconciles_legacy_index_and_custom_titles(self) -> None:
        self.runtime.fts.index_entry(replace(self.entry, id="orphan", ocr_text="retired"))
        self.store.update_details(self.entry, title="Receipts", notes="regression")
        def search(query: str) -> int:
            result = self.runtime.dispatch("vault-semantic-search", {"query": query})
            return int(result["data"]["count"])
        self.assertEqual(search("retired"), 0)
        self.assertEqual(search("Receipts"), 1)
        self.assertEqual(search("regression"), 1)

    def test_capture_output_does_not_collide_when_the_clock_is_frozen(self) -> None:
        with patch.object(cli, "datetime") as frozen:
            frozen.now.return_value = datetime(2026, 1, 1, tzinfo=timezone.utc)
            paths = {self.runtime._new_capture_path("display", "png") for _ in range(5)}
        self.assertEqual(len(paths), 5)

    def test_capture_registration_after_directory_sync_merges_the_same_file(self) -> None:
        path = self.files / "fresh.png"
        path.write_bytes(b"new")
        self.assertEqual(self.store.sync_vault_dir(), 1)
        registered = self.store.add_file(path, app_name="Display", ocr_text="Recent")
        self.assertEqual(self.store.search("fresh.png"), [registered])
        self.assertIn(registered, self.store.search("Recent"))

    def test_corrupt_catalog_must_survive_registration(self) -> None:
        damaged = '[{"id":"incomplete"}]'
        self.store.index_path.write_text(damaged, encoding="utf-8")
        with self.assertRaises(ValueError):
            self.store.add_file(self.shot)
        self.assertEqual(self.store.index_path.read_text(encoding="utf-8"), damaged)

    def test_replaced_file_is_never_trashed_using_an_old_link(self) -> None:
        self.shot.write_bytes(b"new content")
        with patch("shutil.which", return_value="gio"), patch("subprocess.run") as run:
            with self.assertRaises(PermissionError):
                self.store.remove_entry(self.entry.id, delete_file=True)
            run.assert_not_called()
        self.assertEqual(self.shot.read_bytes(), b"new content")

    def test_cleanup_leaves_linked_files_out_of_the_plan(self) -> None:
        with TemporaryDirectory() as elsewhere:
            linked = Path(elsewhere) / "linked.png"
            linked.write_bytes(b"linked")
            entry = self.store.add_file(linked, kind="image")
            plan = cli.v04.plan_vault_retention(
                self.store.list_entries(), cli.v04.RetentionPolicy(max_age_days=0, max_total_bytes=0, uploaded_only=False),
                datetime.now(timezone.utc) + timedelta(days=1), vault_dir=self.store.vault_dir)
            self.assertNotIn(entry.id, plan["delete_ids"])
            self.assertIn(entry.id, plan["protected_ids"])
            self.assertIn(self.entry.id, plan["delete_ids"])

    def test_cleanup_aborts_for_changed_capture(self) -> None:
        import ferro_capture_v04 as v04
        plan = v04.plan_vault_retention([self.entry], v04.RetentionPolicy(max_age_days=0, uploaded_only=False),
                                        datetime.now(timezone.utc) + timedelta(days=1))
        self.store.add_tags(self.entry.id, ["important"])
        with patch("shutil.which", return_value="gio"), patch("subprocess.run") as run:
            with self.assertRaises(ValueError):
                v04.execute_vault_retention(plan, self.store, dry_run=False)
            run.assert_not_called()
        self.assertTrue(self.shot.exists())

    def test_private_catalog_and_grant_permissions(self) -> None:
        self.store.grant([self.entry])
        self.assertEqual(self.store.index_path.stat().st_mode & 0o077, 0)
        self.assertEqual((self.root / "vault-grant.json").stat().st_mode & 0o077, 0)

    def test_repeated_semantic_search_skips_hashing_unchanged_files(self) -> None:
        with patch.object(cli.v04, "compute_dhash", return_value="1234") as compute:
            for _ in range(2):
                self.assertTrue(self.runtime.dispatch("vault-semantic-search", {"query":"payment"})["ok"])
            self.assertEqual(compute.call_count, 1)
