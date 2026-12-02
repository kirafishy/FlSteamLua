import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

// CRX3 uses a protobuf header followed by an ordinary ZIP archive.
// See Chromium components/crx_file/crx3.proto and crx_verifier.cc.
List<int> _varint(int value) {
  final bytes = <int>[];
  do {
    bytes.add((value & 127) | (value > 127 ? 128 : 0));
    value >>= 7;
  } while (value != 0);
  return bytes;
}

List<int> _field(int number, List<int> bytes) => [
  ..._varint(number * 8 + 2),
  ..._varint(bytes.length),
  ...bytes,
];

List<int> _uint32(int value) =>
    (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();

Future<RSAPrivateKey> _signingKey(File file) async {
  if (await file.exists()) {
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    return RSAPrivateKey(
      BigInt.parse(json['n'] as String, radix: 16),
      BigInt.parse(json['d'] as String, radix: 16),
      BigInt.parse(json['p'] as String, radix: 16),
      BigInt.parse(json['q'] as String, radix: 16),
    );
  }
  final random = Random.secure();
  final secure = FortunaRandom()
    ..seed(
      KeyParameter(
        Uint8List.fromList(List.generate(32, (_) => random.nextInt(256))),
      ),
    );
  final generator = RSAKeyGenerator()
    ..init(
      ParametersWithRandom(
        RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
        secure,
      ),
    );
  final key = generator.generateKeyPair().privateKey;
  await file.parent.create(recursive: true);
  await file.writeAsString(
    jsonEncode({
      'n': key.modulus!.toRadixString(16),
      'd': key.privateExponent!.toRadixString(16),
      'p': key.p!.toRadixString(16),
      'q': key.q!.toRadixString(16),
    }),
    flush: true,
  );
  return key;
}

Future<void> buildStoreExtension({
  required Directory source,
  required Directory output,
  required File keyFile,
}) async {
  final key = await _signingKey(keyFile);
  final rsa = ASN1Sequence(
    elements: [ASN1Integer(key.modulus), ASN1Integer(BigInt.from(65537))],
  );
  final publicBytes = ASN1Sequence(
    elements: [
      ASN1Sequence(
        elements: [
          ASN1ObjectIdentifier.fromIdentifierString('1.2.840.113549.1.1.1'),
          ASN1Null(),
        ],
      ),
      ASN1BitString(stringValues: rsa.encode()),
    ],
  ).encode();
  final idBytes = sha256.convert(publicBytes).bytes.sublist(0, 16);
  final id = idBytes
      .map((b) => String.fromCharCodes([97 + (b >> 4), 97 + (b & 15)]))
      .join();
  final archive = Archive();
  final files = await source
      .list(recursive: true, followLinks: false)
      .where((entry) => entry is File)
      .cast<File>()
      .toList();
  files.sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final name = p.relative(file.path, from: source.path).replaceAll(r'\', '/');
    archive.addFile(ArchiveFile.bytes(name, await file.readAsBytes()));
  }
  final zip = ZipEncoder().encode(archive);
  final signedHeader = _field(1, idBytes);
  final message = Uint8List.fromList([
    ...utf8.encode('CRX3 SignedData\u0000'),
    ..._uint32(signedHeader.length),
    ...signedHeader,
    ...zip,
  ]);
  final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(key));
  final signature = signer.generateSignature(message).bytes;
  final header = [
    ..._field(2, [..._field(1, publicBytes), ..._field(2, signature)]),
    ..._field(10000, signedHeader),
  ];
  final crx = [
    ...ascii.encode('Cr24'),
    ..._uint32(3),
    ..._uint32(header.length),
    ...header,
    ...zip,
  ];
  final manifest =
      jsonDecode(
            await File(p.join(source.path, 'manifest.json')).readAsString(),
          )
          as Map<String, dynamic>;
  await output.create(recursive: true);
  await File(p.join(output.path, 'steam-store.crx')).writeAsBytes(crx);
  await File(
    p.join(output.path, 'steam-store.json'),
  ).writeAsString(
    jsonEncode({
      'id': id,
      'version': manifest['version'],
      'publicKey': base64.encode(publicBytes),
    }),
  );
}

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected an output directory');
  final root = p.dirname(p.dirname(Platform.script.toFilePath()));
  final keyPath =
      Platform.environment['FLSTEAMLUA_EXTENSION_KEY'] ??
      p.join(
        Platform.environment['LOCALAPPDATA']!,
        'FlSteamLua',
        'publishing',
        'store-extension-signing-key.json',
      );
  await buildStoreExtension(
    source: Directory(p.join(root, 'extensions', 'steam-store')),
    output: Directory(args.single),
    keyFile: File(keyPath),
  );
}
