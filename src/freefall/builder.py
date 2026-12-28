"""Developer tools for trusted Matry projects.

Not hardcoded to any single framework or language. Works like a real coding
agent across HTML/CSS/JS, React, Vue, Svelte, Next.js, Node/Express, Go,
Python (FastAPI/Flask/Django), Rust, Ruby, Java, etc.

Command filters are not OS isolation. Project code runs as the user.
Controls:
- All project files live strictly inside `~/Desktop/MatryProjects/<slug>/`.
- Every file path is validated against traversal (`..`), absolute paths,
  null bytes, and symlinks escaping the project root.
- Commands execute via `shell=False` (`shlex.split`) with an explicit allowlist
  of developer tools and a project working directory.
- Blocks `sudo`, `rm`, shell pipes/subshells (`|`, `&&`, `;`, `$()`, backticks),
  and arguments referencing sensitive system paths or escaping the project.
- Preview/backend servers bind to `127.0.0.1` and are tracked so Matry can
  always open, inspect, edit, or stop them cleanly.
"""

from __future__ import annotations

import asyncio
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import urllib.parse
from dataclasses import dataclass
from pathlib import Path
from typing import Awaitable, Callable

from .project_privacy import private_path
from .redact import redact

WORKSPACE_ROOT = Path.home() / "Desktop" / "MatryProjects"

ALLOWED_EXTENSIONS: frozenset[str] = frozenset({
    ".html", ".htm", ".css", ".scss", ".sass", ".less",
    ".js", ".mjs", ".cjs", ".jsx", ".ts", ".tsx", ".vue", ".svelte", ".astro",
    ".json", ".jsonc", ".toml", ".yaml", ".yml", ".xml", ".csv", ".env.example",
    ".svg", ".md", ".txt", ".sql", ".graphql",
    ".py", ".go", ".mod", ".sum", ".rs", ".rb", ".php", ".java", ".kt", ".swift",
    ".gitignore", ".editorconfig",
})

ALLOWED_COMMANDS: frozenset[str] = frozenset({
    # JS / TS
    "node", "npm", "npx", "pnpm", "yarn", "bun", "vite", "tsc",
    # Python
    "python", "python3", "uvicorn", "gunicorn", "flask", "pytest",
    # Go
    "go",
    # Rust
    "cargo", "rustc",
    # Other languages
    "ruby", "bundle", "gem", "php", "composer", "java", "javac", "mvn", "gradle",
    # Safe workspace utilities
    "git", "mkdir", "ls", "cat", "touch", "cp", "mv", "pwd", "which", "echo", "head", "tail", "find",
})

_BLOCKED_TOKENS: tuple[str, ...] = ("&&", "||", "|", ";", "`", "$(", ">", "<", "\n")
KNOWN_IDES: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("Antigravity", ("Antigravity.app",)),
    ("Cursor", ("Cursor.app",)),
    ("VS Code", ("Visual Studio Code.app",)),
    ("Xcode", ("Xcode.app",)),
)

_MAX_FILES = 40
_MAX_FILE_BYTES = 250_000
_MAX_TOTAL_BYTES = 1_500_000
_MAX_CMD_OUTPUT = 3200

LogCallback = Callable[[str, str], Awaitable[None]]  # (line, kind)


def build_env() -> dict[str, str]:
    """Build a safe subprocess environment including common macOS toolchain paths."""
    # Generated code, package scripts, git and previews must never inherit
    # provider credentials, OAuth settings or the app's session token.
    keep = {
        "PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "TMP", "TEMP", "LANG", "LC_ALL",
        "LC_CTYPE", "TERM", "SHELL", "TZ", "DEVELOPER_DIR", "SDKROOT", "JAVA_HOME",
        "SystemRoot", "SYSTEMROOT", "COMSPEC", "PATHEXT", "USERPROFILE",
    }
    env = {name: value for name, value in os.environ.items() if name in keep}
    extra = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        str(Path.home() / ".local/bin"),
        str(Path.home() / ".cargo/bin"),
        str(Path.home() / "go/bin"),
    ]
    current = env.get("PATH", "")
    existing = current.split(os.pathsep) if current else []
    add = [p for p in extra if p not in existing]
    env["PATH"] = os.pathsep.join(add + existing)
    env["NO_COLOR"] = "1"
    env["CI"] = "true"
    return env


