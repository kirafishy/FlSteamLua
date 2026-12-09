---
description: Proactively connect to the current checkout's Flutter app and reload executable Dart changes in the application or local UI packages.
trigger: glob
globs: "**/lib/**/*.dart"
---

# Proactive Flutter Hot Reload Rule

Whenever you edit executable `.dart` code under the application's `lib/`, `packages/prism_ui/lib/`, or `packages/flapp_ui/lib/`:

1. **When to Skip**:
   - **Files Outside Application/Package `lib/`**: Do not trigger for tests, integration tests, benchmarks, test drivers, examples, or generator inputs alone. Generated executable output is checked after generation.
   - **Comments & Documentation**: Do not trigger hot reload or hot restart when changes only affect comments, docstrings, or whitespace.

2. **Discover & Connect**:
   - Use `dtd` with `listDtdUris` to discover a running debug session for this checkout. Another worktree's session is not this checkout's reload target.
   - Use `dtd` with `connect` and that session's URI, then `listConnectedApps` to verify that the project's Flutter app is connected. Discovery alone is not a connection.
   - If no debug session exists, run `./scripts/debug-windows.ps1` in a persistent terminal and retain the process while working. Wait for the Windows app and DTD address, then connect. If discovery has not listed it yet, use the URI printed after `The Dart Tooling Daemon is available at:`. Do not repeatedly ask the user to establish this routine development connection.
   - Keep Windows builds serial with other agents and visual runs. If the checkout is temporarily unbuildable during a coordinated migration, finish that concrete dependency/interface repair first, then launch and connect; do not claim a reload while no matching app is running.
   - The script and VS Code launch configuration create the repository-relative `.temp/windows-debug` directory and use it for the debug process's TEMP/TMP. Keep development temporary files under the project's `.temp/` directory.
   - Use the same Dart MCP server for discovery, connection, and reload. If the process exits or the connection is lost, rediscover and reconnect before invoking app tools. A Release process cannot serve as a hot-reload target.

3. **Trigger Hot Reload / Hot Restart**:
   - Call reload/restart only after `listConnectedApps` reports this project's running Flutter app. If startup or connection fails, diagnose that specific failure instead of issuing unconnected reload calls.
   - Execute the `hot_reload` MCP tool immediately after making changes to UI widgets (including `build` methods of stateful widgets) or simple methods.
   - Execute the `hot_restart` MCP tool if fundamental logic, state initialization (e.g., `initState`), global/static state, or `main()` was modified.
   - A changed package dependency, native library, bundled asset, or shader registration may require the appropriate rebuild. Reload cannot establish those changes; report a blocked or skipped connection accurately.
