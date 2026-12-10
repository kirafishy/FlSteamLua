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
- README and `docs/` contain durable project documentation for human readers, with matching Chinese and English versions. Keep AI instructions in `.agent/rules/`, consolidate repeated explanations, and remove obsolete or temporary material. Follow [documentation](.agent/rules/documentation.md); explain the reasons for documentation edits to the user when reporting completion.
- Run `dart analyze --fatal-infos` after code changes. Keep tests focused on core logic, important behavior, and concrete regression risks; text and simple style edits do not need dedicated tests. Follow [testing](.agent/rules/testing.md) for scope and quality.
- Prioritize test quality over quantity. Test writing and maintenance must not take longer than feature implementation. Do not delay development with unnecessary tests, repeated runs, or production changes made only to satisfy such tests.
- Visual validation is optional unless the user requests it or the relevant behavior cannot be reasonably assessed from code. Animation frames may be inspected when their timing or motion needs verification. Follow [visual validation](.agent/rules/flutter-visual-validation.md) only when needed; report actual checks and material limits.
- Keep GitHub access in the primary agent and serialize requests. Keep Windows builds serial; terminate only processes this task owns.
- Separate operational instructions from delivered content. Comments explain constraints the code cannot express; do not narrate edits or retain commented-out code.

## Read for the task

| Task | Rules |
| --- | --- |
| Workspace, upstream checkout, or temporary files | [Workspace](.agent/rules/workspace.md) |
| README or project documentation | [Documentation](.agent/rules/documentation.md), [Workspace](.agent/rules/workspace.md) |
| Dependencies, state, native integration, or ownership | [Architecture](.agent/rules/architecture.md), [UI architecture](docs/UI_ARCHITECTURE.md) |
| A page, control, route, color, shape, or interaction | [UI work](.agent/rules/ui-work.md) |
| Slow UI, animation, raster work, or isolate decisions | [UI performance](.agent/rules/ui-performance.md) |
| Visible text, ARB, bindings, or other generated output | [Generated code and localization](.agent/rules/generated-code.md) |
| Code changes, tests, builds, or completion checks | [Testing](.agent/rules/testing.md) |
| Flutter debugging, an existing debug session, or necessary runtime verification | [Flutter hot reload](.agent/rules/flutter-hot-reload.md) |
| Requested or necessary rendered/interaction checks, or animation verification | [Flutter visual validation](.agent/rules/flutter-visual-validation.md), [validation runner](docs/VISUAL_VALIDATION.md) |
| Release notes or a requested release | [Release notes](.agent/rules/release-notes.md) |