def detect_runtimes() -> dict[str, str]:
    """Report which developer runtimes/tools are installed on this Mac."""
    path = build_env()["PATH"]
    found: dict[str, str] = {}
    for tool in ("node", "npm", "pnpm", "bun", "python3", "go", "rustc", "cargo", "ruby", "php", "java", "git"):
        loc = shutil.which(tool, path=path)
        if loc:
            found[tool] = loc
    return found


def find_node_binaries() -> tuple[str | None, str | None]:
    path = build_env()["PATH"]
    return shutil.which("node", path=path), shutil.which("npm", path=path)


def detect_ides() -> list[dict[str, str]]:
    """Return installed coding IDEs on this Mac in priority order."""
    search_dirs = [Path("/Applications"), Path.home() / "Applications"]
    found: list[dict[str, str]] = []
    seen_names: set[str] = set()
    for name, bundles in KNOWN_IDES:
        if name in seen_names:
            continue
        for base in search_dirs:
            for bundle in bundles:
                candidate = base / bundle
                if candidate.is_dir():
                    found.append({"name": name, "path": str(candidate)})
                    seen_names.add(name)
                    break
            if name in seen_names:
                break
    return found


def slugify_project_name(prompt: str, override: str | None = None) -> str:
    """Derive a clean, short, safe directory name for a generated project."""
    source = (override or "").strip()
    if not source:
        lower = prompt.lower()
        # If the prompt includes an attached file block, ignore the file body for slug naming.
        if "attached file:" in lower:
            lower = lower.split("attached file:", 1)[0]
        for noise in (
            "hey matry", "hi matry", "matry", "please", "can you", "could you",
            "write the code directly yourself", "write the code directly",
            "and in preview in safari", "and preview in safari", "preview in safari",
            "so make a one folder in a desktop", "put all the code in that",
            "make me a", "make me an", "build me a", "build me an", "create me a",
            "make a", "make an", "build a", "build an", "create a", "create an",
            "write a", "code a", "for me", "and make a folder", "and add the code",
            "make a folder", "add their code", "on my desktop",
            "yeah", "okay", "ok", "actually", "i think", "in your memory", "remind",
            "based on this pdf", "from this pdf", "this pdf", "right now",
        ):
            lower = lower.replace(noise, " ")
        source = lower
    slug = re.sub(r"[^a-z0-9]+", "-", source.lower()).strip("-")
    slug = re.sub(r"-{2,}", "-", slug)
    # Keep short, readable folder names (max 4 words / 32 chars).
    words = [w for w in slug.split("-") if w][:4]
    short = "-".join(words)
    if len(short) > 32:
        short = short[:32].rstrip("-")
    return short or "matry-project"


def _safe_resolve(base: Path, rel: str) -> Path:
    """Resolve `rel` strictly inside `base`, raising ValueError on escape."""
    if not rel or "\x00" in rel:
        raise ValueError("Invalid file path")
    if rel.startswith("/") or rel.startswith("\\"):
        raise ValueError(f"Absolute path not allowed: {rel}")
    normalized = rel.replace("\\", "/")
    raw_parts = normalized.split("/")
    if any(p == ".." for p in raw_parts):
        raise ValueError(f"Path traversal not allowed: {rel}")
    parts = [p for p in raw_parts if p and p != "."]
    if not parts:
        raise ValueError(f"Invalid file path: {rel}")
    base_resolved = base.resolve()
    target = (base_resolved / Path(*parts)).resolve()
    if not target.is_relative_to(base_resolved) or target == base_resolved:
        raise ValueError(f"Path escapes project folder: {rel}")
    if private_path(Path(*parts)) or private_path(target.relative_to(base_resolved)):
        raise ValueError("Private project files are unavailable")
    if target.exists() and target.is_file() and target.stat().st_nlink != 1:
        raise ValueError("Linked files are unavailable")
    name = target.name.lower()
    ext = target.suffix.lower()
    if name not in (".gitignore", ".editorconfig", "makefile", "dockerfile") and ext not in ALLOWED_EXTENSIONS:
        raise ValueError(f"File type not allowed: {target.name}")
    return target


