"""Exercise upstream/current DLL support and a missing-export anomaly offline."""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def run(argv: list[str], expected: int = 0, env: dict[str, str] | None = None) -> None:
    result = subprocess.run(argv, capture_output=True, timeout=10, env=env)
    assert result.returncode == expected, (
        argv, result.returncode, result.stdout, result.stderr
    )


def main() -> None:
    worker, helper, original, incomplete, complete, fake_steam = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="FlSteamLua 云存档 路径 ") as tmp:
        root = Path(tmp)
        plugin = root / "插件独立目录"
        plugin.mkdir()
        helpers = root / "FlSteamLua 安装目录"
        helpers.mkdir()
        helper_path = helpers / "cloud760_tool.exe"
        shutil.copy2(helper, helper_path)
        result_file = root / "结果.json"
        request_file = root / "请求.json"
        release_trace = root / "release.txt"

        # The helper validates its business request before touching Steam.
        run([str(helper_path), "--help"])
        request_file.write_text('{"operation":"invalid"}', encoding="utf-8")
        run([str(helper_path), "--steam-path", str(root / "不存在的 Steam"),
             "--request-file", str(request_file), "--result-file", str(result_file)])
        value = json.loads(result_file.read_text(encoding="utf-8"))
        assert value["error"] == "invalid_operation"

        # Probe works even while a steam.exe process exists. This fixture only
        # sleeps and never opens Steam files or establishes a Steam connection.
        steam = subprocess.Popen([fake_steam])
        try:
            for source, version, supported in (
                (original, 0, False),
                (incomplete, 2, False), (complete, 2, True),
            ):
                dll = plugin / Path(source).name
                shutil.copy2(source, dll)
                run([worker, "--probe", str(dll), str(result_file)])
                probe = json.loads(result_file.read_text(encoding="utf-8"))
                assert probe == {"ok": True, "api_version": version,
                                 "steam760": supported, "cli": True}
                # Exiting the probe releases a DLL even if it pins itself.
                shutil.copyfile(source, dll)

            request = '{"operation":"delete","account_id":123,"files":["st/12/存档 1.sav"]}'
            request_file.write_text(request, encoding="utf-8")
            env = dict(os.environ, FL_CLOUD760_RELEASE_TRACE=str(release_trace))
            dll = plugin / Path(complete).name
            run([worker, "--steam760", str(dll), str(root), str(helper_path),
                 str(request_file), str(result_file)], env=env)
            managed = json.loads(result_file.read_text(encoding="utf-8"))
            assert managed["ok"] is False and managed["accepted"] == 2
            assert managed["failed"] == 1
            assert managed["steam_path"] == str(root)
            assert managed["helper_path"] == str(helper_path)
            assert managed["request"] == request
            assert release_trace.read_text(encoding="ascii") == "released"

            # A missing operation export is a broken current contract.
            run([worker, "--steam760", str(plugin / Path(incomplete).name), str(root),
                 str(helper_path), str(request_file), str(result_file)], expected=4)
            assert json.loads(result_file.read_text(encoding="utf-8"))["error"] == \
                "steam760_unsupported"

            # Read-only core CLI commands work with Steam running and return
            # their exact JSON through the dedicated file, outside stdout.
            run([worker, "--cli", str(dll), str(result_file),
                 "list-all-stats", "数据源 带空格"])
            stats = json.loads(result_file.read_text(encoding="utf-8"))
            assert stats == {"success": True, "command": "list-all-stats",
                             "argument": "数据源 带空格"}
            run([worker, "--cli", str(dll), str(result_file),
                 "migrate", "folder", "s3"], expected=6)
            assert json.loads(result_file.read_text(encoding="utf-8"))["error"] == \
                "steam_must_be_closed"
        finally:
            steam.kill()
            steam.wait(timeout=5)

        run([worker, "--probe", str(root / "missing.dll"), str(result_file)], expected=3)
        assert json.loads(result_file.read_text(encoding="utf-8"))["error"] == \
            "plugin_load_failed"
    print("Cloud worker capability, Unicode paths, transport and isolation checks passed.")


if __name__ == "__main__":
    main()
