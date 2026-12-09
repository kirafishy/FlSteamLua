import 'package:flapp_ui/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/l10n.dart';

import 'app_localizations.dart';

/// Loads the application's messages and both independent UI label interfaces.
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates = [
  ...AppLocalizations.localizationsDelegates,
  AppUiLocalizations.delegate,
  AppUiLocalizations.flappDelegate,
];

/// Adapts application ARB messages to the labels each UI package owns.
class AppUiLocalizations implements UiLocalizations, FlappLocalizations {
  const AppUiLocalizations(this._localizations);

  static const LocalizationsDelegate<UiLocalizations> delegate =
      _PrismLocalizationsDelegate();
  static const LocalizationsDelegate<FlappLocalizations> flappDelegate =
      _FlappLocalizationsDelegate();

  final AppLocalizations _localizations;

  @override
  String get back => _localizations.back;

  @override
  String get cancel => _localizations.cancel;

  @override
  String get clearSearch => _localizations.clear;

  @override
  String get close => _localizations.close;

  @override
  String get copy => _localizations.uiCopy;

  @override
  String get cut => _localizations.uiCut;

  @override
  String get dialog => _localizations.tip;

  @override
  String get hidePassword => _localizations.hidePassword;

  @override
  String get more => _localizations.more;

  @override
  String get noSearchResults => _localizations.noSearchResults;

  @override
  String get paste => _localizations.uiPaste;

  @override
  String get reset => _localizations.reset;

  @override
  String get select => _localizations.select;

  @override
  String get search => _localizations.search;

  @override
  String get selectAll => _localizations.selectAll;

  @override
  String get showLess => _localizations.showLess;

  @override
  String get showMore => _localizations.showMore;

  @override
  String get showPassword => _localizations.showPassword;

  @override
  String get sort => _localizations.sort;

  @override
  String get submit => _localizations.confirm;

  @override
  String get save => _localizations.save;

  @override
  String get add => _localizations.add;

  @override
  String get edit => _localizations.edit;

  @override
  String get delete => _localizations.delete;

  @override
  String get value => _localizations.value;

  @override
  String get invalidInputHint => _localizations.invalidInputHint;

  @override
  String get jsonEditorString => _localizations.jsonEditorString;

  @override
  String get jsonEditorNumber => _localizations.jsonEditorNumber;

  @override
  String get jsonEditorBoolean => _localizations.jsonEditorBoolean;

  @override
  String get jsonEditorNull => _localizations.jsonEditorNull;

  @override
  String get jsonEditorObject => _localizations.jsonEditorObject;

  @override
  String get jsonEditorArray => _localizations.jsonEditorArray;

  @override
  String get jsonEditorKey => _localizations.jsonEditorKey;

  @override
  String get jsonEditorType => _localizations.jsonEditorType;

  @override
  String get jsonEditorDuplicateKey => _localizations.jsonEditorDuplicateKey;

  @override
  String get undo => _localizations.undo;

  @override
  String get editorRedo => _localizations.editorRedo;

  @override
  String get editorFontSize => _localizations.editorFontSize;

  @override
  String get standard => _localizations.standard;

  @override
  String get editorFontLarge => _localizations.editorFontLarge;

  @override
  String get editorFontExtraLarge => _localizations.editorFontExtraLarge;

  @override
  String get editorLineWrap => _localizations.editorLineWrap;

  @override
  String get none => _localizations.none;

  @override
  String get editorMatchCase => _localizations.editorMatchCase;

  @override
  String get editorRegex => _localizations.editorRegex;

  @override
  String get editorPreviousMatch => _localizations.editorPreviousMatch;

  @override
  String get editorNextMatch => _localizations.editorNextMatch;

  @override
  String get editorReplace => _localizations.editorReplace;

  @override
  String get editorReplaceAll => _localizations.editorReplaceAll;

  @override
  String get brightness => _localizations.brightness;

  @override
  String get color => _localizations.color;

  @override
  String get opacity => _localizations.opacity;

  @override
  String get grid => _localizations.grid;

  @override
  String get hex => _localizations.hex;

  @override
  String get hue => _localizations.hue;

  @override
  String get saturation => _localizations.saturation;

  @override
  String get sliders => _localizations.sliders;

  @override
  String get spectrum => _localizations.spectrum;

  @override
  String get goToPage => _localizations.goToPage;

  @override
  String get pageNumber => _localizations.pageNumber;

  @override
  String pageOutOfRange(int totalPages) =>
      _localizations.pageOutOfRange(totalPages);

  @override
  String get previewImage => _localizations.previewImage;

  @override
  String get previousImage => _localizations.previousImage;

  @override
  String get nextImage => _localizations.nextImage;
}

class _PrismLocalizationsDelegate
    extends LocalizationsDelegate<UiLocalizations> {
  const _PrismLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.delegate.isSupported(locale);

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture(AppUiLocalizations(lookupAppLocalizations(locale)));

  @override
  bool shouldReload(_PrismLocalizationsDelegate old) => false;
}

class _FlappLocalizationsDelegate
    extends LocalizationsDelegate<FlappLocalizations> {
  const _FlappLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.delegate.isSupported(locale);

  @override
  Future<FlappLocalizations> load(Locale locale) =>
      SynchronousFuture(AppUiLocalizations(lookupAppLocalizations(locale)));

  @override
  bool shouldReload(_FlappLocalizationsDelegate old) => false;
}