def validate_workspace_root(raw_path: str | None) -> Path:
    """Validate a user-chosen trusted workspace root (must sit safely inside home)."""
    home = Path.home().resolve()
    if not raw_path or not raw_path.strip():
        target = WORKSPACE_ROOT.resolve()
    else:
        target = Path(raw_path.strip()).expanduser().resolve()
    if target == home or not target.is_relative_to(home):
        raise ValueError("Workspace folder must be a subfolder inside your Home directory.")
    blocked_names = {".ssh", ".gnupg", ".aws", ".config", "Library"}
    rel_parts = target.relative_to(home).parts
    if private_path(target.relative_to(home)) or (rel_parts and rel_parts[0].casefold() in {n.casefold() for n in blocked_names}):
        raise ValueError(f"Cannot use protected folder '~/{rel_parts[0]}' as workspace.")
    target.mkdir(parents=True, exist_ok=True)
    return target


def ensure_project_dir(name: str, *, root: Path | None = None) -> Path:
    """Create a fresh sandboxed project folder inside `MatryProjects`."""
    base_root = (root or WORKSPACE_ROOT).resolve()
    base_root.mkdir(parents=True, exist_ok=True)
    slug = slugify_project_name(name, override=name)
    project_dir = (base_root / slug).resolve()
    if not project_dir.is_relative_to(base_root) or project_dir == base_root:
        raise ValueError("Invalid project folder name")
    if project_dir.exists() and any(project_dir.iterdir()):
        idx = 2
        while (base_root / f"{slug}-{idx}").exists():
            idx += 1
        project_dir = (base_root / f"{slug}-{idx}").resolve()
    project_dir.mkdir(parents=True, exist_ok=True)
    return project_dir


def write_file_in_project(project_dir: Path, rel_path: str, content: str) -> str:
    """Write a single validated file strictly inside `project_dir`."""
    resolved_dir = project_dir.resolve()
    resolved_dir.mkdir(parents=True, exist_ok=True)
    encoded = content.encode("utf-8")
    if len(encoded) > _MAX_FILE_BYTES:
        raise ValueError(f"File too large: {rel_path}")
    target = _safe_resolve(resolved_dir, rel_path)
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.resolve().is_relative_to(resolved_dir):
        raise ValueError(f"Symlink escape blocked: {rel_path}")
    target.write_text(content, encoding="utf-8")
    return str(target.relative_to(resolved_dir))


def read_file_in_project(project_dir: Path, rel_path: str, max_chars: int = 8000) -> str:
    """Read a validated file strictly inside `project_dir`."""
    target = _safe_resolve(project_dir.resolve(), rel_path)
    if not target.is_file():
        raise FileNotFoundError(rel_path)
    text = target.read_text(encoding="utf-8", errors="replace")
    return text[:max_chars]


def list_project_files(project_dir: Path, limit: int = 50) -> list[str]:
    """List files in `project_dir`, skipping bulky `node_modules`/`.git`/`__pycache__`."""
    skip = {"node_modules", ".git", "__pycache__", ".venv", "venv", "target", "dist"}
    out: list[str] = []
    for root_dir, dirs, files in os.walk(project_dir):
        dirs[:] = [d for d in sorted(dirs) if d not in skip]
        for fname in sorted(files):
            rel = Path(root_dir, fname).relative_to(project_dir)
            if private_path(rel) or (project_dir / rel).is_symlink():
                continue
            out.append(str(rel))
            if len(out) >= limit:
                return out
    return out


def create_project(
    name: str,
    files: dict[str, str],
    *,
    root: Path | None = None,
) -> tuple[Path, list[str]]:
    """Create a sandboxed project folder and write validated files into it."""
    if not files:
        raise ValueError("No files to write")
    if len(files) > _MAX_FILES:
        raise ValueError(f"Too many files (max {_MAX_FILES})")
    project_dir = ensure_project_dir(name, root=root)
    written: list[str] = []
    total_bytes = 0
    for rel_path, content in files.items():
        if not isinstance(content, str):
            continue
        encoded = content.encode("utf-8")
        total_bytes += len(encoded)
        if total_bytes > _MAX_TOTAL_BYTES:
            raise ValueError("Project total size limit exceeded")
        written.append(write_file_in_project(project_dir, rel_path, content))
    if not written:
        raise ValueError("No valid files were written")
    return project_dir, written


