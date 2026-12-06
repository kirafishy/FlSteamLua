import 'dart:convert';

import 'package:fl_steam_lua/features/patching/steamless_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults retain bind sections and disable the other file options', () {
    const options = SteamlessOptions();
    expect(options.arguments, ['--keepbind']);
    expect(options.toJson(), {
      'keepBind': true,
      'keepStub': false,
      'realign': false,
      'recalculateChecksum': false,
      'experimental': false,
    });
    expect(
      SteamlessOptions.fromJson(<String, Object?>{}).toJson(),
      options.toJson(),
    );
  });

  test(
    'copyWith enables and disables each CLI option without changing the original',
    () {
      const original = SteamlessOptions();
      final selected = original.copyWith(
        keepBind: false,
        keepStub: true,
        realign: true,
        recalculateChecksum: true,
        experimental: true,
      );
      expect(selected.arguments, [
        '--keepstub',
        '--realign',
        '--recalcchecksum',
        '--exp',
      ]);
      expect(original.arguments, ['--keepbind']);
      expect(selected.copyWith().toJson(), selected.toJson());
      expect(
        selected
            .copyWith(
              keepBind: true,
              keepStub: false,
              realign: false,
              recalculateChecksum: false,
              experimental: false,
            )
            .toJson(),
        original.toJson(),
      );
    },
  );

  test('persisted options round trip every true and false selection', () {
    const selected = SteamlessOptions(
      keepBind: false,
      keepStub: true,
      realign: true,
      recalculateChecksum: true,
      experimental: true,
    );
    final restored = SteamlessOptions.fromJson(
      jsonDecode(jsonEncode(selected)),
    );
    expect(restored.toJson(), selected.toJson());
    expect(restored.arguments, selected.arguments);
    final defaults = SteamlessOptions.fromJson(
      jsonDecode(jsonEncode(const SteamlessOptions())),
    );
    expect(defaults.toJson(), const SteamlessOptions().toJson());
  });

  test('persisted non-objects and non-boolean options are rejected', () {
    for (final invalid in [null, false, 1, 'options', <Object?>[]]) {
      expect(() => SteamlessOptions.fromJson(invalid), throwsFormatException);
    }
    for (final field in const SteamlessOptions().toJson().keys) {
      for (final invalid in [null, 0, 1, 'true', 'false', <Object?>[]]) {
        expect(
          () => SteamlessOptions.fromJson({field: invalid}),
          throwsFormatException,
          reason: '$field must be a JSON boolean',
        );
      }
    }
  });
}
