import 'package:fl_steam_lua/app/presentation/release_notes.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flapp_ui/markdown.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets(
    'renders headings, emphasis, code and GFM tables without source markers',
    (tester) async {
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(),
          home: const TestPage(
            child: SingleChildScrollView(
              child: appui.ReleaseNotes(
                data: '''
### 中文

- **新增** `lua.paths` 配置

> 保留说明

```lua
addappid(10)
```

| 版本 | 状态 |
| --- | --- |
| 0.1.5 | 已更新 |

### English

[Release page](https://github.com/loydgik001/FlSteamLua/releases)
''',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(FlappMarkdown),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data ?? text.textSpan!.toPlainText())
          .join('\n');
      expect(texts, contains('中文'));
      expect(texts, contains('新增 lua.paths 配置'));
      expect(texts, contains('addappid(10)'));
      expect(texts, contains('English'));
      expect(texts, isNot(contains('###')));
      expect(texts, isNot(contains('**')));
      expect(texts, isNot(contains('```')));
      expect(texts, isNot(contains('[Release page]')));
      expect(find.byType(Table), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'release links resolve against their source and ignore local commands',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          calls.add(call);
          return true;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          null,
        ),
      );
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: TestPage(
            child: appui.ReleaseNotes(
              data: '''
[Local file](file:///C:/private.txt)

[Steam](steam://install/10)

[Details](/loydgik001/FlSteamLua/releases)
''',
              baseUrl: Uri.parse(
                'https://github.com/loydgik001/FlSteamLua/releases/tag/v0.1.5',
              ),
            ),
          ),
        ),
      );
      await tester.tapOnText(find.textRange.ofSubstring('Local file'));
      await tester.tapOnText(find.textRange.ofSubstring('Steam'));
      await tester.pump();
      expect(calls, isEmpty);
      await tester.tapOnText(find.textRange.ofSubstring('Details'));
      await tester.pump();
      expect(
        calls.single.arguments['url'],
        'https://github.com/loydgik001/FlSteamLua/releases',
      );
    },
  );
}
