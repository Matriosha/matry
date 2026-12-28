"""Authenticated, atomic storage for a local SQLite database and its FTS index."""

from __future__ import annotations

import os
import sqlite3
import stat
import tempfile
from contextlib import closing, contextmanager
from pathlib import Path

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"MatryVault01"
MAX_BYTES = 128 * 1024 * 1024


def _open_private(path: Path, flags: int) -> int:
    fd = os.open(path, flags | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid():
        os.close(fd)
        raise PermissionError("Unsafe vault file")
    return fd


def _write_snapshot(path: Path, cipher: AESGCM, database: bytes) -> None:
    nonce = os.urandom(12)
    encoded = MAGIC + nonce + cipher.encrypt(nonce, database, MAGIC)
    if len(encoded) > MAX_BYTES:
        raise ValueError("Vault capacity exceeded")
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".mind-")
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(encoded)
            output.flush()
            os.fsync(output.fileno())
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


@contextmanager
def encrypted_connection(path: Path, key: bytes):
    """Serialize writers across app instances. Only authenticated snapshots reach SQLite."""
    import fcntl

    if not key or len(key) != 32:
        raise PermissionError("Unlock the Matry vault key in Keychain")
    cipher = AESGCM(key)
    lock = _open_private(Path(str(path) + ".lock"), os.O_CREAT | os.O_RDWR)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with closing(sqlite3.connect(":memory:")) as conn:
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA temp_store=MEMORY")
            conn.execute("PRAGMA secure_delete=ON")
            try:
                fd = _open_private(path, os.O_RDONLY)
            except FileNotFoundError:
                pass
            else:
                with os.fdopen(fd, "rb") as file:
                    data = file.read(MAX_BYTES + 1)
                if not data.startswith(MAGIC) or not len(MAGIC) + 28 < len(data) <= MAX_BYTES:
                    raise ValueError("Unrecognized vault format")
                try:
                    db = cipher.decrypt(data[len(MAGIC):len(MAGIC)+12], data[len(MAGIC)+12:], MAGIC)
                except InvalidTag:
                    raise ValueError("Could not authenticate vault") from None
                conn.deserialize(db)
            before = conn.execute("PRAGMA schema_version").fetchone()[0]
            with conn:
                yield conn
            if conn.total_changes or conn.execute("PRAGMA schema_version").fetchone()[0] != before:
                _write_snapshot(path, cipher, conn.serialize())
    finally:
        os.close(lock)
