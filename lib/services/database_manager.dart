import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/history.dart';

class DatabaseManager extends ChangeNotifier {
  static final DatabaseManager instance = DatabaseManager._();
  DatabaseManager._();

  Database? _db;
  final Map<String, String> _cache = {};
  bool _initialized = false;

  static const List<String> defaultKeys = [
    'audioMixingMode',
    'colorScheme',
    'enableBatteryTimeInfo',
    'enableNowPlayingNotification',
    'historyKeyCollectionsOrder',
    'searchHistory',
    'watchLater',
  ];

  Future<void> init() async {
    if (_initialized) return;
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;
    final supportDir = await getApplicationSupportDirectory();
    await Directory(supportDir.path).create(recursive: true);
    final dbPath = p.join(supportDir.path, 'aniflix_kv.db');

    _db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE IF NOT EXISTS kv_store (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      ),
    );

    final rows = await _db!.query('kv_store');
    for (final row in rows) {
      final k = row['key'] as String?;
      final v = row['value'] as String?;
      if (k != null && v != null) {
        _cache[k] = v;
      }
    }

    await _ensureDefaults();
    _initialized = true;
  }

  Future<void> _ensureDefaults() async {
    final defaultJson = await rootBundle.loadString('assets/defaultDatabaseValue.json');
    final Map<String, dynamic> defaults = jsonDecode(defaultJson) as Map<String, dynamic>;

    for (final entry in defaults.entries) {
      if (!_cache.containsKey(entry.key)) {
        await set(entry.key, entry.value.toString());
      }
    }

    // Legacy history migration if an imported/old 'history' key exists.
    final legacyHistory = _cache['history'];
    if (legacyHistory != null) {
      try {
        final List<dynamic> decoded = jsonDecode(legacyHistory) as List<dynamic>;
        final items = decoded
            .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        await migrateOldHistory(items);
        await delete('history');
      } catch (_) {}
    }

    // Clean unknown keys (mirrors Connect.tsx prepareData).
    final keys = _cache.keys.toList();
    for (final key in keys) {
      if (!defaults.containsKey(key) &&
          !key.startsWith('IGNORE_DEFAULT_DB_') &&
          !key.startsWith('historyItem:') &&
          !key.startsWith('nb:auth:')) {
        await delete(key);
      }
    }
  }

  String? getSync(String key) => _cache[key];

  Future<String?> get(String key) async {
    if (_cache.containsKey(key)) return _cache[key];
    final rows = await _db?.query(
      'kv_store',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows != null && rows.isNotEmpty) {
      final val = rows.first['value'] as String?;
      if (val != null) _cache[key] = val;
      return val;
    }
    return null;
  }

  Future<void> set(String key, String value) async {
    _cache[key] = value;
    await _db?.insert(
      'kv_store',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    notifyListeners();
  }

  Future<void> delete(String key) async {
    _cache.remove(key);
    await _db?.delete('kv_store', where: 'key = ?', whereArgs: [key]);
    notifyListeners();
  }

  List<String> getAllKeysSync() => _cache.keys.toList();

  Future<Map<String, String>> getDataForBackup() async {
    final orderRaw = (await get('historyKeyCollectionsOrder')) ?? '[]';
    final List<String> order =
        (jsonDecode(orderRaw) as List<dynamic>).map((e) => e.toString()).toList();
    final history = await toOldHistoryStructure(order);

    return {
      'audioMixingMode': (await get('audioMixingMode')) ?? 'auto',
      'colorScheme': (await get('colorScheme')) ?? 'auto',
      'enableBatteryTimeInfo': (await get('enableBatteryTimeInfo')) ?? 'false',
      'enableNowPlayingNotification': (await get('enableNowPlayingNotification')) ?? 'false',
      'history': jsonEncode(history.map((e) => e.toJson()).toList()),
      'searchHistory': (await get('searchHistory')) ?? '[]',
      'watchLater': (await get('watchLater')) ?? '[]',
    };
  }

  Future<List<HistoryItem>> toOldHistoryStructure(List<String> keyCollectionsOrder) async {
    final List<HistoryItem> history = [];
    for (final key in keyCollectionsOrder) {
      final data = await get(key);
      if (data == null || data.isEmpty) continue;
      try {
        history.add(HistoryItem.fromJson(jsonDecode(data) as Map<String, dynamic>));
      } catch (_) {}
    }
    return history;
  }

  Future<void> migrateOldHistory(List<HistoryItem> oldHistory) async {
    final List<String> keyOrder = [];
    for (final x in oldHistory) {
      final key =
          'historyItem:${x.title.trim()}:${x.isComics ?? false}:${x.isMovie ?? false}:${x.isNovel ?? false}';
      keyOrder.add(key);
      await set(key, jsonEncode(x.toJson()));
    }
    await set('historyKeyCollectionsOrder', jsonEncode(keyOrder));
  }
}
