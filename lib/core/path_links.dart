import 'dart:io';

import 'package:path/path.dart' as p;

Future<bool> pathContainsLink(String path) async {
  final absolute = p.normalize(p.absolute(path));
  final root = p.rootPrefix(absolute);
  var current = root;
  for (final component in p.split(absolute.substring(root.length))) {
    if (component.isEmpty) continue;
    current = p.join(current, component);
    if (await FileSystemEntity.type(current, followLinks: false) ==
        FileSystemEntityType.link) {
      return true;
    }
  }
  return false;
}
