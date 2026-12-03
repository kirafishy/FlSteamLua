"""Verify worker-owned Job teardown against an offline sleeping helper."""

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
    worker, sleep_helper, fake_steam = map(Path, sys.argv[1:])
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
        steam_path = root / "假 Steam 安装目录"
        application = root / "FlSteamLua 安装目录"
        for directory in (steam_path, application):
            directory.mkdir()
        helper = application / "sleep_helper.exe"
        steam = steam_path / "steam.exe"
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
            # Stop the worker immediately after CreateProcessW returns, before
            # it can execute any post-create assignment or resume the helper.
            startup_pid = root / "startup.pid"
            operation = subprocess.Popen(
                [str(worker), "--steam760", str(steam_path), str(helper),
                 str(request), str(result)],
                env=dict(environment, FL_CLOUD760_STARTUP_PID_FILE=str(startup_pid)),
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and not startup_pid.exists():
                if operation.poll() is not None:
                    raise AssertionError(operation.communicate(timeout=2))
                time.sleep(0.02)
            assert startup_pid.exists(), "Worker never created the suspended helper"
            assert not pid_file.exists(), "Suspended helper unexpectedly started"
            handle = kernel.OpenProcess(0x00100001, False,
                                        int(startup_pid.read_text(encoding="ascii")))
            assert handle, ctypes.get_last_error()
            operation.kill()
            operation.communicate(timeout=5)
            assert kernel.WaitForSingleObject(handle, 5000) == 0, \
                "Suspended helper escaped Job ownership during startup cancellation"
            kernel.CloseHandle(handle)
            handle = None

            operation = subprocess.Popen(
                [str(worker), "--steam760", str(steam_path),
                 str(helper), str(request), str(result)],
                env=environment, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and not pid_file.exists():
                if operation.poll() is not None:
                    output, diagnostics = operation.communicate(timeout=2)
                    raise AssertionError((operation.returncode, output, diagnostics))
                time.sleep(0.02)
            assert pid_file.exists(), "Worker never started the explicit helper"
            pid = int(pid_file.read_text(encoding="ascii"))
            # Hold a handle to this exact process before killing its owner.
            handle = kernel.OpenProcess(0x00100001, False, pid)
            assert handle, ctypes.get_last_error()
            assert kernel.WaitForSingleObject(handle, 0) == 0x102
            operation.kill()
            operation.communicate(timeout=5)
            assert kernel.WaitForSingleObject(handle, 5000) == 0, \
                "Helper survived worker exit; worker Job teardown failed"
            kernel.CloseHandle(handle)
            handle = None

            # This test worker uses the same deadline path with a 1.5s budget.
            pid_file.unlink()
            operation = subprocess.Popen(
                [str(worker), "--steam760", str(steam_path), str(helper),
                 str(request), str(result)], env=environment,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            output, diagnostics = operation.communicate(timeout=5)
            assert operation.returncode == 9, (output, diagnostics)
            assert json.loads(result.read_text(encoding="utf-8"))["error"] == "steam760_timeout"
            assert pid_file.exists()
            handle = kernel.OpenProcess(0x00100001, False,
                                        int(pid_file.read_text(encoding="ascii")))
            assert not handle or kernel.WaitForSingleObject(handle, 5000) == 0, \
                "Helper survived the worker deadline"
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
    print("PASS: worker-owned Job reclaims the helper during startup, after resume, and on deadline; no Steam IPC or save operations.")


if __name__ == "__main__":
    main()
