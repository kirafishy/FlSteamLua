import 'dart:convert';
import 'dart:io';

import '../../core/app_paths.dart';
import 'ticket_authorization.dart';

class TicketAuthorizationRecord {
  const TicketAuthorizationRecord({
    required this.appId,
    required this.gameName,
    required this.steamId,
    required this.source,
    required this.appliedAt,
    required this.identitySynchronized,
    this.formatVersion,
    this.ticketCreatedAt,
    this.ticketExpiresAt,
    this.steamAccount,
  });

  final int appId;
  final String gameName;
  final String steamId;
  final AuthorizationTicketSource source;
  final DateTime appliedAt;
  final bool identitySynchronized;
  final String? formatVersion;
  final DateTime? ticketCreatedAt;
  final DateTime? ticketExpiresAt;
  final String? steamAccount;

  Map<String, Object?> toJson() => {
    'appId': appId,
    'gameName': gameName,
    'steamId': steamId,
    'source': source.name,
    'appliedAt': appliedAt.toUtc().toIso8601String(),
    'identitySynchronized': identitySynchronized,
    'formatVersion': formatVersion,
    'ticketCreatedAt': ticketCreatedAt?.toUtc().toIso8601String(),
    'ticketExpiresAt': ticketExpiresAt?.toUtc().toIso8601String(),
    'steamAccount': steamAccount,
  };

  factory TicketAuthorizationRecord.fromJson(Map<String, dynamic> json) {
    final source = AuthorizationTicketSource.values.firstWhere(
      (value) => value.name == json['source'],
      orElse: () => throw const FormatException('Invalid authorization record'),
    );
    final appliedAt = _dateTime(json['appliedAt']);
    final ticketCreatedAt = _optionalDateTime(json['ticketCreatedAt']);
    final ticketExpiresAt = _optionalDateTime(json['ticketExpiresAt']);
    if (json['appId'] is! int ||
        json['gameName'] is! String ||
        json['steamId'] is! String ||
        json['identitySynchronized'] is! bool ||
        json['formatVersion'] != null && json['formatVersion'] is! String ||
        json['steamAccount'] != null && json['steamAccount'] is! String) {
      throw const FormatException('Invalid authorization record');
    }
    return TicketAuthorizationRecord(
      appId: json['appId'] as int,
      gameName: json['gameName'] as String,
      steamId: json['steamId'] as String,
      source: source,
      appliedAt: appliedAt,
      identitySynchronized: json['identitySynchronized'] as bool,
      formatVersion: json['formatVersion'] as String?,
      ticketCreatedAt: ticketCreatedAt,
      ticketExpiresAt: ticketExpiresAt,
      steamAccount: json['steamAccount'] as String?,
    );
  }

  static DateTime _dateTime(Object? value) {
    if (value is! String) {
      throw const FormatException('Invalid authorization record');
    }
    return DateTime.parse(value).toUtc();
  }

  static DateTime? _optionalDateTime(Object? value) =>
      value == null ? null : _dateTime(value);
}

class TicketAuthorizationRecordStore {
  TicketAuthorizationRecordStore({required this.paths, this.maxRecords = 100})
    : assert(maxRecords > 0);

  final AppPaths paths;
  final int maxRecords;

  File get _file => File(paths.file('data/authorization-records.json'));

  Future<List<TicketAuthorizationRecord>> load() async {
    if (!await _file.exists()) return [];
    final value = jsonDecode(await _file.readAsString(encoding: utf8));
    if (value is! Map || value['version'] != 1 || value['records'] is! List) {
      throw const FormatException('Invalid authorization record file');
    }
    return [
      for (final record in value['records'] as List)
        TicketAuthorizationRecord.fromJson(
          record is Map<String, dynamic>
              ? record
              : throw const FormatException('Invalid authorization record'),
        ),
    ];
  }

  Future<void> add(TicketAuthorizationRecord record) async {
    final records = await load()
      ..insert(0, record);
    await _write(records.take(maxRecords).toList(growable: false));
  }

  Future<void> _write(List<TicketAuthorizationRecord> records) async {
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.$pid.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'records': [for (final record in records) record.toJson()],
        }),
        encoding: utf8,
        flush: true,
      );
      await temporary.rename(_file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
