part of 'local_toml_builder.dart';

// RTTI lookup follows steam-monitor/tools/resolve_ipc.py at 286a417a22357489.
// Wire constants are read from the DLL because they change across builds.
const _ipcInterfaces = <_IpcInterfaceSpec>[
  _IpcInterfaceSpec('IClientUser', 1, '.?AVIClientUserMap@@', [
    _IpcMethodSpec('GetSteamID', 10, 0),
    _IpcMethodSpec('GetAppOwnershipTicketExtendedData', 105, 2),
    _IpcMethodSpec('RequestEncryptedAppTicket', 120, 2),
    _IpcMethodSpec('GetEncryptedAppTicket', 121, 1),
  ]),
  _IpcInterfaceSpec('IClientUtils', 4, '.?AVIClientUtilsMap@@', [
    _IpcMethodSpec('GetAppID', 19, 0),
    _IpcMethodSpec('GetAPICallResult', 24, 3),
  ]),
];

class _IpcInterfaceSpec {
  const _IpcInterfaceSpec(this.name, this.id, this.typeName, this.methods);
  final String name;
  final int id;
  final String typeName;
  final List<_IpcMethodSpec> methods;
}

class _IpcMethodSpec {
  const _IpcMethodSpec(this.name, this.index, this.argc);
  final String name;
  final int index;
  final int argc;
}

class _IpcResolution {
  const _IpcResolution(this.interfaces);
  final Map<String, _IpcInterfaceResolution> interfaces;
}

class _IpcInterfaceResolution {
  const _IpcInterfaceResolution({
    required this.vtableRva,
    required this.methods,
  });
  final int vtableRva;
  final Map<String, _IpcMethodResolution> methods;
}

class _IpcMethodResolution {
  const _IpcMethodResolution({
    required this.wrapperRva,
    required this.funcHash,
    required this.fencepost,
  });
  final int wrapperRva;
  final int funcHash;
  final int fencepost;
}

_IpcResolution _resolveSteamIpc(_PeImage image) {
  final reader = _IpcImageReader(image);
  final interfaces = <String, _IpcInterfaceResolution>{};
  for (final spec in _ipcInterfaces) {
    final type = reader.typeDescriptor(spec);
    final vtable = reader.vtable(spec, type);
    final methods = <String, _IpcMethodResolution>{};
    for (final method in spec.methods) {
      final pointer = reader.u64(vtable + method.index * 8);
      if (pointer == null) {
        throw FormatException(
          'IPC ${spec.name} slot ${method.index} is unreadable',
        );
      }
      final wrapper = pointer - image.imageBase;
      final function = image.functions
          .where((item) => item.begin == wrapper)
          .firstOrNull;
      if (function == null) {
        throw FormatException(
          'IPC wrapper ${method.name} is not a function entry',
        );
      }
      methods[method.name] = reader.wireConstants(method, function);
    }
    interfaces[spec.name] = _IpcInterfaceResolution(
      vtableRva: vtable,
      methods: methods,
    );
  }
  return _IpcResolution(interfaces);
}

class _IpcImageReader {
  _IpcImageReader(this.image) : data = ByteData.sublistView(image.bytes);
  final _PeImage image;
  final ByteData data;

  Iterable<_PeSection> get dataSections => image.sections.where(
    (section) => section.name == '.rdata' || section.name == '.data',
  );

  int? _offset(int rva, int width) {
    final start = image.rvaToOffset(rva);
    final last = image.rvaToOffset(rva + width - 1);
    return start != null && last == start + width - 1 ? start : null;
  }

  int? u64(int rva) {
    final offset = _offset(rva, 8);
    return offset == null ? null : data.getUint64(offset, Endian.little);
  }

  int typeDescriptor(_IpcInterfaceSpec spec) {
    final name = Uint8List.fromList([...spec.typeName.codeUnits, 0]);
    final candidates = <int>{};
    for (final section in dataSections) {
      final end = section.rawOffset + section.rawSize;
      for (var at = section.rawOffset + 16; at + name.length <= end; at++) {
        if (_ipcMatches(image.bytes, at, name)) {
          candidates.add(section.virtualAddress + at - section.rawOffset - 16);
        }
      }
    }
    if (candidates.length != 1) {
      throw FormatException(
        'IPC ${spec.name} has ${candidates.length} RTTI type descriptors',
      );
    }
    return candidates.single;
  }

  int vtable(_IpcInterfaceSpec spec, int typeRva) {
    final locators = <int>{};
    for (final section in dataSections) {
      final end = section.rawOffset + section.rawSize;
      for (var at = section.rawOffset; at + 24 <= end; at += 4) {
        if (data.getUint32(at, Endian.little) == 1 &&
            data.getUint32(at + 12, Endian.little) == typeRva) {
          locators.add(
            image.imageBase + section.virtualAddress + at - section.rawOffset,
          );
        }
      }
    }
    final candidates = <int>{};
    for (final section in dataSections) {
      final end = section.rawOffset + section.rawSize;
      for (var at = section.rawOffset; at + 16 <= end; at += 8) {
        if (locators.contains(data.getUint64(at, Endian.little))) {
          candidates.add(section.virtualAddress + at - section.rawOffset + 8);
        }
      }
    }
    if (candidates.length != 1) {
      throw FormatException(
        'IPC ${spec.name} has ${candidates.length} vtable candidates',
      );
    }
    return candidates.single;
  }

