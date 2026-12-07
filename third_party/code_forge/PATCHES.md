# CodeForge 9.10.0

Source: https://pub.dev/packages/code_forge/versions/9.10.0

The package's `lib`, `assets`, `pubspec.yaml`, `README.md`, and MIT `LICENSE`
were copied from the official 9.10.0 archive. The assets are required by the
original package manifest.

Local patches:

- `CodeForgeController.onFocusReceived()` returns `false`, matching the
  `TextInputClient` default in the application's Flutter SDK. Implementing
  `DeltaTextInputClient` requires this explicitly on that SDK.
- `CodeForge` starts its code-caret animation only while its code focus node
  has focus, and stops it on focus loss. The focus listener is removed when
  the editor is disposed. This keeps idle editors from scheduling frames
  without placing the separate search fields and press animations under an
  editor-wide disabled `TickerMode`.
- `CustomIcons.loadAllCustomFonts()` shares one loading future so remounting
  editors does not register the same fonts again or trigger extra global font
  updates. Editor widget tests await that future before mounting the editor.

The package keeps its original version and license. It is excluded from the
application's first-party lint scope, while application tests and release
builds continue to compile and exercise the editor.