def validate_sandbox_command(cmd_str: str, project_dir: Path) -> list[str]:
    """Parse and strictly validate a command before executing inside `project_dir`."""
    cleaned = cmd_str.strip()
    if not cleaned:
        raise ValueError("Empty command")
    for token in _BLOCKED_TOKENS:
        if token in cleaned:
            raise ValueError(f"Shell operator not allowed in sandbox: {token!r}")
    argv = shlex.split(cleaned)
    if not argv:
        raise ValueError("Empty command")
    if Path(argv[0]).name != argv[0]:
        raise ValueError("Use an installed tool name")
    exe = Path(argv[0]).name.lower()
    if exe not in ALLOWED_COMMANDS:
        raise ValueError(f"Command '{exe}' is not permitted in the sandbox")

    # No direct runtime or Python environment installation. Keep supported
    # module invocations explicit, including when interpreter flags precede -m.
    if exe in {"python", "python3"}:
        for i, arg in enumerate(argv[1:], start=1):
            if arg.startswith("-m"):
                module = arg[2:] or (argv[i + 1] if i + 1 < len(argv) else "")
                if module not in {"pytest", "unittest", "http.server", "uvicorn", "flask", "py_compile"}:
                    raise ValueError("Unsupported Python module for project execution")

    # Block path traversal and sensitive absolute system paths in arguments.
    proj_resolved = project_dir.resolve()
    home_ssh = str(Path.home() / ".ssh")
    for arg in argv[1:]:
        if private_path(Path(arg)) or private_path((proj_resolved / arg).resolve()):
            raise ValueError("Private file argument blocked")
        if arg == ".." or arg.startswith("../") or "/../" in arg:
            raise ValueError(f"Parent traversal not allowed: {arg}")
        if arg.startswith(home_ssh) or arg.startswith("~/.ssh"):
            raise ValueError(f"Sensitive path blocked: {arg}")
        if arg.startswith("/") and not Path(arg).resolve().is_relative_to(proj_resolved):
            raise ValueError("File outside project folder")
        if (proj_resolved / arg).is_symlink() and not (proj_resolved / arg).resolve().is_relative_to(proj_resolved):
            raise ValueError("External link blocked")

    # Resolve executable path using full developer PATH so Homebrew/local binaries work.
    env_path = build_env()["PATH"]
    resolved_exe = shutil.which(argv[0], path=env_path)
    if not resolved_exe:
        raise FileNotFoundError(f"Executable '{argv[0]}' is not installed on this Mac")
    argv[0] = resolved_exe
    return argv


async def run_sandbox_command(
    cmd_str: str,
    project_dir: Path,
    *,
    on_log: LogCallback | None = None,
    timeout: float = 120.0,
) -> tuple[int, str]:
    """Validate and run a sandboxed command inside `project_dir`, streaming live logs."""
    try:
        argv = validate_sandbox_command(cmd_str, project_dir)
    except Exception as exc:
        msg = redact(f"Blocked/unavailable command '{cmd_str}': {exc}")
        if on_log:
            await on_log(msg, "error")
        return 126, msg

    safe_command = redact(cmd_str)
    if on_log:
        await on_log(f"$ {safe_command}", "cmd")

    proc = await asyncio.create_subprocess_exec(
        *argv,
        cwd=str(project_dir),
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
        env=build_env(),
    )
    assert proc.stdout is not None
    collected: list[str] = []
    try:
        async with asyncio.timeout(timeout):
            while True:
                raw_line = await proc.stdout.readline()
                if not raw_line:
                    break
                line = redact(raw_line.decode("utf-8", errors="replace").rstrip())
                if line:
                    collected.append(line)
                    if on_log:
                        await on_log(line, "stdout")
        rc = await proc.wait()
    except TimeoutError:
        proc.kill()
        await proc.wait()
        msg = f"Command timed out after {int(timeout)}s: {safe_command}"
        if on_log:
            await on_log(msg, "error")
        return 124, msg

    output = "\n".join(collected)
    if len(output) > _MAX_CMD_OUTPUT:
        output = "...(truncated)...\n" + output[-_MAX_CMD_OUTPUT:]
    if on_log:
        if rc == 0:
            await on_log(f"✓ Exit 0: {safe_command}", "info")
        else:
            await on_log(f"✗ Exit {rc}: {safe_command}", "error")
    return rc, output


@dataclass
class AgentAction:
    kind: str  # "write" | "read" | "run" | "server" | "done"
    arg: str
    body: str


