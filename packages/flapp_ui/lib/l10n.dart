import 'package:flutter/widgets.dart';

/// Text owned by the UI extensions that Prism does not provide.
///
/// The application supplies these messages through its localization delegate.
abstract interface class FlappLocalizations {
  static FlappLocalizations of(BuildContext context) {
    final localizations = Localizations.of<FlappLocalizations>(
      context,
      FlappLocalizations,
    );
    assert(
      localizations != null,
      'No FlappLocalizations found. Register the application UI delegate.',
    );
    return localizations!;
  }

  String get save;

  String get add;

  String get edit;

  String get delete;

  String get value;

  String get invalidInputHint;

  String get jsonEditorString;

  String get jsonEditorNumber;

  String get jsonEditorBoolean;

  String get jsonEditorNull;

  String get jsonEditorObject;

  String get jsonEditorArray;

  String get jsonEditorKey;

  String get jsonEditorType;

  String get jsonEditorDuplicateKey;

  String get undo;

  String get editorRedo;

  String get editorFontSize;

  String get standard;

  String get editorFontLarge;

  String get editorFontExtraLarge;

  String get editorLineWrap;

  String get none;

  String get editorMatchCase;

  String get editorRegex;

  String get editorPreviousMatch;

  String get editorNextMatch;

  String get editorReplace;

  String get editorReplaceAll;

  String get brightness;

  String get color;

  String get opacity;

  String get grid;

  String get hex;

  String get hue;

  String get saturation;

  String get sliders;

  String get spectrum;

  String get goToPage;

  String get pageNumber;

  String pageOutOfRange(int totalPages);

  String get previewImage;

  String get previousImage;

  String get nextImage;
}