  _IpcMethodResolution wireConstants(
    _IpcMethodSpec method,
    _PeFunction function,
  ) {
    final start = image.rvaToOffset(function.begin)!;
    final limit = function.end < function.begin + 0x400
        ? function.end
        : function.begin + 0x400;
    final end = image.rvaToOffset(limit - 1)! + 1;
    final appends = <_IpcAppend>[];
    for (var at = start; at + 6 <= end; at++) {
      final append = _appendAt(at, end, function.begin + at - start);
      if (append != null) appends.add(append);
    }
    if (appends.length != 2 ||
        appends[0].target != appends[1].target ||
        appends[0].buffer != appends[1].buffer) {
      throw FormatException(
        'IPC wrapper ${method.name} requires two matching four-byte appends',
      );
    }
    return _IpcMethodResolution(
      wrapperRva: function.begin,
      funcHash: appends[0].value,
      fencepost: appends[1].value,
    );
  }

  _IpcAppend? _appendAt(int start, int end, int rva) {
    // mov r8d,4; mov dword ptr [stack],imm32; lea rdx,[same stack];
    // lea rcx,[buffer]; call append. The two supported forms use rbp or rsp.
    final bytes = image.bytes;
    if (!_ipcMatches(bytes, start, const [0x41, 0xb8, 4, 0, 0, 0])) return null;
    var at = start + 6;
    final bool rsp;
    final int slot, value;
    if (at + 7 <= end && _ipcMatches(bytes, at, const [0xc7, 0x45])) {
      rsp = false;
      slot = data.getInt8(at + 2);
      value = data.getUint32(at + 3, Endian.little);
      at += 7;
      if (at + 4 > end ||
          !_ipcMatches(bytes, at, const [0x48, 0x8d, 0x55]) ||
          data.getInt8(at + 3) != slot) {
        return null;
      }
      at += 4;
    } else if (at + 11 <= end &&
        _ipcMatches(bytes, at, const [0xc7, 0x84, 0x24])) {
      rsp = true;
      slot = data.getInt32(at + 3, Endian.little);
      value = data.getUint32(at + 7, Endian.little);
      at += 11;
      if (at + 8 > end ||
          !_ipcMatches(bytes, at, const [0x48, 0x8d, 0x94, 0x24]) ||
          data.getInt32(at + 4, Endian.little) != slot) {
        return null;
      }
      at += 8;
    } else {
      return null;
    }
    final int buffer;
    if (!rsp &&
        at + 4 <= end &&
        _ipcMatches(bytes, at, const [0x48, 0x8d, 0x4d])) {
      buffer = data.getInt8(at + 3);
      at += 4;
    } else if (rsp &&
        at + 5 <= end &&
        _ipcMatches(bytes, at, const [0x48, 0x8d, 0x4c, 0x24])) {
      buffer = data.getInt8(at + 4);
      at += 5;
    } else {
      return null;
    }
    if (at + 5 > end || bytes[at] != 0xe8) return null;
    final target = rva + at - start + 5 + data.getInt32(at + 1, Endian.little);
    if (!image.sections.any(
      (section) =>
          section.name == '.text' &&
          target >= section.virtualAddress &&
          target < section.virtualAddress + section.rawSize,
    )) {
      return null;
    }
    return _IpcAppend(value, target, (rsp, buffer));
  }
}

class _IpcAppend {
  const _IpcAppend(this.value, this.target, this.buffer);
  final int value;
  final int target;
  final (bool, int) buffer;
}

bool _ipcMatches(Uint8List bytes, int offset, List<int> expected) {
  if (offset + expected.length > bytes.length) return false;
  for (var index = 0; index < expected.length; index++) {
    if (bytes[offset + index] != expected[index]) return false;
  }
  return true;
}

String _ipcToml(String sha, _IpcResolution resolution) {
  final output = StringBuffer()
    ..writeln('# Generated locally by FlSteamLua')
    ..writeln('# Temporary signatures for Steam steamclient $sha')
    ..writeln();
  for (final interface in _ipcInterfaces) {
    final result = resolution.interfaces[interface.name]!;
    output
      ..writeln('[${interface.name}]')
      ..writeln('interface_id = ${interface.id}')
      ..writeln('vtable_rva = "${_hex(result.vtableRva)}"')
      ..writeln();
    for (final method in interface.methods) {
      final resolved = result.methods[method.name]!;
      output
        ..writeln('[${interface.name}.${method.name}]')
        ..writeln('method_index = ${method.index}')
        ..writeln('funcHash = "${_hex32(resolved.funcHash)}"')
        ..writeln('wrapper_rva = "${_hex(resolved.wrapperRva)}"')
        ..writeln('fencepost = "${_hex32(resolved.fencepost)}"')
        ..writeln('argc = ${method.argc}')
        ..writeln();
    }
  }
  return output.toString();
}
