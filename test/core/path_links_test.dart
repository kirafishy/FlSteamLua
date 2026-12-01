import 'dart:io';

import 'package:fl_steam_lua/core/path_links.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/windows_test_paths.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('path-links-');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test(
    'ordinary directories and missing descendants contain no link',
    () async {
      expect(await pathContainsLink(temp.path), isFalse);
      expect(
        await pathContainsLink(p.join(temp.path, 'missing', 'child')),
        isFalse,
      );
    },
  );

  test('links are detected in the final component and ancestors', () async {
    final target = await Directory(p.join(temp.path, 'target')).create();
    final link = await Link(p.join(temp.path, 'link')).create(target.path);

    expect(await pathContainsLink(link.path), isTrue);
    expect(
      await pathContainsLink(p.join(link.path, 'missing', 'child')),
      isTrue,
    );
    expect(await pathContainsLink(target.path), isFalse);
  });

  test('a Windows path alias is not a filesystem link', () async {
    final canonical = await temp.resolveSymbolicLinks();
    final alias = windowsPathAlias(canonical);
    expect(alias, isNot(canonical));
    expect(await Directory(alias).resolveSymbolicLinks(), canonical);
    expect(await pathContainsLink(alias), isFalse);
    expect(await pathContainsLink(p.join(alias, 'missing', 'child')), isFalse);
  }, skip: !Platform.isWindows);
}
