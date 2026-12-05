"""A Debug worker must capture a release-CRT DLL's buffered JSON output."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile


def main() -> None:
    worker, plugin = sys.argv[1:]
    temporary_root = Path(__file__).resolve().parents[3] / ".temp" / "cloud-worker-tests"
    temporary_root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="cloud-cli-output-", dir=temporary_root) as directory:
        result_file = Path(directory) / "result.json"
        result = subprocess.run(
            [worker, "--cli", plugin, str(result_file), "provider-info", "steam760"],
            capture_output=True, timeout=10,
        )
        assert result.returncode == 0, (result.returncode, result.stderr)
        data = result_file.read_bytes()
        assert data, ("empty provider result", result.stdout, result.stderr)
        assert json.loads(data) == {
            "success": True, "command": "provider-info", "argument": "steam760",
        }
        assert result.stdout == b"", result.stdout
        assert b"CLI diagnostics remain on stderr" in result.stderr, result.stderr
        missing = Path(directory) / "missing.dll"
        result = subprocess.run(
            [worker, "--cli", str(missing), str(result_file), "provider-info", "steam760"],
            capture_output=True, timeout=10,
        )
        assert result.returncode == 3, (result.returncode, result.stderr)
        assert json.loads(result_file.read_bytes()) == {
            "ok": False, "error": "plugin_load_failed",
        }
    print("PASS: release-CRT plugin output captured by the worker.")


if __name__ == "__main__":
    main()
