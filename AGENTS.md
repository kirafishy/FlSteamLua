# FlSteamLua Agent Rules

FlSteamLua is a Windows Flutter desktop application. This file is the entry point; detailed rules are read only when their topic is involved.

## Always

- Read and write UTF-8. Preserve unrelated work and partial staging. Do not commit, amend, push, create a branch, or rewrite history without explicit authorization.
- Implement an authorized, scoped change directly. Do not add speculative fallbacks, compatibility paths, legacy migrations, or unrelated refactors.
- Validate files, network payloads, persisted data, process arguments, and user input at their system boundary. Internal calls trust typed data.
- Use `prism_ui` directly for capabilities it already provides. Use `flapp_ui` only for missing capabilities or real application extensions; it must not proxy Prism or preserve a renamed copy of the old UI library.
- Application code under `lib/` does not import Material or Cupertino. `flapp_ui` may use Material internally for an actual missing capability, after checking Prism source; it does not re-export SDK design libraries.
- `AppTextStyle`, `AppShape`, `AppCorner`, `AppRadius`, and `SurfaceLevel` come from Prism. Preserve upstream source and license notices.
- Preserve working functions during presentation changes, including both library tabs and each source's own configuration. Read the product invariants in [architecture](.agent/rules/architecture.md).
- Put scratch files under repository-relative `.temp/`, and dated implementation records under ignored `d-docs/`. Set process-local `TEMP`/`TMP` for development commands; never embed machine-local checkout paths in tracked files.
- Run `dart analyze --fatal-infos` after code changes and the checks reached by the change. UI acceptance requires inspecting the actual rendered result. Report checks not performed and their limits.
- Keep GitHub access in the primary agent and serialize requests. Keep Windows builds serial; terminate only processes this task owns.
- Separate operational instructions from delivered content. Comments explain constraints the code cannot express; do not narrate edits or retain commented-out code.

## Read for the task

| Task | Rules |
| --- | --- |
| Workspace, upstream checkout, temporary files, or documentation | [Workspace](.agent/rules/workspace.md) |
| Dependencies, state, native integration, or ownership | [Architecture](.agent/rules/architecture.md), [UI architecture](docs/UI_ARCHITECTURE.md) |
| A page, control, route, color, shape, or interaction | [UI work](.agent/rules/ui-work.md) |
| Slow UI, animation, raster work, or isolate decisions | [UI performance](.agent/rules/ui-performance.md) |
| Visible text, ARB, bindings, or other generated output | [Generated code and localization](.agent/rules/generated-code.md) |
| Code changes, tests, builds, or completion checks | [Testing](.agent/rules/testing.md) |
| Executable Dart changes under application or package `lib/` | [Flutter hot reload](.agent/rules/flutter-hot-reload.md) |
| Layout, style, animation, or UI interactions | [Flutter visual validation](.agent/rules/flutter-visual-validation.md), [validation runner](docs/VISUAL_VALIDATION.md) |
| Release notes or a requested release | [Release notes](.agent/rules/release-notes.md) |
