import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/features/kernel/local_toml_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _hook = 'AddProtobufAsBinary';

Uint8List _anchorImage({required int textRva, bool duplicateAnchor = false}) {
  final bytes = Uint8List(0xc00);
  final data = ByteData.sublistView(bytes);
  void u16(int offset, int value) =>
      data.setUint16(offset, value, Endian.little);
  void u32(int offset, int value) =>
      data.setUint32(offset, value, Endian.little);
  final stringRva = textRva + 0x1000;
  final pdataRva = textRva + 0x2000;

  u16(0, 0x5a4d);
  u32(0x3c, 0x80);
  u32(0x80, 0x4550);
  u16(0x84, 0x8664);
  u16(0x86, 3);
  u16(0x94, 0xf0);
  const optional = 0x98;
  u16(optional, 0x20b);
  data.setUint64(optional + 24, 0x180000000, Endian.little);
  u32(optional + 32, 0x1000);
  u32(optional + 36, 0x200);
  u32(optional + 56, pdataRva + 0x1000);
  u32(optional + 60, 0x400);
  u32(optional + 108, 16);
  u32(optional + 112 + 24, pdataRva);
  u32(optional + 112 + 28, 24);
  for (final entry in [
    ('.text', textRva, 0x400, 0x400),
    ('.rdata', stringRva, 0x800, 0x200),
    ('.pdata', pdataRva, 0xa00, 0x200),
  ].indexed) {
    final offset = 0x188 + entry.$1 * 40;
    final section = entry.$2;
    bytes.setAll(offset, ascii.encode(section.$1));
    u32(offset + 8, section.$4);
    u32(offset + 12, section.$2);
    u32(offset + 16, section.$4);
    u32(offset + 20, section.$3);
    u32(offset + 36, entry.$1 == 0 ? 0x60000020 : 0x40000040);
  }
  bytes.fillRange(0x400, 0x800, 0xcc);
  bytes.setAll(0x800, ascii.encode('CJSMethodArgs::AddProtobufAsBinary\x00'));

  for (var index = 0; index < 2; index++) {
    final relative = 0x40 + index * 0x100;
    final entryRva = textRva + relative;
    final offset = 0x400 + relative;
    // Both entries share 24 bytes. Byte 25 distinguishes them independently
    // of the string reference at +0x30; the resolver must extend its signature.
    bytes.fillRange(offset, offset + 24, 0x90);
    bytes[offset + 24] = index == 0 ? 0x41 : 0x42;
    bytes[offset + 25] = 0x90;
    if (index == 0 || duplicateAnchor) {
      bytes.setAll(offset + 0x30, [0x48, 0x8d, 0x0d]);
      data.setInt32(
        offset + 0x33,
        stringRva - (entryRva + 0x37),
        Endian.little,
      );
    }
    bytes[offset + 0x3f] = 0xc3;
    u32(0xa00 + index * 12, entryRva);
    u32(0xa00 + index * 12 + 4, entryRva + 0x40);
    u32(0xa00 + index * 12 + 8, stringRva + 0x100);
  }
  bytes[0x900] = 1;
  return bytes;
}

void main() {
  late Directory temporary;
  late Directory steam;
  late Directory output;
  late List<LocalTomlBuildEvent> events;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('local-toml-anchors-');
    steam = await Directory(p.join(temporary.path, 'steam')).create();
    output = await Directory(p.join(temporary.path, 'output')).create();
    events = [];
  });
  tearDown(() => temporary.delete(recursive: true));

  Future<LocalTomlBuildReport> build(Uint8List image) async {
    await File(p.join(steam.path, 'steamclient64.dll')).writeAsBytes(image);
    await File(p.join(steam.path, 'SteamUI.dll')).writeAsBytes(image);
    return buildLocalSteamTomls(
      steamPath: steam.path,
      configRoot: output.path,
      onEvent: events.add,
    );
  }

  for (final textRva in [0x1000, 0x5000]) {
    test(
      'string anchor resolves relocated entry at $textRva and extends a duplicate 24-byte prefix',
      () async {
        await build(_anchorImage(textRva: textRva));
        final resolved = events.where(
          (event) =>
              event.kind == LocalTomlBuildEventKind.hookResolved &&
              event.component == 'steamui' &&
              event.name == _hook,
        );

        expect(resolved, hasLength(1));
        expect(
          resolved.single.value,
          '0x${(textRva + 0x40).toRadixString(16).toUpperCase()}',
        );
        expect(
          resolved.single.size,
          25,
          reason:
              'Signature size is the actual byte count, not its formatted string length',
        );
      },
    );
  }

  test(
    'two functions referencing the same anchor are rejected without writing',
    () async {
      final report = await build(
        _anchorImage(textRva: 0x1000, duplicateAnchor: true),
      );
      expect(
        events.where(
          (event) =>
              event.kind == LocalTomlBuildEventKind.hookMissing &&
              event.component == 'steamui' &&
              event.name == _hook,
        ),
        hasLength(1),
      );
      expect(
        events.where(
          (event) =>
              event.kind == LocalTomlBuildEventKind.hookResolved &&
              event.component == 'steamui' &&
              event.name == _hook,
        ),
        isEmpty,
      );
      final component = report.components.singleWhere(
        (item) => item.component == 'steamui',
      );
      expect(component.success, isFalse);
      expect(component.written, isFalse);
      expect(
        await File(
          p.join(
            output.path,
            'opensteamtool',
            'pattern',
            'steamui',
            '${report.uiSha}.toml',
          ),
        ).exists(),
        isFalse,
      );
    },
  );
}
