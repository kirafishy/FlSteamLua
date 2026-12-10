# Generated Code and Localization

## Application text

- New visible application strings go into both `lib/l10n/app_en.arb` and `lib/l10n/app_zh.arb`. Reuse a suitable existing message before adding another key.
- Application widgets read generated `AppLocalizations` through `context.l10n` or the established typed accessor. Do not add per-page `text(zh, en)`, `localeText`, locale conditionals, or hardcoded user-facing copy in services.
- Counts, IDs, names, and errors use ARB placeholders. Keep keys, placeholder names, types, and meaning equivalent across languages. Declare placeholder metadata so generated parameter order is explicit.
- Enum labels use a typed exhaustive mapping to generated messages; do not construct translation keys at runtime.
- Application ARB remains owned by the application. Flapp accepts necessary typed labels/data/callbacks without importing the root application or its generated localization. Reuse Prism's own localization contract for its generic controls.

## Generation

- `l10n.yaml` is authoritative for application ARB inputs and generated Dart output. Edit the ARB source and run `flutter gen-l10n`; never hand-edit `lib/l10n/app_localizations*.dart`.
- Preserve generated headers and directives through generator configuration, not manual patches to output. Missing or incorrect text is fixed in its source ARB and regenerated.
- For other generated bindings or models, identify the source definition and checked-in generator configuration before changing output. Run that generator only when its inputs changed; do not introduce an assumed `build_runner` step into a package that does not use it.
- Prism's checked-in generated files belong to its vendored source. Preserve them in a complete vendor import. A necessary regeneration uses its pinned source/tool configuration and records why the upstream output changed.
- Review the generated diff with its input diff. Do not accept unrelated generator churn as part of a small text or model edit.

## Verification

- Run the existing `test/l10n/localization_test.dart` when changing application localization behavior, keys, or placeholder contracts, and run `dart analyze --fatal-infos` after code generation. Wording-only edits use generation diagnostics and diff review; do not add tests that lock the literal text or require visual validation for those edits.
- Check generator diagnostics for missing translations and inspect relevant call sites. A generated English fallback is not a completed Chinese translation.
- A targeted hardcoded-text scan excludes generated files and distinguishes labels from source syntax, comments, logs, protocol values, and user-provided content.
- Pure documentation text does not require application localization or a Flutter build.
