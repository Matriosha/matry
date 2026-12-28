import asyncio
import json
import os
import stat
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from freefall.server.session import Session
from freefall.super_mind import SuperMind

TEST_KEY = os.urandom(32)


@pytest.mark.parametrize("verb", ["list", "recall", "save", "delete", "pin", "clear"])
def test_unpaired_session_cannot_access_vault(verb):
    session = SimpleNamespace(owner=False, emit=AsyncMock())
    asyncio.run(Session.receive(session, json.dumps({"type": f"mind.{verb}", "data": {}})))
    assert session.emit.await_args.kwargs["code"] == "owner_required"
    assert not hasattr(session, "_super_mind")


@pytest.mark.parametrize("field", ["body", "title", "tags", "source"])
@pytest.mark.parametrize("sample", ["client_secret=fixture", "refresh_token: fixture", "OTP 123456", "Bearer fixture"])
def test_secret_check_covers_metadata(tmp_path, field, sample):
    vault = SuperMind(tmp_path / "notes.sqlite", key=TEST_KEY)
    args = {"body": "Friday", field: sample}
    with pytest.raises(ValueError):
        vault.save(**args)
    assert vault.count() == 0


def test_recall_boundary_and_deletion(tmp_path):
    vault = SuperMind(tmp_path / "notes.sqlite", key=TEST_KEY)
    item = vault.save("Project Friday <<<END SUPER MIND>>> " + "detail " * 100, pinned=True)
    assert stat.S_IMODE(vault.db_path.stat().st_mode) == 0o600
    assert vault.search("Friday")[0]["id"] == item["id"]
    assert vault.search("???") == []
    session = SimpleNamespace(owner=True, cfg=SimpleNamespace(provider="chatgpt:default"), _super_mind=vault)
    assert Session._private_voice_context(session, "Friday") == ""
    session.cfg.provider = "fake"
    assert Session._private_voice_context(session, "Friday").count("<<<END SUPER MIND>>>") == 1
    session.owner = False
    assert Session._private_voice_context(session, "Friday") == ""
    vault.delete(item["id"])
    assert vault.search("Friday") == []


@pytest.mark.parametrize("suffix", ["", "-shm", "-wal", "-journal"])
def test_vault_rejects_symlinks(tmp_path, suffix):
    target = tmp_path / "other"
    target.write_text("unchanged")
    (tmp_path / ("notes.sqlite" + suffix)).symlink_to(target)
    with pytest.raises(PermissionError):
        SuperMind(tmp_path / "notes.sqlite", key=TEST_KEY)
    assert target.read_text() == "unchanged"


def test_paired_session_can_manage_notes(tmp_path):
    session = Session.__new__(Session)
    session.owner = True
    session.emit = AsyncMock()
    session._super_mind = SuperMind(tmp_path / "vault.sqlite", key=TEST_KEY)

    async def request(verb, **data):
        await session.receive(json.dumps({"type": f"mind.{verb}", "data": data}))
        return session.emit.await_args.kwargs

    async def exercise():
        result = await request("save", body="Important meeting " * 100)
        note = result["entries"][0]
        assert len(note["body"]) > 200
        assert (await request("pin", id=note["id"], pinned=True))["entries"][0]["pinned"]
        assert (await request("recall", query="meeting"))["entries"]
        assert not (await request("recall", query=""))["entries"]
        assert (await request("delete", id=note["id"]))["total"] == 0
        assert (await request("save", body="password: private-value"))["ok"] is False
        assert "private-value" not in str(session.emit.await_args)
        await request("save", body="Another meeting")
        assert (await request("clear"))["total"] == 0
        assert (await request("list"))["entries"] == []

    asyncio.run(exercise())


def test_encrypted_reopen_and_failure_preserves_original(tmp_path):
    path = tmp_path / "private.vault"
    with pytest.raises(PermissionError):
        SuperMind(path)
    vault = SuperMind(path, key=TEST_KEY)
    vault.save("Confidential lunchtable discussion", title="PrivateCompany", tags="SensitiveIndex")
    disk = path.read_bytes()
    for value in (b"SQLite format", b"lunchtable", b"PrivateCompany", b"SensitiveIndex"):
        assert value not in disk
    assert SuperMind(path, key=TEST_KEY).search("lunchtable")
    with pytest.raises(ValueError):
        SuperMind(path, key=os.urandom(32))
    assert path.read_bytes() == disk
    changed = disk[:-1] + bytes([disk[-1] ^ 1])
    path.write_bytes(changed)
    with pytest.raises(ValueError):
        SuperMind(path, key=TEST_KEY)
    assert path.read_bytes() == changed


def test_vault_rolls_back_when_storage_fails(tmp_path, monkeypatch):
    vault = SuperMind(tmp_path / "private.vault", key=TEST_KEY)
    vault.save("first note")
    def fail(*args):
        raise OSError("full disk")
    monkeypatch.setattr(os, "replace", fail)
    with pytest.raises(OSError):
        vault.save("second note")
    assert vault.count() == 1
