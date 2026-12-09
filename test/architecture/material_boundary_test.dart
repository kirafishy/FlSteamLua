import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('application and editor use their shared presentation interfaces', () {
    final roots = [Directory('lib'), Directory('third_party/code_forge/lib')];
    final directive = RegExp(
      r'''^\s*(?:import|export)\b[^;]*package:flutter/(?:material|cupertino)\.dart[^;]*;''',
      multiLine: true,
    );
    final violations = <String>[];

    for (final root in roots) {
      expect(
        root.existsSync(),
        isTrue,
        reason: 'Missing scan root: ${root.path}',
      );
      for (final entity in root.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        if (directive.hasMatch(source)) {
          violations.add(entity.path);
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason:
          'Direct Material/Cupertino imports or exports found in: ${violations.join(', ')}',
    );
  });

  test('UI packages do not export Flutter design SDKs', () {
    final directive = RegExp(
      r'''^\s*export\b[^;]*package:flutter/(?:material|cupertino)\.dart[^;]*;''',
      multiLine: true,
    );
    final violations = <String>[];
    for (final root in [
      Directory('packages/prism_ui/lib'),
      Directory('packages/flapp_ui/lib'),
    ]) {
      expect(
        root.existsSync(),
        isTrue,
        reason: 'Missing scan root: ${root.path}',
      );
      for (final file in root.listSync(recursive: true).whereType<File>()) {
        if (file.path.endsWith('.dart') &&
            directive.hasMatch(file.readAsStringSync())) {
          violations.add(file.path);
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join(', '));
  });
}