def unwrap_say_lines(raw: str) -> str:
    """Stitch `freefall_commands` `say "..."` chunks WITHOUT inserting fake newlines.

    CRITICAL: Codex splits long outputs mid-string or mid-HTML-tag across multiple
    `say "..."` lines (real newlines are escaped as `\\n` inside each chunk).
    Joining with `""` preserves exact strings, JSX tags, and line breaks.
    """
    lines = raw.splitlines()
    extracted: list[str] = []
    for line in lines:
        s = line.strip()
        if s.startswith('say "') and s.endswith('"'):
            inner = s[5:-1]
            inner = (
                inner.replace("\\n", "\n")
                .replace("\\r", "\r")
                .replace("\\t", "\t")
                .replace('\\"', '"')
                .replace("\\\\", "\\")
            )
            extracted.append(inner)
        elif s.startswith("say '") and s.endswith("'"):
            inner = s[5:-1].replace("\\n", "\n").replace("\\t", "\t").replace("\\'", "'")
            extracted.append(inner)
    if not extracted:
        return raw
    # Join with "" when chunks appear to continue a block mid-stream;
    # if each chunk is already a standalone action marker, join seamlessly too
    # (the action parser handles whitespace between <<<END>>> and <<<WRITE:).
    return "".join(extracted)


def apply_patch_in_project(project_dir: Path, rel_path: str, patch_body: str) -> str:
    """Apply Aider-style `<<<< SEARCH ... ==== ... >>>> REPLACE` patch blocks strictly inside `project_dir`."""
    target = _safe_resolve(project_dir.resolve(), rel_path)
    if not target.is_file():
        raise FileNotFoundError(rel_path)
    text = target.read_text(encoding="utf-8", errors="replace")

    blocks = re.findall(
        r"<{3,}\s*SEARCH\s*\r?\n(.*?)\r?\n={3,}\s*\r?\n(.*?)\r?\n>{3,}\s*REPLACE",
        patch_body,
        re.DOTALL,
    )
    if not blocks:
        raise ValueError("Invalid PATCH format (expected <<<< SEARCH / ==== / >>>> REPLACE)")

    applied = 0
    for search, replace in blocks:
        if search in text:
            text = text.replace(search, replace, 1)
            applied += 1
        elif search.strip() and search.strip() in text:
            text = text.replace(search.strip(), replace.strip(), 1)
            applied += 1
        else:
            raise ValueError(f"SEARCH block not found in {rel_path}")

    target.write_text(text, encoding="utf-8")
    return f"{rel_path} ({applied} patch{'es' if applied != 1 else ''})"


def parse_agent_actions(raw: str) -> list[AgentAction]:
    """Parse structured autonomous agent actions from LLM output."""
    text = unwrap_say_lines(raw).strip()
    actions: list[AgentAction] = []
    pattern = re.compile(
        r"<<<(WRITE|PATCH|READ|RUN|SERVER|DONE)(?::([^>\r\n]*))?>>>\s*\r?\n?(.*?)\r?\n?<<<END>>>",
        re.DOTALL,
    )
    for m in pattern.finditer(text):
        kind = m.group(1).lower()
        arg = (m.group(2) or "").strip().strip("`\"'")
        body = m.group(3).strip()
        actions.append(AgentAction(kind=kind, arg=arg, body=body))

    # Also accept legacy <<<FILE:path>>>...<<<END_FILE>>> blocks for resilience.
    if not actions:
        legacy = re.compile(
            r"<<<FILE:([^>\r\n]+)>>>\s*\r?\n?(.*?)\r?\n?<<<END_FILE>>>",
            re.DOTALL,
        )
        for m in legacy.finditer(text):
            actions.append(AgentAction(kind="write", arg=m.group(1).strip(), body=m.group(2).strip()))

    return actions


