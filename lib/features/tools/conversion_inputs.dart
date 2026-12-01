import 'dart:io';

import 'package:path/path.dart' as p;

/// A selected file and its output path relative to the selected folder.
class ConversionInput {
  const ConversionInput({
    required this.path,
    required this.relativePath,
    this.rootDirectory,
  });

  final String path;
  final String relativePath;
  final String? rootDirectory;
}

/// Expands file and folder selections once, without following filesystem links.
/// Folder contents retain their relative layout in the destination.
Future<List<ConversionInput>> resolveConversionInputs(
  Iterable<String> paths, {
  required Set<String> extensions,
  String? outputDirectory,
}) async {
  final inputs = <ConversionInput>[];
  final seen = <String>{};
  final destination = outputDirectory == null
      ? null
      : _pathIdentity(outputDirectory);

  void add(String path, String relativePath, {String? rootDirectory}) {
    if (!extensions.contains(p.extension(path).toLowerCase())) return;
    if (seen.add(_pathIdentity(path))) {
      inputs.add(
        ConversionInput(
          path: path,
          relativePath: relativePath,
          rootDirectory: rootDirectory,
        ),
      );
    }
  }

  for (final selected in paths) {
    final path = p.normalize(p.absolute(selected));
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      add(path, p.basename(path));
      continue;
    }
    if (type == FileSystemEntityType.link) continue;
    if (type != FileSystemEntityType.directory) {
      throw FileSystemException('conversion_source_missing', path);
    }
    final root = _pathIdentity(path);
    // A destination nested inside the selected root must not become a new input.
    // A parent/same folder is still usable; per-file collision checks apply.
    final excluded = destination != null && p.isWithin(root, destination)
        ? destination
        : null;
    Future<void> visit(Directory directory) async {
      final entries = await directory.list(followLinks: false).toList();
      entries.sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        final identity = _pathIdentity(entry.path);
        if (excluded != null &&
            (identity == excluded || p.isWithin(excluded, identity))) {
          continue;
        }
        if (entry is Directory) {
          await visit(entry);
        } else if (entry is File) {
          add(
            entry.path,
            p.relative(entry.path, from: path),
            rootDirectory: path,
          );
        }
      }
    }

    await visit(Directory(path));
  }
  return inputs;
}

String _pathIdentity(String path) {
  final normalized = p.normalize(p.absolute(path));
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}
