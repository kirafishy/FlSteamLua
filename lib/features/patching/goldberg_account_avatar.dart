import 'dart:io';
import 'dart:typed_data';

class GoldbergAccountAvatarException implements Exception {
  const GoldbergAccountAvatarException(this.code);

  final String code;

  @override
  String toString() => 'GoldbergAccountAvatarException($code)';
}

/// An account image using a filename recognized by Goldberg's local settings.
class GoldbergAccountAvatar {
  GoldbergAccountAvatar._(this.filename, this.bytes);

  factory GoldbergAccountAvatar.fromBytes(List<int> bytes) {
    if (bytes.length > maximumBytes) {
      throw const GoldbergAccountAvatarException('imageTooLarge');
    }
    final png =
        bytes.length >= _pngSignature.length &&
        _pngSignature.indexed.every((entry) => bytes[entry.$1] == entry.$2);
    final jpeg =
        bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    if (!png && !jpeg) {
      throw const GoldbergAccountAvatarException('invalidImage');
    }
    return GoldbergAccountAvatar._(
      png ? 'account_avatar.png' : 'account_avatar.jpg',
      Uint8List.fromList(bytes).asUnmodifiableView(),
    );
  }

  static const maximumBytes = 4 * 1024 * 1024;
  static const filenames = {
    'account_avatar.png',
    'account_avatar.jpg',
    'account_avatar.jpeg',
  };
  static const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10];

  final String filename;
  final Uint8List bytes;

  static Future<GoldbergAccountAvatar> fromFile(String path) async {
    final file = File(path);
    if (await file.length() > maximumBytes) {
      throw const GoldbergAccountAvatarException('imageTooLarge');
    }
    return GoldbergAccountAvatar.fromBytes(await file.readAsBytes());
  }
}
