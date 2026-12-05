"""Build and test the internal Cloud 760 helper without accessing real Steam."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys


def command(argv: list[str], timeout: int = 120) -> None:
    process = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        output, _ = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"],
                       capture_output=True, timeout=10)
        process.communicate(timeout=10)
        raise
    print(output.decode("utf-8", errors="replace"), end="", flush=True)
    if process.returncode:
        raise SystemExit(process.returncode)


def find_cmake() -> str:
    cmake = shutil.which("cmake")
    if cmake:
        return cmake
    vswhere = Path(os.environ["ProgramFiles(x86)"]) / \
        "Microsoft Visual Studio/Installer/vswhere.exe"
    studio = subprocess.check_output(
        [str(vswhere), "-latest", "-products", "*", "-requires",
         "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property",
         "installationPath"], timeout=20, text=True,
    ).strip()
    return str(Path(studio) / "Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cmake")
    parser.add_argument("--plugin", type=Path,
                        help="Optional plugin DLL for an offline provider statistics CLI check")
    args = parser.parse_args()
    if os.name != "nt":
        raise SystemExit("This regression requires Windows x64")
    root = Path(__file__).resolve().parent.parent
    build = root / "build/cloud760_tool"
    cmake = args.cmake or find_cmake()
    command([cmake, "-S", str(root / "native/cloud760_tool"), "-B", str(build),
             "-A", "x64", "-DCLOUD760_BUILD_TESTS=ON"])
    command([cmake, "--build", str(build), "--config", "Release", "--parallel", "4"])
    command([str(Path(cmake).with_name("ctest.exe")), "--test-dir", str(build),
             "-C", "Release", "--output-on-failure", "--timeout", "30"], timeout=40)
    command([cmake, "--build", str(build), "--config", "Debug", "--target",
             "cloud_worker_fixture", "cloud_cli_release_fixture", "--parallel", "2"])
    command([str(Path(cmake).with_name("ctest.exe")), "--test-dir", str(build),
             "-C", "Debug", "-R", "^cloud760_worker_cli_output$",
             "--output-on-failure", "--timeout", "20"], timeout=25)
    if args.plugin:
        plugin = args.plugin.resolve(strict=True)
        command([sys.executable,
                 str(root / "native/cloud760_tool/test/storage_protocol_test.py"),
                 str(build / "Release/cloud760_tool.exe"),
                 str(build / "Release/cloud760_steamclient_fixture.dll"),
                 str(plugin)], timeout=40)


if __name__ == "__main__":
    main()
