import 'package:flapp_ui/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:prism_ui/l10n.dart';

const testSupportedLocales = [Locale('en'), Locale('zh')];

const testLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  _PrismDelegate(),
  _FlappDelegate(),
  GlobalWidgetsLocalizations.delegate,
];

TestLocalizations testLocalizationsFor(String language) =>
    TestLocalizations(chinese: language == 'zh');

class TestLocalizations implements UiLocalizations, FlappLocalizations {
  const TestLocalizations({this.chinese = false});

  final bool chinese;

  String _text(String english, String chinese) =>
      this.chinese ? chinese : english;

  @override
  String get back => _text('Back', '返回');
  @override
  String get cancel => _text('Cancel', '取消');
  @override
  String get clearSearch => _text('Clear', '清空');
  @override
  String get close => _text('Close', '关闭');
  @override
  String get copy => _text('Copy', '复制');
  @override
  String get cut => _text('Cut', '剪切');
  @override
  String get dialog => _text('Dialog', '提示');
  @override
  String get hidePassword => _text('Hide password', '隐藏密码');
  @override
  String get more => _text('More', '更多');
  @override
  String get noSearchResults => _text('No matching results', '没有匹配结果');
  @override
  String get paste => _text('Paste', '粘贴');
  @override
  String get reset => _text('Reset', '重置');
  @override
  String get select => _text('Select', '选择');
  @override
  String get search => _text('Search', '搜索');
  @override
  String get selectAll => _text('Select all', '全选');
  @override
  String get showLess => _text('Show less', '收起');
  @override
  String get showMore => _text('Show more', '展开');
  @override
  String get showPassword => _text('Show password', '显示密码');
  @override
  String get sort => _text('Sort', '排序');
  @override
  String get submit => _text('Confirm', '确认');
  @override
  String get save => _text('Save', '保存');
  @override
  String get add => _text('Add', '添加');
  @override
  String get edit => _text('Edit', '编辑');
  @override
  String get delete => _text('Delete', '删除');
  @override
  String get value => _text('Value', '数值');
  @override
  String get invalidInputHint =>
      _text('The content format is invalid.', '内容格式不正确。');
  @override
  String get jsonEditorString => _text('String', '文本');
  @override
  String get jsonEditorNumber => _text('Number', '数字');
  @override
  String get jsonEditorBoolean => _text('Boolean', '布尔值');
  @override
  String get jsonEditorNull => _text('Null', '空值');
  @override
  String get jsonEditorObject => _text('Object', '对象');
  @override
  String get jsonEditorArray => _text('Array', '数组');
  @override
  String get jsonEditorKey => _text('Key', '键');
  @override
  String get jsonEditorType => _text('Type', '类型');
  @override
  String get jsonEditorDuplicateKey =>
      _text('This key already exists.', '此键已存在。');
  @override
  String get undo => _text('Undo', '撤销');
  @override
  String get editorRedo => _text('Redo', '重做');
  @override
  String get editorFontSize => _text('Font size', '字号');
  @override
  String get standard => _text('Standard', '标准');
  @override
  String get editorFontLarge => _text('Large', '大');
  @override
  String get editorFontExtraLarge => _text('Extra large', '特大');
  @override
  String get editorLineWrap => _text('Line wrap', '自动换行');
  @override
  String get none => _text('None', '无');
  @override
  String get editorMatchCase => _text('Match case', '区分大小写');
  @override
  String get editorRegex => _text('Regular expression', '正则表达式');
  @override
  String get editorPreviousMatch => _text('Previous match', '上一个匹配');
  @override
  String get editorNextMatch => _text('Next match', '下一个匹配');
  @override
  String get editorReplace => _text('Replace', '替换');
  @override
  String get editorReplaceAll => _text('Replace all', '全部替换');
  @override
  String get brightness => _text('Brightness', '亮度');
  @override
  String get color => _text('Color', '颜色');
  @override
  String get opacity => _text('Opacity', '不透明度');
  @override
  String get grid => _text('Grid', '网格');
  @override
  String get hex => _text('Hex', '十六进制');
  @override
  String get hue => _text('Hue', '色相');
  @override
  String get saturation => _text('Saturation', '饱和度');
  @override
  String get sliders => _text('Sliders', '滑块');
  @override
  String get spectrum => _text('Spectrum', '光谱');
  @override
  String get goToPage => _text('Go to page', '跳转到指定页');
  @override
  String get pageNumber => _text('Page', '页码');
  @override
  String pageOutOfRange(int totalPages) => _text(
    'Enter a page between 1 and $totalPages',
    '请输入 1 到 $totalPages 之间的页码',
  );
  @override
  String get previewImage => _text('Preview image', '预览图片');
  @override
  String get previousImage => _text('Previous image', '上一张');
  @override
  String get nextImage => _text('Next image', '下一张');
}

class _PrismDelegate extends LocalizationsDelegate<UiLocalizations> {
  const _PrismDelegate();

  @override
  bool isSupported(Locale locale) => testSupportedLocales.contains(locale);

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture(testLocalizationsFor(locale.languageCode));

  @override
  bool shouldReload(_PrismDelegate old) => false;
}

class _FlappDelegate extends LocalizationsDelegate<FlappLocalizations> {
  const _FlappDelegate();

  @override
  bool isSupported(Locale locale) => testSupportedLocales.contains(locale);

  @override
  Future<FlappLocalizations> load(Locale locale) =>
      SynchronousFuture(testLocalizationsFor(locale.languageCode));

  @override
  bool shouldReload(_FlappDelegate old) => false;
}
