"""Build and test the Steam Store Native Messaging host in isolation."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess


def command(argv: list[str], timeout: int = 120) -> None:
    process = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        output, _ = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        subprocess.run(
            ["taskkill", "/PID", str(process.pid), "/T", "/F"],
            capture_output=True,
            timeout=10,
        )
        process.communicate(timeout=10)
        raise
    print(output.decode("utf-8", errors="replace"), end="", flush=True)
    if process.returncode:
        raise SystemExit(process.returncode)


def find_cmake() -> str:
    cmake = shutil.which("cmake")
    if cmake:
        return cmake
    vswhere = Path(os.environ["ProgramFiles(x86)"]) / (
        "Microsoft Visual Studio/Installer/vswhere.exe"
    )
    studio = subprocess.check_output(
        [
            str(vswhere),
            "-latest",
            "-products",
            "*",
            "-requires",
            "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
            "-property",
            "installationPath",
        ],
        timeout=20,
        text=True,
    ).strip()
    return str(
        Path(studio)
        / "Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cmake")
    args = parser.parse_args()
    if os.name != "nt":
        raise SystemExit("This regression requires Windows")

    root = Path(__file__).resolve().parent.parent
    source = root / "native/store_native_host"
    build = root / "build/store_native_host_tests"
    cmake = args.cmake or find_cmake()
    command(
        [
            cmake,
            "-S",
            str(source),
            "-B",
            str(build),
            "-A",
            "x64",
            "-DFLSTEAMLUA_NATIVE_HOST_BUILD_TESTS=ON",
        ]
    )
    command([cmake, "--build", str(build), "--config", "Release", "--parallel", "4"])
    ctest = str(Path(cmake).with_name("ctest.exe"))
    command(
        [
            ctest,
            "--test-dir",
            str(build),
            "-C",
            "Release",
            "--output-on-failure",
            "--timeout",
            "20",
        ],
        timeout=30,
    )


if __name__ == "__main__":
    main()
