"""Shared project file policy. Also runs as an isolated static preview process."""

from pathlib import Path


def private_path(relative: Path) -> bool:
    for part in relative.parts:
        name = part.casefold()
        if name in {".git", ".aws", ".ssh", ".gnupg", ".freefall", ".codex", ".config", ".npmrc", ".netrc",
                    ".env", "id_rsa", "id_ed25519", "auth.json", "token.json", "tokens.json"}:
            return True
        if name.startswith(".env.") and name != ".env.example":
            return True
        if name.endswith((".p12", ".pfx", ".pem", ".key", ".p8", ".keychain-db", ".mobileprovision")):
            return True
        if name.endswith(".json") and any(marker in name for marker in (
            "credential", "client_secret", "client-secret", "service-account", "service_account", "serviceaccount",
        )):
            return True
    return False


def preview_file(root: Path, request_path: str) -> Path | None:
    from urllib.parse import unquote, urlsplit

    try:
        path = Path(unquote(urlsplit(request_path).path).lstrip("/"))
        if any(p.startswith(".") for p in path.parts) or private_path(path):
            return None
        candidate = root / path
        if candidate.is_dir():
            candidate /= "index.html"
        if candidate.resolve(strict=True) != candidate or not candidate.is_file() or candidate.stat().st_nlink != 1:
            return None
        if candidate.suffix.lower() not in {
            ".html", ".htm", ".css", ".js", ".mjs", ".json", ".webmanifest", ".wasm", ".ico", ".svg",
            ".png", ".jpg", ".jpeg", ".webp", ".gif", ".avif", ".woff", ".woff2", ".ttf", ".otf",
            ".mp3", ".wav", ".mp4", ".webm", ".glb", ".gltf", ".txt", ".csv", ".xml", ".pdf",
        }:
            return None
        return candidate
    except (OSError, RuntimeError, ValueError):
        return None


if __name__ == "__main__":
    import sys
    from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

    root = Path.cwd().resolve()
    port = int(sys.argv[1])

    class PreviewHandler(SimpleHTTPRequestHandler):
        def send_head(self):
            if self.headers.get("Host") != f"127.0.0.1:{port}":
                self.send_error(403)
                return None
            self.asset = preview_file(root, self.path)
            if self.asset is None:
                self.send_error(404)
                return None
            return super().send_head()

        def translate_path(self, path):
            return str(self.asset)

        def list_directory(self, path):
            self.send_error(403)
            return None

        def end_headers(self):
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            super().end_headers()

    with ThreadingHTTPServer(("127.0.0.1", port), PreviewHandler) as server:
        server.serve_forever()
