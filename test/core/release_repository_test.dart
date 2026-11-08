import 'package:fl_steam_lua/core/release_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps the host when normalizing a repository URL', () {
    final gitee = ReleaseRepository.parse(
      ' https://gitee.com/LoyDgIk/OpenSteamTool.git/ ',
    );
    expect(gitee.value, 'https://gitee.com/LoyDgIk/OpenSteamTool');
    expect(
      gitee.api().toString(),
      'https://gitee.com/api/v5/repos/LoyDgIk/OpenSteamTool',
    );
    expect(gitee.releases().queryParameters['direction'], 'desc');
    expect(gitee.rawBase, 'https://gitee.com/LoyDgIk/OpenSteamTool/raw');
    expect(ReleaseRepository.parse('owner/repo').host, RepositoryHost.github);
    expect(
      ReleaseRepository.parse('https://github.com/owner/repo.git').value,
      'owner/repo',
    );
  });

  test('rejects repository URL ambiguity at the input boundary', () {
    for (final value in [
      '',
      'owner',
      'owner/repo/tree/main',
      'gitee.com/owner/repo',
      'https://gitee.com.evil.test/owner/repo',
      'https://user@gitee.com/owner/repo',
      'http://gitee.com/owner/repo',
      'https://gitee.com:444/owner/repo',
      'https://gitee.com/owner/repo?x=1',
      'https://gitee.com/owner/repo#readme',
      'https://gitee.com/owner/%2Fother',
      'owner/..',
    ]) {
      expect(ReleaseRepository.tryParse(value), isNull, reason: value);
    }
  });

  test('asset validation is tied to both host and repository', () {
    final repo = ReleaseRepository.parse('https://gitee.com/owner/repo');
    expect(
      repo.ownsReleaseAsset(
        Uri.parse('https://gitee.com/owner/repo/releases/download/v1/core.zip'),
      ),
      isTrue,
    );
    for (final url in [
      'https://github.com/owner/repo/releases/download/v1/core.zip',
      'https://gitee.com/other/repo/releases/download/v1/core.zip',
      'https://gitee.com/owner/repo-other/releases/download/v1/core.zip',
      'https://gitee.com/owner/repo/archive/refs/tags/v1.zip',
      'https://gitee.com/owner/repo/releases/download/v1/%2Fother',
    ]) {
      expect(repo.ownsReleaseAsset(Uri.parse(url)), isFalse, reason: url);
    }
  });
}
