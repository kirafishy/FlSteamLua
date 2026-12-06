import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/steam_protocol/cm_client.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_protocol_service.dart';
import 'package:fl_steam_lua/features/steam_protocol/wire/cm_packet.dart';
import 'package:fl_steam_lua/features/steam_protocol/wire/protobuf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _fileId = BigInt.parse('18446744073709551614');
const _fileUrl = 'https://cdn.fixture.invalid/public/fixture.zip';

// Keep SteamCmClient.unified intact so tests exercise its 151/9804 selection,
// EResult checks and actual encoded CM packet headers and bodies.
class _MetadataCmClient extends SteamCmClient {
  _MetadataCmClient(super.httpClient, this.identity, {bool loggedOn = false}) {
    steamId = identity;
    isLoggedOn = loggedOn;
  }

  final BigInt identity;
  final packets = <CmPacket>[];
  final expectedTypes = <int?>[];
  Uint8List responseBody = Uint8List(0);
  int responseResult = 1;
  int logons = 0;

  void reply(ProtoWriter body, {int result = 1}) {
    responseBody = body.toBytes();
    responseResult = result;
  }

  @override
  Future<void> logOn({
    String? accountName,
    String? refreshToken,
    BigInt? userSteamId,
  }) async {
    logons++;
    isLoggedOn = true;
    steamId = identity;
  }

  @override
  Future<List<CmPacket>> request(
    int messageType,
    ProtoWriter body, {
    int? expectedType,
    String? target,
    bool Function(CmPacket)? done,
  }) async {
    final header = ProtoWriter()
      ..fixed64(1, steamId)
      ..varint(2, sessionId)
      ..fixed64(10, BigInt.from(packets.length + 1));
    if (target != null) header.string(12, target);
    final packet = CmPacket.decode(
      CmPacket.encode(messageType, header, body),
    ).single;
    packets.add(packet);
    expectedTypes.add(expectedType);
    return [
      CmPacket.decode(
        CmPacket.encode(
          expectedType!,
          ProtoWriter()
            ..fixed64(11, packet.header.bigInt(10))
            ..varint(13, responseResult)
            ..string(14, 'Fixture metadata response'),
          ProtoWriter.fromBytes(responseBody),
        ),
      ).single,
    ];
  }

  @override
  Future<void> close() async {
    isLoggedOn = false;
  }
}

ProtoWriter _schema({
  int appId = 440,
  int result = 1,
  List<int>? content = const [9, 8, 7, 6],
}) {
  final body = ProtoWriter()
    ..fixed64(1, BigInt.from(appId))
    ..varint(2, result);
  if (content != null) body.bytes(4, content);
  return body;
}

ProtoWriter _details({
  BigInt? fileId,
  int result = 1,
  int? creatorAppId = 999,
  int? consumerAppId = 440,
  Object? size = 123456,
  String? filename = 'fixture.zip',
  String? url = _fileUrl,
}) {
  final detail = ProtoWriter()
    ..varint(1, result)
    ..varint(2, fileId ?? _fileId);
  if (creatorAppId != null) detail.varint(4, creatorAppId);
  if (consumerAppId != null) detail.varint(5, consumerAppId);
  detail.varint(6, 456); // consumer_shortcutid is not the download size.
  if (filename != null) detail.string(7, filename);
  if (size is String) {
    detail.string(8, size);
  } else if (size != null) {
    detail.varint(8, size);
  }
  if (url != null) detail.string(10, url);
  return detail;
}

Matcher _protocolResult(int result) => throwsA(
  isA<SteamProtocolException>().having(
    (error) => error.result,
    'Steam EResult',
    result,
  ),
);

