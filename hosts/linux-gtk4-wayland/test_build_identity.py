"""A preview runs beside the normal program, so the two never share files or saved sign-ins."""

from __future__ import annotations

import os
import unittest
from unittest import mock

import ferro_capture_state as state
import storage_providers as providers

PREVIEW = "ai.helms.ferrocapture.preview.scan"


class BuildIdentityTests(unittest.TestCase):
    def _folders(self) -> tuple[str, str, str]:
        with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": "/config"}):
            return state.default_vault_dir().name, state.default_state_dir().name, providers.LibsecretSecretStore().service

    def test_normal_program_keeps_its_folders_and_secrets(self) -> None:
        self.assertEqual(self._folders(), ("FerroCapture", "ferro-capture", "ai.helms.ferro-capture.oauth"))

    def test_preview_gets_its_own_folders_and_secrets(self) -> None:
        with mock.patch.multiple(state, DATA_FOLDER=PREVIEW, IS_PREVIEW=True):
            self.assertEqual(state.default_vault_dir().name, PREVIEW)
            self.assertEqual(state.default_state_dir().name, PREVIEW)
        self.assertEqual(providers.secret_service(PREVIEW, True), f"{PREVIEW}.oauth")


if __name__ == "__main__":
    unittest.main()
