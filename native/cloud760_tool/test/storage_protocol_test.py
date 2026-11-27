"""Exercise the real helper and optional DLL against an isolated Steam ABI fixture."""
from __future__ import annotations

import ctypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def main() -> None:
    if len(sys.argv) > 2 and sys.argv[2] == "--cli-child":
        entry = ctypes.CDLL(sys.argv[1]).CloudRedirect_CliMain
        entry.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_char_p)]
        entry.restype = ctypes.c_int
        arguments = [b"host", b"--cli", b"list-all-stats", b"steam760"]
        raise SystemExit(entry(len(arguments), (ctypes.c_char_p * len(arguments))(*arguments)))
    helper, steam_fixture, *plugin = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="cloud760 元数据 存储 ") as temporary:
        root = Path(temporary)
        steam = root / "Steam 安装目录"
        steam.mkdir()
        shutil.copy2(steam_fixture, steam / "steamclient64.dll")
        remote = root / "模拟云盘"
        remote.mkdir()
        configuration = root / "配置"
        configuration.mkdir()
        (configuration / "config.json").write_text(json.dumps({
            "provider": "steam760", "steam_path": str(steam),
            "steam760_helper_path": str(Path(helper).resolve()),
        }), encoding="utf-8")
        environment = dict(os.environ, FL_CLOUD760_STORAGE_ROOT=str(remote),
                           CLOUDREDIRECT_CONFIG_DIR=str(configuration))
        request_file, result_file = root / "请求.json", root / "结果.json"
        payload, restored = root / "原始 元数据.bin", root / "恢复 元数据.bin"

        def call(operation: str, path: str | None = None, **fields: object) -> dict:
            request = dict(operation=operation, **fields)
            if path is not None:
                request["path"] = path
            request_file.write_text(json.dumps(request), encoding="utf-8")
            result = subprocess.run([helper, "--steam-path", str(steam),
                "--request-file", str(request_file), "--result-file", str(result_file)],
                capture_output=True, env=environment, timeout=10)
            assert result.returncode == 0, (result.returncode, result.stderr)
            return json.loads(result_file.read_text(encoding="utf-8"))

        stats = {"440": {"stats": [{"id": 7, "value": 2}],
                 "achievements": [{"stat_id": 9, "bits": 3, "unlock_times": [100, 200]}],
                 "playtime": {"minutes_forever": 88, "minutes_2weeks": 11}}}
        payload.write_text(json.dumps(stats), encoding="utf-8")
        assert call("storage-write", "123/0/stats.json", local_file=str(payload))["ok"]
        assert (remote / "cr/123/0/stats.json").read_bytes() == payload.read_bytes()
        assert call("storage-read", "123/0/stats.json", local_file=str(restored))["ok"]
        assert restored.read_bytes() == payload.read_bytes()
        assert call("storage-exists", "123/0/stats.json")["exists"]
        assert not call("storage-exists", "123/0/missing.json")["exists"]
        assert call("storage-write", "124/0/stats.json", local_file=str(payload))["error"] == "steam_account_mismatch"
        other = remote / "st/12/slot.sav"
        other.parent.mkdir(parents=True)
        other.write_bytes(b"game save")
        inventory = call("list")
        assert inventory["account_id"] == "123" and inventory["app_id"] == 760
        assert {item["name"] for item in inventory["files"]} == {"st/12/slot.sav", "cr/123/0/stats.json"}
        listed = call("storage-list", "")["files"]
        assert [item["path"] for item in listed] == ["123/0/stats.json"]

        # The file adapter uses the real st/game namespace, not cr metadata.
        binary = bytes(range(256)) + b"\0game save\xff\0"
        generic_payload = root / "原始 存档.bin"
        generic_restored = root / "恢复 存档.bin"
        generic_payload.write_bytes(binary)
        name = "st/12/存档 空格/slot.sav"
        sibling = remote / "st/123/slot.sav"
        sibling.parent.mkdir(parents=True)
        sibling.write_bytes(b"other game")
        screenshot = remote / "screenshots/image.jpg"
        screenshot.parent.mkdir(parents=True)
        screenshot.write_bytes(b"image")
        written = call("file-write", account_id=123, name=name, local_file=str(generic_payload))
        assert written["ok"] and written["app_id"] == 760 and written["account_id"] == "123"
        assert written["operation"] == "file-write" and written["size"] == len(binary)
        assert (remote / name).read_bytes() == binary
        assert call("file-read", account_id=123, name=name, local_file=str(generic_restored))["ok"]
        assert generic_restored.read_bytes() == binary
        assert call("file-read", account_id=124, name=name, local_file=str(generic_restored))["error"] == "account_mismatch"
        assert call("file-delete", account_id=124, name=name)["error"] == "account_mismatch"
        assert (remote / name).read_bytes() == binary
        generic_payload.write_bytes(b"")
        assert call("file-write", account_id=123, name="st/12/empty.sav", local_file=str(generic_payload))["size"] == 0
        assert call("file-read", account_id=123, name="st/12/empty.sav", local_file=str(generic_restored))["ok"]
        assert generic_restored.read_bytes() == b""
        assert call("file-read", account_id=123, name="st/12/missing.sav", local_file=str(generic_restored))["error"] == "file_not_found"
        assert call("file-delete", account_id=123, name="st/12/../123/slot.sav")["ok"] is False
        if plugin:
            result = subprocess.run([sys.executable, __file__, str(Path(plugin[0]).resolve()), "--cli-child"],
                capture_output=True, env=environment, timeout=20)
            assert result.returncode == 0, (result.returncode, result.stderr, result.stdout)
            value = json.loads(result.stdout.decode("utf-8"))
            assert value["success"] and len(value["apps"]) == 1, value
            assert value["apps"][0]["account_id"] == "123" and value["apps"][0]["app_id"] == "440"
            assert json.loads(value["apps"][0]["content"]) == stats["440"]
        environment["FL_CLOUD760_DISABLED"] = "1"
        assert call("storage-write", "123/0/stats.json", local_file=str(payload))["error"] == "cloud_disabled"
        assert call("file-delete", account_id=123, name=name)["error"] == "cloud_disabled"
        assert call("file-write", account_id=123, name=name, local_file=str(generic_payload))["error"] == "cloud_disabled"
        assert (remote / name).read_bytes() == binary
        del environment["FL_CLOUD760_DISABLED"]
        deleted = call("file-delete", account_id=123, name=name)
        assert deleted["ok"] and deleted["accepted"] and deleted["operation"] == "file-delete"
        assert deleted["account_id"] == "123" and not (remote / name).exists()
        assert call("file-delete", account_id=123, name=name)["accepted"]
        assert sibling.read_bytes() == b"other game" and screenshot.read_bytes() == b"image"
        assert (remote / "cr/123/0/stats.json").read_bytes() == payload.read_bytes()
        assert call("storage-delete", "123/0/stats.json")["ok"]
        assert other.read_bytes() == b"game save"
        assert not call("storage-exists", "123/0/stats.json")["exists"]
    print("PASS: real Steam760 helper metadata/file I/O, binary and empty payloads, account isolation, Cloud-disabled failure, and optional DLL statistics CLI")


if __name__ == "__main__":
    main()
