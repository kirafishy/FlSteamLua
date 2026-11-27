"""Verify real plugin Job teardown against an offline sleeping helper."""

from __future__ import annotations

import ctypes
from ctypes import wintypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def main() -> None:
    worker, library, sleep_helper, fake_steam = map(Path, sys.argv[1:])
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.TerminateProcess.argtypes = [wintypes.HANDLE, wintypes.UINT]
    kernel.TerminateProcess.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel.CloseHandle.restype = wintypes.BOOL
    with tempfile.TemporaryDirectory(prefix="FlSteamLua Job 回收 ") as temporary:
        root = Path(temporary)
        plugins = root / "独立插件目录"
        steam_path = root / "假 Steam 安装目录"
        application = root / "FlSteamLua 安装目录"
        for directory in (plugins, steam_path, application):
            directory.mkdir()
        plugin = plugins / "cloud_redirect.dll"
        helper = application / "sleep_helper.exe"
        steam = steam_path / "steam.exe"
        shutil.copy2(library, plugin)
        shutil.copy2(sleep_helper, helper)
        shutil.copy2(fake_steam, steam)
        request = root / "request.json"
        result = root / "result.json"
        pid_file = root / "helper.pid"
        request.write_text(json.dumps({"operation": "list"}), encoding="utf-8")
        environment = dict(os.environ, FL_CLOUD760_HELPER_PID_FILE=str(pid_file))
        fake = subprocess.Popen([str(steam)])
        operation = None
        handle = None
        try:
            operation = subprocess.Popen(
                [str(worker), "--steam760", str(plugin), str(steam_path),
                 str(helper), str(request), str(result)],
                env=environment, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and not pid_file.exists():
                if operation.poll() is not None:
                    output, diagnostics = operation.communicate(timeout=2)
                    raise AssertionError((operation.returncode, output, diagnostics))
                time.sleep(0.02)
            assert pid_file.exists(), "Plugin never started the explicit helper"
            pid = int(pid_file.read_text(encoding="ascii"))
            # Hold a handle to this exact process before killing its owner.
            handle = kernel.OpenProcess(0x00100001, False, pid)
            assert handle, ctypes.get_last_error()
            assert kernel.WaitForSingleObject(handle, 0) == 0x102
            operation.kill()
            operation.communicate(timeout=5)
            assert kernel.WaitForSingleObject(handle, 5000) == 0, \
                "Helper survived worker exit; DLL Job teardown failed"
        finally:
            if operation is not None and operation.poll() is None:
                operation.kill()
                operation.communicate(timeout=5)
            if handle:
                if kernel.WaitForSingleObject(handle, 0) == 0x102:
                    kernel.TerminateProcess(handle, 2)
                    kernel.WaitForSingleObject(handle, 5000)
                kernel.CloseHandle(handle)
            fake.kill()
            fake.wait(timeout=5)
    print("PASS: real CloudRedirect DLL starts the explicit helper and worker exit reclaims it through its Windows Job; no Steam IPC or save operations.")


if __name__ == "__main__":
    main()
