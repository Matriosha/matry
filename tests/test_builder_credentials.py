import asyncio
from unittest.mock import Mock

import pytest

from freefall import builder


@pytest.fixture
def sensitive_names(monkeypatch):
    names = {
        "OPENAI_API_KEY", "MATRY_GOOGLE_CLIENT_SECRET", "FREEFALL_OWNER_TOKEN",
        "GOOGLE_APPLICATION_CREDENTIALS", "AWS_SECRET_ACCESS_KEY", "SSH_AUTH_SOCK",
        "CUSTOM_CREDENTIAL", "NPM_TOKEN", "PYTHONPATH", "NODE_OPTIONS",
    }
    for name in names:
        monkeypatch.setenv(name, "test-only-value")
    return names


def test_build_environment_excludes_credentials(sensitive_names):
    env = builder.build_env()
    assert env["PATH"]
    assert not sensitive_names.intersection(env)


def test_preview_and_openers_filter_child_environment(sensitive_names, tmp_path, monkeypatch):
    app = tmp_path / "Example.app"
    app.mkdir()
    start = Mock()
    monkeypatch.setattr(builder.subprocess, "Popen", start)
    monkeypatch.setattr(builder, "find_free_port", lambda *_: 8080)
    builder.PreviewServerManager().start_static(tmp_path)
    builder.open_in_ide(str(app), tmp_path)
    builder.open_in_terminal(tmp_path)
    builder.open_in_safari("http://127.0.0.1:8080")
    assert start.call_count == 4
    for call in start.call_args_list:
        assert not sensitive_names.intersection(call.kwargs["env"])


def test_generated_process_receives_no_provider_key(sensitive_names, tmp_path):
    script = tmp_path / "check.py"
    script.write_text("import os\nprint('filtered' if 'OPENAI_API_KEY' not in os.environ else 'found')")
    code, output = asyncio.run(builder.run_sandbox_command("python3 check.py", tmp_path))
    assert code == 0
    assert output.strip() == "filtered"


@pytest.mark.parametrize("name", [
    "client_secret_sample.json", "credentials.json", ".env.production", ".git/config",
    "nested/service-account.json", "tokens.json", "auth.json", ".ssh/id_rsa",
])
def test_private_files_stay_out_of_project_tools_and_preview(tmp_path, name):
    from freefall.project_privacy import preview_file

    file = tmp_path / name
    file.parent.mkdir(exist_ok=True)
    file.write_text("synthetic")
    assert preview_file(tmp_path, "/" + name) is None
    assert name not in builder.list_project_files(tmp_path)
    with pytest.raises(ValueError):
        builder.read_file_in_project(tmp_path, name)
    with pytest.raises(ValueError):
        builder.validate_sandbox_command("cat " + name, tmp_path)


def test_no_auto_snapshot_with_local_credentials(tmp_path, monkeypatch):
    from freefall import builder_skills

    (tmp_path / ".env").write_text("fixture")
    run = Mock()
    monkeypatch.setattr(builder_skills.subprocess, "run", run)
    assert not builder_skills.git_commit_snapshot(tmp_path, "test", builder.build_env())
    run.assert_not_called()


@pytest.mark.parametrize("operation", ["build.run", "build.edit", "build.open_preview", "workspace.set"])
def test_unpaired_sessions_cannot_open_projects(operation):
    import json
    from types import SimpleNamespace
    from unittest.mock import AsyncMock

    from freefall.server.session import Session

    session = SimpleNamespace(owner=False, emit=AsyncMock())
    asyncio.run(Session.receive(session, json.dumps({"type": operation, "data": {}})))
    assert session.emit.await_args.kwargs["code"] == "owner_required"


def test_preview_serves_only_public_assets(tmp_path):
    from urllib.error import HTTPError
    from urllib.request import ProxyHandler, build_opener

    (tmp_path / "index.html").write_text("test page")
    (tmp_path / "credentials.json").write_text("fixture")
    (tmp_path / "alias.json").symlink_to(tmp_path / "credentials.json")
    manager = builder.PreviewServerManager()
    opener = build_opener(ProxyHandler({}))
    try:
        entry = manager.start_static(tmp_path)
        assert builder.wait_for_port("127.0.0.1", entry.port, 4)
        with opener.open(entry.url, timeout=2) as response:
            assert response.read() == b"test page"
        for private in ("credentials.json", "alias.json", "%63redentials.json"):
            with pytest.raises(HTTPError) as exc:
                opener.open(entry.url + private, timeout=2)
            assert exc.value.code == 404
    finally:
        manager.stop_all()


@pytest.mark.parametrize("operation", ["build.run", "build.edit", "build.open_preview", "build.undo", "build.open_terminal"])
def test_workspace_requires_explicit_enablement(operation):
    import json
    from types import SimpleNamespace
    from unittest.mock import AsyncMock

    from freefall.server.session import Session

    session = SimpleNamespace(owner=True, emit=AsyncMock())
    asyncio.run(Session.receive(session, json.dumps({"type": operation, "data": {}})))
    assert session.emit.await_args.kwargs["code"] == "workspace_disabled"


def test_initial_workspace_disabled_does_not_disconnect_session(tmp_path):
    import json
    from types import SimpleNamespace
    from unittest.mock import AsyncMock

    from freefall.server.session import Session

    session = SimpleNamespace(owner=True, emit=AsyncMock())
    path = tmp_path / "projects"
    event = {"type": "workspace.set", "data": {"path": str(path), "auto_permission": False}}
    asyncio.run(Session.receive(session, json.dumps(event)))
    session.emit.assert_awaited_once_with("workspace.state", path="", auto_permission=False, ok=True)
    assert not path.exists()


@pytest.mark.parametrize("line", [
    "brew install example", "pip install example", "pip3 install example",
    "uv add example", "python3 -m pip install example", "python -I -mensurepip",
])
def test_project_commands_reject_direct_runtime_and_python_installers(tmp_path, line):
    with pytest.raises(ValueError, match="not permitted|Unsupported Python module"):
        builder.validate_sandbox_command(line, tmp_path)
