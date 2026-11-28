import 'dart:io';

Future<Directory> renameDirectoryWithRetry(
  Directory source,
  String destination,
) async {
  // Windows can briefly deny a rename while another process is reading the
  // directory. Keep promotion atomic and let persistent failures reach rollback.
  const delays = [40, 80, 160, 240, 320];
  for (var attempt = 0; ; attempt++) {
    try {
      return await source.rename(destination);
    } on FileSystemException catch (error) {
      if (!Platform.isWindows ||
          !const {5, 32, 33}.contains(error.osError?.errorCode) ||
          attempt == delays.length) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: delays[attempt]));
    }
  }
}
