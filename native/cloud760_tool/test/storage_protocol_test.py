"""Exercise the real helper and optional DLL against an isolated Steam ABI fixture."""
from __future__ import annotations

import ctypes
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
from urllib.parse import unquote
import zipfile


def main() -> None:
    if len(sys.argv) > 2 and sys.argv[2] == "--cli-child":
        entry = ctypes.CDLL(sys.argv[1]).CloudRedirect_CliMain
        entry.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_char_p)]
        entry.restype = ctypes.c_int
        arguments = [b"host", b"--cli", b"list-all-stats", b"steam760"]
        raise SystemExit(entry(len(arguments), (ctypes.c_char_p * len(arguments))(*arguments)))
    helper, steam_fixture, *plugin = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="cloud760 元数据 存储 ") as temporary, ExitStack() as stack:
        root = Path(temporary)
        steam = root / "Steam 安装目录"
        steam.mkdir()
        shutil.copy2(steam_fixture, steam / "steamclient64.dll")
        remote = root / "模拟云盘"
        remote.mkdir()
        uploads = root / "上传暂存"
        uploads.mkdir()
        http_status = {"put": 200, "get": 200}

        class CloudHandler(BaseHTTPRequestHandler):
            def log_message(self, *_args: object) -> None:
                pass

            def do_PUT(self) -> None:
                data = self.rfile.read(int(self.headers["Content-Length"]))
                if http_status["put"] != 200:
                    self.send_error(http_status["put"])
                    return
                if not self.path.startswith("/upload/"):
                    self.send_error(404)
                    return
                if self.headers.get("X-Cloud760-Token") != "fixture-upload":
                    self.send_error(403)
                    return
                destination = uploads / unquote(self.path[len("/upload/"):])
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(data)
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()

            def do_GET(self) -> None:
                if http_status["get"] != 200:
                    self.send_error(http_status["get"])
                    return
                if not self.path.startswith("/download/"):
                    self.send_error(404)
                    return
                if self.headers.get("X-Cloud760-Token") != "fixture-download":
                    self.send_error(403)
                    return
                source = remote / unquote(self.path[len("/download/"):])
                if not source.is_file():
                    self.send_error(404)
                    return
                body = environment.get("FL_CLOUD760_DOWNLOAD_BODY")
                data = Path(body).read_bytes() if body else source.read_bytes()
                self.send_response(200)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), CloudHandler))
        stack.callback(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        configuration = root / "配置"
        configuration.mkdir()
        (configuration / "config.json").write_text(json.dumps({
            "provider": "steam760", "steam_path": str(steam),
            "steam760_helper_path": str(Path(helper).resolve()),
        }), encoding="utf-8")
        environment = dict(os.environ, FL_CLOUD760_STORAGE_ROOT=str(remote),
                           FL_CLOUD760_UPLOAD_ROOT=str(uploads),
                           FL_CLOUD760_HTTP_PORT=str(server.server_port),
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

        # Steam's public RemoteStorage ABI exposes a local view. A fresh cache
        # must not hide existing cloud files or report its 10 MiB local quota.
        cache = root / "本地缓存"
        cache.mkdir()
        environment["FL_CLOUD760_CACHE_ROOT"] = str(cache)
        empty_quota = call("quota")
        assert empty_quota["quota"]["available_bytes"] == 20_000_000_000
        remote_only = remote / "st/12/remote-only.sav"
        remote_only.parent.mkdir(parents=True)
        remote_only.write_bytes(b"existing cloud save")
        failures = []
        quota = call("quota")
        actual_total = quota["quota"]["total_bytes"]
        if actual_total != 20_000_000_000:
            failures.append(f"server quota expected 20000000000, got {actual_total}")
        inventory = call("list")
        names = {item["name"] for item in inventory["files"]}
        if remote_only.relative_to(remote).as_posix() not in names:
            failures.append("fresh-cache list omitted existing remote file")
        payload.write_bytes(b"uploaded cloud save")
        uploaded_name = "st/12/uploaded.sav"
        written = call("file-write", account_id=123, name=uploaded_name,
                       local_file=str(payload))
        uploaded = remote / uploaded_name
        if not written["ok"] or not uploaded.is_file() or uploaded.read_bytes() != payload.read_bytes():
            failures.append("successful file-write did not update remote content")
        assert not failures, "\n".join(failures)
        remote_only.unlink()
        uploaded.unlink()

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
        other.parent.mkdir(parents=True, exist_ok=True)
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
        # Old Steam uploads may be wrapped in a ZIP entry named "z". The
        # response hash and raw size describe the save, not the HTTP body.
        wire_file = root / "compressed-download.zip"
        with zipfile.ZipFile(wire_file, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("z", binary)
        environment["FL_CLOUD760_DOWNLOAD_BODY"] = str(wire_file)
        compressed = call("file-read", account_id=123, name=name,
                          local_file=str(generic_restored))
        assert compressed["ok"], compressed
        assert generic_restored.read_bytes() == binary
        wire_file.write_bytes(b"invalid compressed cloud body")
        rejected = call("file-read", account_id=123, name=name,
                        local_file=str(generic_restored))
        assert not rejected["ok"]
        assert generic_restored.read_bytes() == binary
        with zipfile.ZipFile(wire_file, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("z", b"x" * len(binary))
        assert not call("file-read", account_id=123, name=name,
                        local_file=str(generic_restored))["ok"]
        assert generic_restored.read_bytes() == binary
        for entries in [[("z", b"short")], [("other", binary)],
                        [("z", binary), ("extra", b"extra")]]:
            with zipfile.ZipFile(wire_file, "w", zipfile.ZIP_DEFLATED) as archive:
                for entry_name, contents in entries:
                    archive.writestr(entry_name, contents)
            assert not call("file-read", account_id=123, name=name,
                            local_file=str(generic_restored))["ok"]
            assert generic_restored.read_bytes() == binary
        del environment["FL_CLOUD760_DOWNLOAD_BODY"]
        # A game can save a ZIP itself; equal wire/raw sizes mean no wrapper.
        native_zip = remote / "st/12/native-zip.sav"
        with zipfile.ZipFile(native_zip, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("z", binary)
        assert call("file-read", account_id=123, name="st/12/native-zip.sav",
                    local_file=str(generic_restored))["ok"]
        assert generic_restored.read_bytes() == native_zip.read_bytes()
        native_zip.unlink()
        assert call("file-read", account_id=124, name=name, local_file=str(generic_restored))["error"] == "account_mismatch"
        assert call("file-delete", account_id=124, name=name)["error"] == "account_mismatch"
        assert (remote / name).read_bytes() == binary
        generic_payload.write_bytes(b"")
        assert call("file-write", account_id=123, name="st/12/empty.sav", local_file=str(generic_payload))["size"] == 0
        assert call("file-read", account_id=123, name="st/12/empty.sav", local_file=str(generic_restored))["ok"]
        assert generic_restored.read_bytes() == b""
        assert any(item["name"] == "st/12/empty.sav" and item["size"] == 0
                   for item in call("list")["files"])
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

        # Server failures must not succeed through the stale public-API cache.
        environment["FL_CLOUD760_FAIL_METHOD"] = "Cloud.ClientGetAppQuotaUsage#1"
        assert call("quota")["ok"] is False
        del environment["FL_CLOUD760_FAIL_METHOD"]
        environment["FL_CLOUD760_FAIL_METHOD"] = "Cloud.GetAppFileChangelist#1"
        assert call("list")["ok"] is False
        del environment["FL_CLOUD760_FAIL_METHOD"]

        generic_payload.write_bytes(b"replacement rejected by Steam")
        environment["FL_CLOUD760_COMMIT_FALSE"] = "1"
        assert call("file-write", account_id=123, name="st/12/slot.sav",
                    local_file=str(generic_payload))["ok"] is False
        assert other.read_bytes() == b"game save"
        del environment["FL_CLOUD760_COMMIT_FALSE"]

        environment["FL_CLOUD760_BAD_HASH"] = "1"
        assert call("file-read", account_id=123, name="st/12/slot.sav",
                    local_file=str(generic_restored))["ok"] is False
        del environment["FL_CLOUD760_BAD_HASH"]

        http_status["put"] = 503
        assert call("file-write", account_id=123, name="st/12/slot.sav",
                    local_file=str(generic_payload))["ok"] is False
        assert other.read_bytes() == b"game save"
        http_status["put"] = 200
        http_status["get"] = 503
        assert call("file-read", account_id=123, name="st/12/slot.sav",
                    local_file=str(generic_restored))["ok"] is False
        http_status["get"] = 200

        environment["FL_CLOUD760_FAIL_METHOD"] = "Cloud.Delete#1"
        assert call("file-delete", account_id=123, name="st/12/slot.sav")["ok"] is False
        assert other.read_bytes() == b"game save"
        del environment["FL_CLOUD760_FAIL_METHOD"]

        # Management actions remain bound to the account that supplied the
        # displayed inventory, even if Steam changes account before deletion.
        management = [
            ("delete", {"files": ["st/12/slot.sav"]}),
            ("clear-game", {"game_app_id": 12}),
            ("clear-all", {}),
        ]
        before = {item.relative_to(remote): item.read_bytes()
                  for item in remote.rglob("*") if item.is_file()}
        for operation, fields in management:
            assert call(operation, **fields)["ok"] is False
            refused = call(operation, account_id=124, **fields)
            assert refused["ok"] is False and refused["error"] == "account_mismatch"
            assert {item.relative_to(remote): item.read_bytes()
                    for item in remote.rglob("*") if item.is_file()} == before

        deleted = call("delete", account_id=123, files=["st/12/empty.sav"])
        assert deleted["ok"] and deleted["accepted"] == 1
        assert not (remote / "st/12/empty.sav").exists()
        cleared = call("clear-game", account_id=123, game_app_id=12)
        assert cleared["ok"] and cleared["accepted"] == 1
        assert not other.exists() and sibling.is_file() and screenshot.is_file()
        cleared = call("clear-all", account_id=123)
        assert cleared["ok"] and cleared["accepted"] == 2
        assert call("list")["files"] == []
        assert not any(item.is_file() for item in cache.rglob("*"))
    print("PASS: real Steam760 helper metadata/file I/O, binary and empty payloads, account isolation, Cloud-disabled failure, and optional DLL statistics CLI")


if __name__ == "__main__":
    main()
