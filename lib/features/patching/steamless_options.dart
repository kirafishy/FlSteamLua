/// File-processing switches accepted by the official Steamless CLI.
final class SteamlessOptions {
  const SteamlessOptions({
    this.keepBind = true,
    this.keepStub = false,
    this.realign = false,
    this.recalculateChecksum = false,
    this.experimental = false,
  });

  /// Matches SteamAutoCrack's default of retaining the `.bind` section.
  final bool keepBind;
  final bool keepStub;
  final bool realign;
  final bool recalculateChecksum;
  final bool experimental;

  List<String> get arguments => [
    if (keepBind) '--keepbind',
    if (keepStub) '--keepstub',
    if (realign) '--realign',
    if (recalculateChecksum) '--recalcchecksum',
    if (experimental) '--exp',
  ];

  SteamlessOptions copyWith({
    bool? keepBind,
    bool? keepStub,
    bool? realign,
    bool? recalculateChecksum,
    bool? experimental,
  }) => SteamlessOptions(
    keepBind: keepBind ?? this.keepBind,
    keepStub: keepStub ?? this.keepStub,
    realign: realign ?? this.realign,
    recalculateChecksum: recalculateChecksum ?? this.recalculateChecksum,
    experimental: experimental ?? this.experimental,
  );

  Map<String, bool> toJson() => {
    'keepBind': keepBind,
    'keepStub': keepStub,
    'realign': realign,
    'recalculateChecksum': recalculateChecksum,
    'experimental': experimental,
  };

  factory SteamlessOptions.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Steamless options must be an object');
    }
    bool read(String key, bool defaultValue) {
      if (!value.containsKey(key)) return defaultValue;
      final option = value[key];
      if (option is! bool) {
        throw FormatException('Steamless option $key must be a boolean');
      }
      return option;
    }

    return SteamlessOptions(
      keepBind: read('keepBind', true),
      keepStub: read('keepStub', false),
      realign: read('realign', false),
      recalculateChecksum: read('recalculateChecksum', false),
      experimental: read('experimental', false),
    );
  }
}
