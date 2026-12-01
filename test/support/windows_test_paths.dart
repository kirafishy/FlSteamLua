import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' show GetShortPathName;

String shortPathWhenAvailable(String path) {
  if (!Platform.isWindows) return path;
  final source = path.toNativeUtf16();
  final destination = calloc<Uint16>(32768).cast<Utf16>();
  try {
    final length = GetShortPathName(source, destination, 32768);
    return length > 0 && length < 32768 ? destination.toDartString() : path;
  } finally {
    calloc.free(source);
    calloc.free(destination);
  }
}

String windowsPathAlias(String path) {
  if (!Platform.isWindows) return path;
  final shortened = shortPathWhenAvailable(path);
  if (shortened != path) return shortened;
  final drive = RegExp(r'^([A-Za-z]:)').firstMatch(path);
  if (drive == null) return path;
  final letter = drive.group(1)![0];
  final alternate = letter == letter.toUpperCase()
      ? letter.toLowerCase()
      : letter.toUpperCase();
  return '$alternate${path.substring(1)}';
}