def agent_system_prompt(
    project_dir: Path,
    runtimes: dict[str, str],
    *,
    is_chatgpt: bool = False,
    has_reference_image: bool = False,
    existing_files: list[str] | None = None,
    mode_note: str = "",
) -> str:
    """Matry Vibe Coding Intelligence v2 prompt (bolt.diy + Aider + impeccable + OWASP)."""
    from .builder_skills import ANTI_SLOP_DESIGN_RULES, SECURITY_RULES

    rt_list = ", ".join(sorted(runtimes.keys())) if runtimes else "none detected"
    ref_note = (
        "\nA screenshot of the user's chosen UI reference (e.g. from Pinterest) is attached. "
        "Closely match its layout, spacing, color palette, typography feel, and visual hierarchy.\n"
        if has_reference_image
        else ""
    )
    files_note = (
        f"\nExisting project files: {', '.join(existing_files)}\n"
        if existing_files
        else ""
    )
    extra_note = f"\nTask context: {mode_note}\n" if mode_note else ""
    base = (
        "You are Matry's Autonomous Software Engineer running inside a real macOS sandbox.\n"
        f"Workspace folder: {project_dir}\n"
        f"Installed runtimes on this Mac: {rt_list}\n"
        f"{files_note}{extra_note}{ref_note}\n"
        "You are NOT limited to any single language or framework! Choose the EXACT stack the user asked for "
        "(Go, Python FastAPI/Flask, React/Vite, Next.js, Vue, Svelte, Node/Express, Rust, plain HTML/CSS/JS, etc.). "
        "If a runtime is missing, explain the prerequisite and ask the user before proceeding.\n\n"
        f"{ANTI_SLOP_DESIGN_RULES}\n"
        f"{SECURITY_RULES}\n"
        "On each turn, emit one or more actions using ONLY these exact blocks:\n"
        "<<<WRITE:relative/path>>>\n<complete file contents>\n<<<END>>>\n"
        "<<<PATCH:relative/path>>>\n<<<< SEARCH\n<exact existing lines>\n====\n<replacement lines>\n>>>> REPLACE\n<<<END>>>\n"
        "<<<READ:relative/path>>>\n<<<END>>>\n"
        "<<<RUN>>>\n<single command, no && or | or ; or sudo or rm>\n<<<END>>>\n"
        "<<<SERVER:<port>>>>\n<command to start the app bound to 127.0.0.1:<port>>\n<<<END>>>\n"
        "<<<DONE>>>\n<short friendly summary for the user including the preview URL>\n<<<END>>>\n\n"
        "Disciplined engineering workflow (mini-SWE-agent + Aider + bolt.diy):\n"
        "1. Inspect existing files with <<<READ:...>>> before editing an existing project.\n"
        "2. Prefer <<<PATCH:...>>> for small fixes/edits so you never truncate large files; use <<<WRITE:...>>> for new files.\n"
        "3. Use installed dependencies. List any missing packages for the user. Do not change system tools.\n"
        "4. Matry automatically runs a real compile/syntax + OWASP security verifier after your changes. If it reports errors, fix EVERY error cleanly and re-verify.\n"
        "5. Start the live server on 127.0.0.1 with <<<SERVER:PORT>>> (pick an open port like 5173, 8080, or 8000).\n"
        "6. Only emit <<<DONE>>> after verification passes with zero errors and the server is running.\n"
        "7. Keep <<<RUN>>> / <<<SERVER>>> as one clean command per block (no &&, ||, |, ;, sudo, rm)."
    )
    if is_chatgpt:
        base += (
            "\n\nBecause your output goes through freefall_commands, emit one or more "
            '`say "<chunk>"` lines (each under 1800 characters, properly escaped with \\n and \\") '
            "whose direct concatenation (with NO extra newlines added between chunks) forms the exact <<<...>>>...<<<END>>> action blocks above. "
            "Whenever possible, end each chunk at a newline rather than mid-word."
        )
    return base


def find_free_port(host: str = "127.0.0.1") -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind((host, 0))
        return int(sock.getsockname()[1])


def latest_project_dir(root: Path | None = None) -> Path | None:
    base = root or WORKSPACE_ROOT
    if not base.is_dir():
        return None
    dirs = [d for d in base.iterdir() if d.is_dir() and not d.is_symlink() and not d.name.startswith(".")]
    if not dirs:
        return None
    return max(dirs, key=lambda d: d.stat().st_mtime)


def wait_for_port(host: str, port: int, timeout: float = 10.0) -> bool:
    import time

    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.4):
                return True
        except OSError:
            time.sleep(0.2)
    return False


@dataclass
class PreviewProcess:
    pid: int
    port: int
    url: str
    project_dir: Path
    kind: str  # "custom" | "vite" | "static"
    proc: subprocess.Popen[bytes]