void main() {
  late http.Client httpClient;
  late SettingsStore settings;
  late _MetadataCmClient account;
  late _MetadataCmClient anonymous;
  late SteamProtocolService service;

  setUp(() {
    httpClient = MockClient((request) async {
      throw StateError('Unexpected metadata HTTP request ${request.url}');
    });
    final paths = AppPaths('.temp/offline-native/game-metadata-tests');
    settings = SettingsStore(paths);
    account = _MetadataCmClient(
      httpClient,
      BigInt.parse('76561198000000001'),
      loggedOn: true,
    );
    anonymous = _MetadataCmClient(
      httpClient,
      BigInt.parse('117093590311632900'),
    );
    service = SteamProtocolService(
      paths: paths,
      settings: settings,
      httpClient: httpClient,
      accountClient: account,
      anonymousClient: anonymous,
    );
  });
  tearDown(() {
    service.dispose();
    settings.dispose();
    httpClient.close();
  });

  group('game statistics schema', () {
    test(
      '818 requests a full schema and returns no personal stats or unlocks',
      () async {
        account.reply(
          _schema()
            ..message(
              5,
              ProtoWriter()
                ..varint(1, 777)
                ..varint(2, 9999),
            )
            ..message(
              6,
              ProtoWriter()
                ..varint(1, 88)
                ..fixed32(2, 1700000000),
            ),
        );
        expect(await service.getGameStatsSchema(440), [9, 8, 7, 6]);
        final packet = account.packets.single;
        expect(packet.messageType, 818);
        expect(account.expectedTypes, [819]);
        expect(packet.header.stringValue(12), isEmpty);
        final body = ProtoReader(packet.body);
        expect(body.fields.map((field) => field.number), [1, 2, 3, 4]);
        expect(body.fields.map((field) => field.wireType), [1, 0, 0, 1]);
        expect(body.bigInt(1), BigInt.from(440));
        expect(body.intValue(2, defaultValue: -1), 0);
        expect(body.bigInt(3), BigInt.parse('18446744073709551615'));
        expect(body.bigInt(4), account.steamId);
        expect(account.logons, 0);
        expect(anonymous.logons, 0);
        expect(anonymous.packets, isEmpty);
      },
    );

    test(
      'anonymous CM supplies its own SteamID and accepts the uint32 AppID',
      () async {
        account.isLoggedOn = false;
        anonymous.reply(_schema(appId: 0xffffffff));
        expect(await service.getGameStatsSchema(0xffffffff), [9, 8, 7, 6]);
        expect(anonymous.logons, 1);
        expect(anonymous.isLoggedOn, isTrue);
        final body = ProtoReader(anonymous.packets.single.body);
        expect(body.bigInt(1), BigInt.from(0xffffffff));
        expect(body.bigInt(4), anonymous.steamId);
        expect(account.packets, isEmpty);
      },
    );

    test('refused schema result is preserved', () async {
      account.reply(_schema(result: 15));
      await expectLater(service.getGameStatsSchema(440), _protocolResult(15));
    });

    test('a different AppID is rejected', () async {
      account.reply(_schema(appId: 570));
      await expectLater(service.getGameStatsSchema(440), throwsFormatException);
    });

    test('game_id must retain the fixed64 wire type', () async {
      account.reply(
        ProtoWriter()
          ..varint(1, 440)
          ..varint(2, 1)
          ..bytes(4, [1]),
      );
      await expectLater(service.getGameStatsSchema(440), throwsFormatException);
    });

    for (final content in <List<int>?>[null, const []]) {
      test(
        '${content == null ? 'missing' : 'empty'} schema is rejected',
        () async {
          account.reply(_schema(content: content));
          await expectLater(
            service.getGameStatsSchema(440),
            throwsA(isA<SteamProtocolException>()),
          );
        },
      );
    }

    test('malformed protobuf is rejected', () async {
      account.responseBody = Uint8List.fromList([0x22, 5, 1]);
      await expectLater(service.getGameStatsSchema(440), throwsFormatException);
    });
  });

  group('item definition digest', () {
    test(
      'authenticated unified metadata reads digest field 2, not modified 1',
      () async {
        account.reply(
          ProtoWriter()
            ..varint(1, 1700000000)
            ..string(2, 'abcdef0123456789'),
        );
        expect(await service.getItemDefinitionDigest(440), 'abcdef0123456789');
        final packet = account.packets.single;
        expect(packet.messageType, 151);
        expect(account.expectedTypes, [147]);
        expect(packet.header.stringValue(12), 'Inventory.GetItemDefMeta#1');
        final body = ProtoReader(packet.body);
        expect(body.fields, hasLength(1));
        expect(body.field(1)!.wireType, 0);
        expect(body.intValue(1), 440);
        expect(anonymous.packets, isEmpty);
      },
    );

    test(
      'logged-on anonymous CM uses unauthenticated unified message 9804',
      () async {
        account.isLoggedOn = false;
        anonymous.reply(
          ProtoWriter()..string(2, 'anonymous-definition-digest'),
        );
        expect(
          await service.getItemDefinitionDigest(440),
          'anonymous-definition-digest',
        );
        expect(anonymous.logons, 1);
        expect(anonymous.isLoggedOn, isTrue);
        expect(anonymous.packets.single.messageType, 9804);
        expect(
          anonymous.packets.single.header.stringValue(12),
          'Inventory.GetItemDefMeta#1',
        );
        expect(account.packets, isEmpty);
      },
    );

    test(
      'absent or empty digest represents no public item definitions',
      () async {
        account.reply(ProtoWriter()..varint(1, 1700000000));
        expect(await service.getItemDefinitionDigest(440), isNull);
        account.reply(ProtoWriter()..string(2, ''));
        expect(await service.getItemDefinitionDigest(440), isNull);
      },
    );

    test('malformed digest wire type and UTF-8 are rejected', () async {
      account.reply(ProtoWriter()..varint(2, 123));
      await expectLater(
        service.getItemDefinitionDigest(440),
        throwsFormatException,
      );
      account.reply(ProtoWriter()..bytes(2, [0xff]));
      await expectLater(
        service.getItemDefinitionDigest(440),
        throwsFormatException,
      );
    });

    test(
      'unified permission failures are not treated as absent definitions',
      () async {
        account.reply(ProtoWriter(), result: 15);
        await expectLater(
          service.getItemDefinitionDigest(440),
          _protocolResult(15),
        );
      },
    );
  });

  group('published file details', () {
    test(
      'repeated details select the full uint64 file ID and consumer app',
      () async {
        account.reply(
          ProtoWriter()
            ..message(1, _details(fileId: BigInt.from(123), result: 9))
            ..message(1, _details()),
        );
        final file = await service.getPublishedFileDetails(440, _fileId);
        expect(file.fileId, _fileId);
        expect(file.url, _fileUrl);
        expect(file.filename, 'fixture.zip');
        expect(file.size, 123456);
        final packet = account.packets.single;
        expect(packet.messageType, 151);
        expect(account.expectedTypes, [147]);
        expect(packet.header.stringValue(12), 'PublishedFile.GetDetails#1');
        final body = ProtoReader(packet.body);
        expect(body.fields.map((field) => field.number), [1, 14]);
        expect(body.field(1)!.wireType, 1);
        expect(body.bigInt(1), _fileId);
        expect(body.field(14)!.wireType, 0);
        expect(body.intValue(14), 440);
        expect(anonymous.packets, isEmpty);
      },
    );

    test(
      'anonymous file lookup preserves unauthenticated unified routing',
      () async {
        account.isLoggedOn = false;
        anonymous.reply(ProtoWriter()..message(1, _details()));
        final file = await service.getPublishedFileDetails(440, _fileId);
        expect(file.filename, 'fixture.zip');
        expect(anonymous.logons, 1);
        expect(anonymous.packets.single.messageType, 9804);
        expect(
          anonymous.packets.single.header.stringValue(12),
          'PublishedFile.GetDetails#1',
        );
        expect(account.packets, isEmpty);
      },
    );

    test(
      'download URL policy remains at the upper download boundary',
      () async {
        account.reply(
          ProtoWriter()
            ..message(1, _details(url: 'http://untrusted.fixture/file')),
        );
        final file = await service.getPublishedFileDetails(440, _fileId);
        expect(file.url, 'http://untrusted.fixture/file');
      },
    );

    test('unified permission failure is preserved', () async {
      account.reply(ProtoWriter(), result: 15);
      await expectLater(
        service.getPublishedFileDetails(440, _fileId),
        _protocolResult(15),
      );
    });

    test('individual file permission failure is preserved', () async {
      account.reply(ProtoWriter()..message(1, _details(result: 9)));
      await expectLater(
        service.getPublishedFileDetails(440, _fileId),
        _protocolResult(9),
      );
    });

    test('missing or duplicate matching IDs are rejected', () async {
      account.reply(
        ProtoWriter()..message(1, _details(fileId: BigInt.from(123))),
      );
      await expectLater(
        service.getPublishedFileDetails(440, _fileId),
        throwsA(isA<SteamProtocolException>()),
      );
      account.reply(
        ProtoWriter()
          ..message(1, _details())
          ..message(1, _details()),
      );
      await expectLater(
        service.getPublishedFileDetails(440, _fileId),
        throwsA(isA<SteamProtocolException>()),
      );
    });

    for (final (description, detail) in [
      (
        'different consumer even when creator matches',
        _details(creatorAppId: 440, consumerAppId: 570),
      ),
      ('missing consumer', _details(consumerAppId: null)),
      ('invalid creator AppID', _details(creatorAppId: 0x100000000)),
      ('missing creator AppID', _details(creatorAppId: null)),
      ('missing file size', _details(size: null)),
      ('string file size', _details(size: '123')),
      (
        'file size exceeding signed int',
        _details(size: BigInt.parse('18446744073709551615')),
      ),
      ('missing filename', _details(filename: null)),
      ('missing download URL', _details(url: null)),
    ]) {
      test('$description is rejected', () async {
        account.reply(ProtoWriter()..message(1, detail));
        await expectLater(
          service.getPublishedFileDetails(440, _fileId),
          throwsFormatException,
        );
      });
    }
  });

  test('invalid AppIDs and file IDs are rejected before connecting', () async {
    account.isLoggedOn = false;
    for (final appId in [-1, 0, 0x100000000]) {
      await expectLater(service.getGameStatsSchema(appId), throwsArgumentError);
      await expectLater(
        service.getItemDefinitionDigest(appId),
        throwsArgumentError,
      );
      await expectLater(
        service.getPublishedFileDetails(appId, _fileId),
        throwsArgumentError,
      );
    }
    for (final id in [BigInt.zero, -BigInt.one, BigInt.one << 64]) {
      await expectLater(
        service.getPublishedFileDetails(440, id),
        throwsArgumentError,
      );
    }
    expect(account.packets, isEmpty);
    expect(anonymous.packets, isEmpty);
    expect(anonymous.logons, 0);
  });
}
