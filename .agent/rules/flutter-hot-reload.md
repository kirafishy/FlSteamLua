---
description: Proactively connect to running Dart/Flutter apps and trigger hot reload or hot restart upon editing .dart files under lib/.
trigger: glob
globs: "**/lib/**/*.dart"
---

# Proactive Flutter Hot Reload Rule

Whenever you edit or modify any `.dart` file under `lib/` in this project:

1. **When to Skip**:
   - **Files Outside `lib/`**: Only trigger hot reload or hot restart for edits under `lib/`. Do not trigger when modifying files in other directories (e.g., `test/**`, `integration_test/**`, `benchmark/**`, `test_driver/**` or `example/**`).
   - **Comments & Documentation**: Do not trigger hot reload or hot restart when changes only affect comments, docstrings, or whitespace.

2. **Discover & Connect**:
   - Use `dtd` with `listDtdUris` to discover a running debug session for this repository.
   - Use `dtd` with `connect` and that session's URI, then `listConnectedApps` to verify that the project's Flutter app is connected. Discovery alone is not a connection.
   - If no debug session exists, run `./scripts/debug-windows.ps1` in a persistent terminal and retain the process while working. Wait for the Windows app and DTD address, then connect. If discovery has not listed it yet, use the URI printed after `The Dart Tooling Daemon is available at:`. Do not repeatedly ask the user to establish this routine development connection.
   - The script and VS Code launch configuration create the repository-relative `.temp/windows-debug` directory and use it for the debug process's TEMP/TMP. Keep development temporary files under the project's `.temp/` directory.
   - Use the same Dart MCP server for discovery, connection, and reload. If the process exits or the connection is lost, rediscover and reconnect before invoking app tools. A Release process cannot serve as a hot-reload target.

3. **Trigger Hot Reload / Hot Restart**:
   - Call reload/restart only after `listConnectedApps` reports this project's running Flutter app. If startup or connection fails, diagnose that specific failure instead of issuing unconnected reload calls.
   - Execute the `hot_reload` MCP tool immediately after making changes to UI widgets (including `build` methods of stateful widgets) or simple methods.
   - Execute the `hot_restart` MCP tool if fundamental logic, state initialization (e.g., `initState`), global/static state, or `main()` was modified.