class PreviewServerManager:
    """Tracks local `127.0.0.1` servers started for ANY stack (Go, Python, Vite, Node, HTML)."""

    def __init__(self) -> None:
        self._servers: list[PreviewProcess] = []

    def start_command(self, project_dir: Path, cmd_str: str, port: int) -> PreviewProcess:
        """Start any validated server command inside `project_dir`."""
        self._prune()
        argv = validate_sandbox_command(cmd_str, project_dir)
        proc = subprocess.Popen(
            argv,
            cwd=str(project_dir),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=build_env(),
            start_new_session=True,
        )
        entry = PreviewProcess(
            pid=proc.pid,
            port=port,
            url=f"http://127.0.0.1:{port}/",
            project_dir=project_dir,
            kind="custom",
            proc=proc,
        )
        self._servers.append(entry)
        return entry

    def start_static(self, project_dir: Path) -> PreviewProcess:
        self._prune()
        port = find_free_port("127.0.0.1")
        proc = subprocess.Popen(
            [sys.executable, "-I", str(Path(__file__).with_name("project_privacy.py").resolve()), str(port)],
            cwd=str(project_dir),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=build_env(),
            start_new_session=True,
        )
        entry = PreviewProcess(
            pid=proc.pid,
            port=port,
            url=f"http://127.0.0.1:{port}/",
            project_dir=project_dir,
            kind="static",
            proc=proc,
        )
        self._servers.append(entry)
        return entry

    def ensure_running(self, project_dir: Path) -> PreviewProcess:
        """Return an active server for `project_dir`, or start an appropriate fallback."""
        self._prune()
        resolved = project_dir.resolve()
        for entry in reversed(self._servers):
            if entry.project_dir.resolve() == resolved:
                return entry
        if (resolved / "package.json").is_file() and (resolved / "node_modules").is_dir():
            port = find_free_port("127.0.0.1")
            return self.start_command(
                resolved,
                f"npm run dev -- --host 127.0.0.1 --port {port}",
                port,
            )
        if (resolved / "go.mod").is_file():
            return self.start_command(resolved, "go run .", 8080)
        return self.start_static(resolved)

    def latest(self) -> PreviewProcess | None:
        self._prune()
        return self._servers[-1] if self._servers else None

    def stop_all(self) -> int:
        stopped = 0
        for entry in self._servers:
            if entry.proc.poll() is None:
                entry.proc.terminate()
                try:
                    entry.proc.wait(timeout=2.0)
                except subprocess.TimeoutExpired:
                    entry.proc.kill()
                stopped += 1
        self._servers.clear()
        return stopped

    def active(self) -> list[dict[str, object]]:
        self._prune()
        return [
            {
                "pid": s.pid,
                "port": s.port,
                "url": s.url,
                "kind": s.kind,
                "project_dir": str(s.project_dir),
            }
            for s in self._servers
        ]

    def _prune(self) -> None:
        self._servers = [s for s in self._servers if s.proc.poll() is None]


def open_in_ide(ide_path: str, project_dir: Path) -> bool:
    app_path = Path(ide_path)
    if not app_path.is_dir() or app_path.suffix != ".app" or not project_dir.is_dir():
        return False
    try:
        subprocess.Popen(
            ["open", "-a", str(app_path), str(project_dir)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=build_env(),
        )
        return True
    except OSError:
        return False


def open_in_terminal(project_dir: Path) -> bool:
    resolved = project_dir.resolve()
    if not resolved.is_dir():
        return False
    try:
        subprocess.Popen(
            ["open", "-a", "Terminal", str(resolved)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=build_env(),
        )
        return True
    except OSError:
        return False


def open_in_safari(url: str) -> bool:
    allowed = (
        url.startswith("http://127.0.0.1:")
        or url.startswith("http://localhost:")
        or url.startswith("https://www.pinterest.com/")
    )
    if not allowed:
        return False
    try:
        subprocess.Popen(
            ["open", "-a", "Safari", url],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=build_env(),
        )
        return True
    except OSError:
        return False


def pinterest_search_url(query: str) -> str:
    clean = query.strip()
    lower = clean.lower()
    for noise in (
        "hey matry", "hi matry", "matry", "please", "can you", "could you",
        "let's open pinterest", "open pinterest", "search pinterest", "on pinterest",
        "find a reference ui", "find reference ui", "reference ui", "ui reference",
        "find a ui", "find me a ui", "for me", "let's find", "and find", "and search",
        "something like", "from there", "in safari", "a one", "one",
    ):
        lower = lower.replace(noise, " ")
    topic = re.sub(r"\s+", " ", lower).strip()
    if not topic:
        topic = "modern website ui design"
    elif "ui" not in topic and "design" not in topic:
        topic = f"{topic} ui design"
    return f"https://www.pinterest.com/search/pins/?q={urllib.parse.quote_plus(topic)}"
