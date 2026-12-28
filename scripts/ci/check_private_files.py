"""Reject local state even when force-added. Never print its path or contents."""

import re
import subprocess
import sys

PRIVATE = re.compile(
    rb"(?:^|/)(?:\.freefall|\.ssh|\.aws|\.gnupg|\.scratch|\.venv)(?:/|$)"
    rb"|(?:^|/)(?:\.env(?:\..*)?|client_secret.*\.json|credentials.*\.json|.*service[-_]account.*\.json"
    rb"|tokens?\.json|googleservice-info.*\.plist|google.*clientid\.local|brain\.json|memory\.json"
    rb"|id_(?:rsa|ed25519|ecdsa)|\.netrc|\.npmrc|\.pypirc)"
    rb"\Z|\.(?:sqlite3?|db)(?:-.*)?\Z|\.(?:key|pem|p12|p8|pfx|cer|mobileprovision|mobileconfig|vault|keychain(?:-db)?|har|dmg)\Z",
    re.IGNORECASE,
)


def blocked(path: bytes) -> bool:
    return path != b".env.example" and bool(PRIVATE.search(path))


if __name__ == "__main__":
    files = subprocess.check_output(["git", "ls-files", "--cached", "-z"]).split(b"\x00")
    if any(map(blocked, files)):
        sys.exit("Private files detected in the Git index. Review staged paths and remove local data before committing.")
