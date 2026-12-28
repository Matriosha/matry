#!/bin/sh
# Check both packaged files and printable strings from the native executable.
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
app="$1"
scanner="$root/.tools/bin/gitleaks"
[ -x "$scanner" ] || { echo 'Run make tools-gitleaks before packaging.' >&2; exit 1; }
if find "$app" -type f | grep -Eiq '/(\.env($|\.)|credentials.*\.json$|client_secret.*\.json$|tokens?\.json$|.*service[-_]account.*\.json$)|\.(p12|key|p8|pfx|mobileprovision)$'; then
    echo 'Blocked credential file in app bundle.' >&2
    exit 1
fi
"$scanner" dir --no-banner --redact "$app"
exec python3 - "$app/Contents/MacOS/Matry" "$scanner" <<'PY'
import subprocess
import sys

with subprocess.Popen(["/usr/bin/strings", "-a", sys.argv[1]], stdout=subprocess.PIPE) as strings:
    subprocess.run([sys.argv[2], "stdin", "--no-banner", "--redact"], stdin=strings.stdout, check=True)
    sys.exit(strings.wait())
PY
