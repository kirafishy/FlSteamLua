"""Exercise the one-shot Windows native-messaging host with a harmless app fixture."""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import time


def frame(payload: bytes) -> bytes:
    return struct.pack("<I", len(payload)) + payload


def response(data: bytes) -> dict:
    if len(data) < 4:
        raise AssertionError(f"missing native-messaging response frame: {data!r}")
    length = struct.unpack("<I", data[:4])[0]
    if len(data) != 4 + length:
        raise AssertionError(f"invalid native-messaging response frame: {data!r}")
    return json.loads(data[4:].decode("utf-8"))


def invoke(host: Path, payload: bytes, env: dict[str, str]) -> subprocess.CompletedProcess:
    """Send one frame while keeping stdin open until the host exits.

    A native host must process one message and terminate; it must not wait for
    the browser to close its pipe before returning a response.
    """
    process = subprocess.Popen(
        [str(host)],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
    )
    assert process.stdin is not None
    assert process.stdout is not None
    assert process.stderr is not None
    process.stdin.write(frame(payload))
    process.stdin.flush()
    header = process.stdout.read(4)
    if len(header) != 4:
        process.kill()
        _, stderr = process.communicate()
        raise AssertionError(
            f"missing native-messaging response frame: {header!r}; "
            f"stderr={stderr!r}"
        )
    length = struct.unpack("<I", header)[0]
    body = process.stdout.read(length)
    if len(body) != length:
        process.kill()
        _, stderr = process.communicate()
        raise AssertionError(
            f"truncated native-messaging response frame: {body!r}; "
            f"stderr={stderr!r}"
        )
    try:
        returncode = process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=2)
        raise AssertionError("native host stayed resident after one request")
    stderr = process.stderr.read()
    return subprocess.CompletedProcess(
        [str(host)], returncode, header + body, stderr
    )


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("usage: protocol_test.py HOST_EXE LAUNCH_FIXTURE_EXE")
    source_host, source_fixture = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory(prefix="FlSteamLua Native Host 中文 ") as raw:
        root = Path(raw)
        host = root / "test_native_host.exe"
        fixture = root / "fl_steam_lua.exe"
        marker = root / "fixture arguments.txt"
        shutil.copy2(source_host, host)
        shutil.copy2(source_fixture, fixture)
        env = os.environ.copy()
        env["FLSTEAMLUA_NATIVE_HOST_TEST_MARKER"] = str(marker)

        success = invoke(host, b'{"appId":4459990}', env)
        if success.returncode != 0 or response(success.stdout) != {"ok": True}:
            raise AssertionError(
                f"valid one-shot request failed: exit={success.returncode}, "
                f"stdout={success.stdout!r}, stderr={success.stderr!r}"
            )
        deadline = time.monotonic() + 5
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        if not marker.exists():
            raise AssertionError("host did not start the adjacent app fixture")
        argument = marker.read_bytes().decode("utf-16-le")
        if argument != "--store-import=4459990":
            raise AssertionError(f"unexpected app argument: {argument!r}")

        invalid = (
            b"not-json",
            b'{"appId":0}',
            b'{"appId":4294967296}',
            b'{"appId":4459990,"other":1}',
            b'{"other":1,"appId":4459990}',
        )
        for payload in invalid:
            marker.unlink(missing_ok=True)
            result = invoke(host, payload, env)
            if result.returncode == 0 or response(result.stdout) != {"ok": False}:
                raise AssertionError(
                    f"invalid request was accepted: {payload!r}; "
                    f"exit={result.returncode}, stdout={result.stdout!r}"
                )
            if marker.exists():
                raise AssertionError(f"invalid request launched the fixture: {payload!r}")

        print(
            "PASS: framed valid request, UTF-16 argument delivery through a "
            "Chinese/spaced install path, invalid inputs, and one-shot exit"
        )


if __name__ == "__main__":
    main()
