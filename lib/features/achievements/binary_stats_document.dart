import 'dart:convert';
import 'dart:typed_data';

/// Binary KV1 nodes retain their original encoding until explicitly replaced.
/// Unknown fields, order, numeric types and terminators survive targeted edits.
class BinaryStatsDocument {
  BinaryStatsDocument(this.root, [Uint8List? trailing])
    : _trailing = trailing ?? Uint8List(0);

  factory BinaryStatsDocument.decode(Uint8List bytes) {
    final reader = _Reader(bytes);
    final root = reader.object('', root: true);
    return BinaryStatsDocument(
      root,
      Uint8List.sublistView(bytes, reader.offset),
    );
  }

  final BinaryStatsNode root;
  final Uint8List _trailing;

  BinaryStatsDocument withRoot(BinaryStatsNode value) =>
      BinaryStatsDocument(value, _trailing);

  Uint8List encode() =>
      (BytesBuilder(copy: false)
            ..add(root.encode())
            ..add(_trailing))
          .takeBytes();
}

class BinaryStatsNode {
  BinaryStatsNode._(
    this.key,
    this.type,
    this.value,
    this.children,
    this._raw,
    this._header,
    this._terminator,
  );

  factory BinaryStatsNode.object(
    String key, [
    List<BinaryStatsNode> children = const [],
  ]) => BinaryStatsNode._(
    key,
    0,
    null,
    List.unmodifiable(children),
    null,
    key.isEmpty ? Uint8List(0) : _headerFor(key, 0),
    8,
  );

  factory BinaryStatsNode.integer(String key, int value, {int type = 2}) {
    final bytes = ByteData(type == 2 ? 4 : 8);
    switch (type) {
      case 2:
        bytes.setInt32(0, value, Endian.little);
      case 7:
        bytes.setUint64(0, value, Endian.little);
      case 10:
        bytes.setInt64(0, value, Endian.little);
      default:
        throw const FormatException('Unsupported integer encoding');
    }
    final header = _headerFor(key, type);
    return BinaryStatsNode._(
      key,
      type,
      value,
      const [],
      Uint8List.fromList([...header, ...bytes.buffer.asUint8List()]),
      header,
      null,
    );
  }

  factory BinaryStatsNode.floating(String key, double value) {
    final data = ByteData(4)..setFloat32(0, value, Endian.little);
    final header = _headerFor(key, 3);
    return BinaryStatsNode._(
      key,
      3,
      data.getFloat32(0, Endian.little),
      const [],
      Uint8List.fromList([...header, ...data.buffer.asUint8List()]),
      header,
      null,
    );
  }

  final String key;
  final int type;
  final Object? value;
  final List<BinaryStatsNode> children;
  final Uint8List? _raw;
  final Uint8List _header;
  final int? _terminator;

  bool get isInteger => type == 2 || type == 7 || type == 10;

  BinaryStatsNode? field(String key) {
    if (type != 0) throw const FormatException('Expected a binary KV object');
    BinaryStatsNode? found;
    for (final child in children) {
      if (child.key != key) continue;
      if (found != null) {
        throw FormatException('Duplicate binary KV field: $key');
      }
      found = child;
    }
    return found;
  }

  BinaryStatsNode withField(String key, BinaryStatsNode? value) {
    field(key); // Reject ambiguous duplicate fields at the edited boundary.
    var found = false;
    final updated = <BinaryStatsNode>[];
    for (final child in children) {
      if (child.key == key) {
        found = true;
        if (value != null) updated.add(value);
      } else {
        updated.add(child);
      }
    }
    if (!found && value != null) updated.add(value);
    return BinaryStatsNode._(
      this.key,
      type,
      this.value,
      List.unmodifiable(updated),
      null,
      _header,
      _terminator,
    );
  }

  Uint8List encode() {
    if (_raw != null) return _raw;
    final bytes = BytesBuilder(copy: false)..add(_header);
    for (final child in children) {
      bytes.add(child.encode());
    }
    if (_terminator != null) bytes.addByte(_terminator);
    return bytes.takeBytes();
  }
}

Uint8List _headerFor(String key, int type) {
  if (key.contains('\u0000')) {
    throw const FormatException('Invalid binary KV key');
  }
  return Uint8List.fromList([type, ...utf8.encode(key), 0]);
}

class _Reader {
  _Reader(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  int offset = 0;

  void require(int count) {
    if (count < 0 || count > bytes.length - offset) {
      throw const FormatException('Truncated binary stats document');
    }
  }

  String string() {
    final start = offset;
    while (offset < bytes.length && bytes[offset] != 0) {
      offset++;
    }
    require(1);
    final value = utf8.decode(
      Uint8List.sublistView(bytes, start, offset),
      allowMalformed: true,
    );
    offset++;
    return value;
  }

  BinaryStatsNode object(
    String key, {
    bool root = false,
    int depth = 0,
    int? start,
    Uint8List? header,
  }) {
    if (depth > 64) {
      throw const FormatException('Binary stats nesting is too deep');
    }
    final objectStart = start ?? offset;
    final children = <BinaryStatsNode>[];
    int? terminator;
    while (offset < bytes.length) {
      final fieldStart = offset;
      final type = bytes[offset++];
      if (type == 8 || type == 11) {
        terminator = type;
        break;
      }
      final name = string();
      final nodeHeader = Uint8List.sublistView(bytes, fieldStart, offset);
      if (type == 0) {
        children.add(
          object(name, depth: depth + 1, start: fieldStart, header: nodeHeader),
        );
        continue;
      }
      Object? value;
      switch (type) {
        case 1:
          value = string();
        case 2:
          require(4);
          value = data.getInt32(offset, Endian.little);
          offset += 4;
        case 3:
          require(4);
          value = data.getFloat32(offset, Endian.little);
          offset += 4;
        case 4 || 6:
          require(4);
          value = data.getUint32(offset, Endian.little);
          offset += 4;
        case 5:
          require(2);
          final count = data.getUint16(offset, Endian.little);
          offset += 2;
          require(count * 2);
          value = String.fromCharCodes(
            List.generate(
              count,
              (i) => data.getUint16(offset + i * 2, Endian.little),
            ),
          );
          offset += count * 2;
        case 7:
          require(8);
          value =
              (BigInt.from(data.getUint32(offset + 4, Endian.little)) << 32) |
              BigInt.from(data.getUint32(offset, Endian.little));
          offset += 8;
        case 10:
          require(8);
          value = data.getInt64(offset, Endian.little);
          offset += 8;
        default:
          throw FormatException('Unsupported binary stats type: $type');
      }
      children.add(
        BinaryStatsNode._(
          name,
          type,
          value,
          const [],
          Uint8List.sublistView(bytes, fieldStart, offset),
          nodeHeader,
          null,
        ),
      );
    }
    if (!root && terminator == null) {
      throw const FormatException('Unterminated binary stats object');
    }
    return BinaryStatsNode._(
      key,
      0,
      null,
      List.unmodifiable(children),
      Uint8List.sublistView(bytes, objectStart, offset),
      header ?? Uint8List(0),
      terminator,
    );
  }
}
