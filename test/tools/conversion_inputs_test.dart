import 'dart:io';

import 'package:fl_steam_lua/features/tools/conversion_inputs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('conversion-inputs-');
  });
  tearDown(() async => temp.delete(recursive: true));

  Future<File> file(String relative) async {
    final result = File(p.join(temp.path, relative));
    await result.parent.create(recursive: true);
    return result.writeAsString('fixture');
  }

  test(
    'recurses through mixed selections, preserving layout and deduplicating',
    () async {
      final loose = await file('loose.KS');
      final nested = await file('source/nested/100.lua');
      await file('source/200.ks');
      await file('source/readme.txt');
      final inputs = await resolveConversionInputs(
        [loose.path, p.join(temp.path, 'source'), nested.path, loose.path],
        extensions: {'.ks', '.lua'},
      );
      expect(inputs.map((input) => input.relativePath), [
        'loose.KS',
        '200.ks',
        p.join('nested', '100.lua'),
      ]);
      expect(inputs.map((input) => input.path).toSet(), hasLength(3));
    },
  );

  test(
    'excludes an output subtree without excluding the selected root',
    () async {
      final source = await file('input/100.ks');
      await file('input/out/100.lua');
      await file('input/out/nested/200.lua');
      final inputs = await resolveConversionInputs(
        [p.join(temp.path, 'input')],
        extensions: {'.ks', '.lua'},
        outputDirectory: p.join(temp.path, 'input', 'out'),
      );
      expect(inputs.map((input) => input.path), [p.normalize(source.path)]);
      final sameRoot = await resolveConversionInputs(
        [p.join(temp.path, 'input')],
        extensions: {'.ks'},
        outputDirectory: p.join(temp.path, 'input'),
      );
      expect(sameRoot.map((input) => input.path), [p.normalize(source.path)]);
    },
  );

  test(
    'missing selected paths fail rather than silently producing a partial queue',
    () async {
      await expectLater(
        resolveConversionInputs(
          [p.join(temp.path, 'missing')],
          extensions: {'.ks'},
        ),
        throwsA(isA<FileSystemException>()),
      );
    },
  );
}
