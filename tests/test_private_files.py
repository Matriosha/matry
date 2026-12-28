"""The source tree may contain placeholders but never local account data."""

import runpy
from pathlib import Path

import pytest

blocked = runpy.run_path(str(Path(__file__).parents[1] / "scripts/ci/check_private_files.py"))["blocked"]


@pytest.mark.parametrize("name", [
    b"app/GoogleClientID.local", b"app/GoogleMacClientID.local", b"config/GoogleService-Info.plist",
    b"client_secret_download.json", b"account/credentials.json", b"token.json", b"signing.p12",
    b"data/memory.json", b".freefall/profile", b"data/super_mind.vault", b"notes.sqlite-wal",
    b"notes.sqlite3-shm", b"notes.db", b"folder/.env.local", b"folder/.env.example", b"capture.har",
    b"dist/Matry.dmg", b"secret.keychain-db", b"test\nfolder/account.PEM",
])
def test_private_files_rejected(name):
    assert blocked(name)


@pytest.mark.parametrize("name", [b".env.example", b"app/Resources/Freefall-Info.plist", b"src/freefall/vault_storage.py"])
def test_source_files_allowed(name):
    assert not blocked(name)
