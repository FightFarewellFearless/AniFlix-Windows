import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/history.dart';
import '../models/watch_later.dart';

class DatabaseTransaction {
  final DatabaseManager _db;
  const DatabaseTransaction._(this._db);

  String? getSync(String key) => _db.getSync(key);
  Future<String?> get(String key) => _db.get(key);
  List<String> get historyKeys => _db.historyKeys;
  List<String> getAllKeysSync() => _db.getAllKeysSync();

  Future<void> set(String key, String value) => _db._setInternal(key, value);

  Future<void> setBatch(
    Map<String, String> entries, {
    List<String> deleteKeys = const [],
    bool notify = true,
  }) =>
      _db._setBatchInternal(entries, deleteKeys: deleteKeys, notify: notify);

  Future<void> delete(String key) => _db._deleteInternal(key);
  Future<void> clearAllHistory() => _db._clearAllHistoryInternal();
}

class DatabaseManager extends ChangeNotifier {
  static final DatabaseManager instance = DatabaseManager._();
  DatabaseManager._();

  Database? _db;
  final Map<String, String> _cache = {};
  final List<String> _historyOrder = [];
  final Map<String, int> _historyDates = {};
  bool _initialized = false;
  Future<void>? _activeWrite;

  /// Counts actual SQLite disk mutations executed during this session (useful for diagnostics/tests).
  int debugDiskWriteCount = 0;

  Future<T> _enqueue<T>(Future<T> Function() task) async {
    final prev = _activeWrite;
    final done = Completer<void>();
    _activeWrite = done.future;
    try {
      if (prev != null) {
        await prev;
      }
      return await task();
    } finally {
      if (identical(_activeWrite, done.future)) {
        _activeWrite = null;
      }
      done.complete();
    }
  }

  /// Waits for all queued database mutations to finish committing.
  Future<void> flush() async {
    while (_activeWrite != null) {
      await _activeWrite;
    }
  }

  /// Runs a read-modify-write block serialized against all other database writes.
  Future<T> mutate<T>(Future<T> Function(DatabaseTransaction tx) action) {
    return _enqueue(() => action(DatabaseTransaction._(this)));
  }

  static const List<String> defaultKeys = [
    'audioMixingMode',
    'colorScheme',
    'enableBatteryTimeInfo',
    'enableNowPlayingNotification',
    'historyKeyCollectionsOrder',
    'searchHistory',
    'watchLater',
  ];

  /// Ordered `historyItem:*` keys (newest `date` first), maintained in memory
  /// so we never have to rewrite a monolithic `historyKeyCollectionsOrder` JSON array to SSD.
  List<String> get historyKeys => List<String>.unmodifiable(_historyOrder);

  static String normalizeAudioMixingMode(String? raw) {
    switch (raw?.trim()) {
      case 'doNotMix':
        return 'doNotMix';
      case 'mixWithOthers':
      case 'mix':
        return 'mixWithOthers';
      case 'duckOthers':
      case 'duck':
        return 'duckOthers';
      case 'auto':
      default:
        return 'auto';
    }
  }

  static String normalizeColorScheme(String? raw) {
    switch (raw?.trim()) {
      case 'light':
        return 'light';
      case 'dark':
        return 'dark';
      case 'auto':
      default:
        return 'auto';
    }
  }

  static String normalizeBoolString(Object? raw, {bool fallback = false}) {
    if (raw is bool) return raw ? 'true' : 'false';
    final s = raw?.toString().trim().toLowerCase();
    if (s == 'true') return 'true';
    if (s == 'false') return 'false';
    return fallback ? 'true' : 'false';
  }

  String _normalizeValueForKey(String key, String value) {
    if (key == 'audioMixingMode') return normalizeAudioMixingMode(value);
    if (key == 'colorScheme') return normalizeColorScheme(value);
    if (key == 'enableBatteryTimeInfo' || key == 'enableNowPlayingNotification') {
      return normalizeBoolString(value);
    }
    return value;
  }

  static int _extractHistoryDate(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        return (decoded['date'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    return 0;
  }

  void _rebuildHistoryOrder({List<String>? legacyOrderHint}) {
    _historyOrder.clear();
    _historyDates.clear();

    final tieBreaker = <String, int>{};
    if (legacyOrderHint != null) {
      for (int i = 0; i < legacyOrderHint.length; i++) {
        tieBreaker.putIfAbsent(legacyOrderHint[i], () => i);
      }
    }

    for (final entry in _cache.entries) {
      if (entry.key.startsWith('historyItem:')) {
        _historyOrder.add(entry.key);
        _historyDates[entry.key] = _extractHistoryDate(entry.value);
      }
    }

    _historyOrder.sort((a, b) {
      final dateCmp = (_historyDates[b] ?? 0).compareTo(_historyDates[a] ?? 0);
      if (dateCmp != 0) return dateCmp;
      final idxA = tieBreaker[a];
      final idxB = tieBreaker[b];
      if (idxA != null && idxB != null) return idxA.compareTo(idxB);
      if (idxA != null) return -1;
      if (idxB != null) return 1;
      return a.compareTo(b);
    });
  }

  void _upsertHistoryOrderInMemory(String key, String value) {
    final newDate = _extractHistoryDate(value);
    final oldDate = _historyDates[key];
    _historyDates[key] = newDate;

    if (oldDate != null && oldDate == newDate && _historyOrder.contains(key)) {
      return;
    }

    _historyOrder.remove(key);
    int insertIdx = _historyOrder.length;
    for (int i = 0; i < _historyOrder.length; i++) {
      final existingDate = _historyDates[_historyOrder[i]] ?? 0;
      if (newDate >= existingDate) {
        insertIdx = i;
        break;
      }
    }
    _historyOrder.insert(insertIdx, key);
  }

  Future<void> init({
    String? customDbPath,
    Map<String, dynamic>? defaultsOverride,
  }) async {
    if (_initialized) return;
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;
    final String dbPath;
    if (customDbPath != null) {
      await Directory(p.dirname(customDbPath)).create(recursive: true);
      dbPath = customDbPath;
    } else {
      final supportDir = await getApplicationSupportDirectory();
      await Directory(supportDir.path).create(recursive: true);
      dbPath = p.join(supportDir.path, 'aniflix_kv.db');
    }

    _db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          try {
            // Switch from rollback DELETE journal + FULL fsync to append-only WAL
            // with NORMAL sync to eliminate per-write journal creation/deletion churn on SSDs.
            await db.rawQuery('PRAGMA journal_mode = WAL;');
            await db.execute('PRAGMA synchronous = NORMAL;');
            await db.execute('PRAGMA wal_autocheckpoint = 1000;');
            await db.execute('PRAGMA busy_timeout = 5000;');
          } catch (_) {}
        },
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE IF NOT EXISTS kv_store (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      ),
    );

    List<String>? legacyOrderHint;
    bool hasLegacyOrderRow = false;

    final rows = await _db!.query('kv_store');
    for (final row in rows) {
      final k = row['key'] as String?;
      final v = row['value'] as String?;
      if (k == null || v == null) continue;
      if (k == 'historyKeyCollectionsOrder') {
        hasLegacyOrderRow = true;
        try {
          legacyOrderHint =
              (jsonDecode(v) as List<dynamic>).map((e) => e.toString()).toList();
        } catch (_) {}
        continue;
      }
      _cache[k] = v;
    }

    _rebuildHistoryOrder(legacyOrderHint: legacyOrderHint);

    if (hasLegacyOrderRow) {
      await _db!.delete(
        'kv_store',
        where: 'key = ?',
        whereArgs: ['historyKeyCollectionsOrder'],
      );
    }

    await _ensureDefaults(defaultsOverride: defaultsOverride);
    _initialized = true;
  }

  Future<void> _ensureDefaults({Map<String, dynamic>? defaultsOverride}) async {
    final Map<String, dynamic> defaults;
    if (defaultsOverride != null) {
      defaults = defaultsOverride;
    } else {
      final defaultJson =
          await rootBundle.loadString('assets/defaultDatabaseValue.json');
      defaults = jsonDecode(defaultJson) as Map<String, dynamic>;
    }

    final toWrite = <String, String>{};
    final toDelete = <String>[];

    for (final entry in defaults.entries) {
      if (entry.key == 'historyKeyCollectionsOrder') continue;
      if (!_cache.containsKey(entry.key)) {
        toWrite[entry.key] =
            _normalizeValueForKey(entry.key, entry.value.toString());
      }
    }

    // Normalize legacy Windows-only audioMixingMode values ('mix'/'duck') to Android canonical values.
    final currentAudioMode = _cache['audioMixingMode'];
    if (currentAudioMode != null) {
      final normalized = normalizeAudioMixingMode(currentAudioMode);
      if (normalized != currentAudioMode) {
        toWrite['audioMixingMode'] = normalized;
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
        for (final x in items) {
          toWrite[x.storageKey] = jsonEncode(x.toJson());
        }
        toDelete.add('history');
      } catch (_) {}
    }

    // Clean unknown keys (mirrors Connect.tsx prepareData).
    final keys = _cache.keys.toList();
    for (final key in keys) {
      if (key == 'history') continue;
      if (!defaults.containsKey(key) &&
          !key.startsWith('IGNORE_DEFAULT_DB_') &&
          !key.startsWith('historyItem:') &&
          !key.startsWith('nb:auth:')) {
        toDelete.add(key);
      }
    }

    if (toWrite.isNotEmpty || toDelete.isNotEmpty) {
      await setBatch(toWrite, deleteKeys: toDelete, notify: false);
    }
  }

  String? getSync(String key) {
    if (key == 'historyKeyCollectionsOrder') {
      return jsonEncode(_historyOrder);
    }
    return _cache[key];
  }

  Future<String?> get(String key) async {
    if (key == 'historyKeyCollectionsOrder') {
      return jsonEncode(_historyOrder);
    }
    if (_cache.containsKey(key) || _initialized) return _cache[key];
    final rows = await _db?.query(
      'kv_store',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows != null && rows.isNotEmpty) {
      final val = rows.first['value'] as String?;
      if (val != null) {
        _cache[key] = val;
        if (key.startsWith('historyItem:')) {
          _upsertHistoryOrderInMemory(key, val);
        }
      }
      return val;
    }
    return null;
  }

  Future<void> set(String key, String value) {
    return _enqueue(() => _setInternal(key, value));
  }

  Future<void> _setInternal(String key, String value) async {
    if (key == 'historyKeyCollectionsOrder') {
      if (value.trim() == '[]') {
        await _clearAllHistoryInternal();
      }
      return;
    }

    final normalized = _normalizeValueForKey(key, value);
    // Short-circuit identical writes so unchanged values never touch SQLite or SSD.
    if (_cache[key] == normalized) return;

    _cache[key] = normalized;
    if (key.startsWith('historyItem:')) {
      _upsertHistoryOrderInMemory(key, normalized);
    }

    if (_db != null) {
      await _db!.insert(
        'kv_store',
        {'key': key, 'value': normalized},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      debugDiskWriteCount++;
    }
    notifyListeners();
  }

  /// Executes multiple inserts/updates and deletes inside a single SQLite transaction.
  Future<void> setBatch(
    Map<String, String> entries, {
    List<String> deleteKeys = const [],
    bool notify = true,
  }) {
    return _enqueue(
      () => _setBatchInternal(entries, deleteKeys: deleteKeys, notify: notify),
    );
  }

  Future<void> _setBatchInternal(
    Map<String, String> entries, {
    List<String> deleteKeys = const [],
    bool notify = true,
  }) async {
    final effectiveWrites = <String, String>{};
    bool rebuildHistory = false;

    for (final entry in entries.entries) {
      if (entry.key == 'historyKeyCollectionsOrder') continue;
      final normalized = _normalizeValueForKey(entry.key, entry.value);
      if (_cache[entry.key] != normalized) {
        _cache[entry.key] = normalized;
        effectiveWrites[entry.key] = normalized;
        if (entry.key.startsWith('historyItem:')) {
          rebuildHistory = true;
        }
      }
    }

    final effectiveDeletes = <String>[];
    for (final key in deleteKeys) {
      if (key == 'historyKeyCollectionsOrder') continue;
      if (_cache.containsKey(key)) {
        _cache.remove(key);
        effectiveDeletes.add(key);
        if (key.startsWith('historyItem:')) {
          rebuildHistory = true;
        }
      }
    }

    if (effectiveWrites.isEmpty && effectiveDeletes.isEmpty) return;

    if (rebuildHistory) {
      _rebuildHistoryOrder();
    }

    if (_db != null) {
      await _db!.transaction((txn) async {
        final batch = txn.batch();
        for (final entry in effectiveWrites.entries) {
          batch.insert(
            'kv_store',
            {'key': entry.key, 'value': entry.value},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        for (final key in effectiveDeletes) {
          batch.delete('kv_store', where: 'key = ?', whereArgs: [key]);
        }
        await batch.commit(noResult: true);
      });
      debugDiskWriteCount++;
    }

    if (notify) {
      notifyListeners();
    }
  }

  Future<void> delete(String key) {
    return _enqueue(() => _deleteInternal(key));
  }

  Future<void> _deleteInternal(String key) async {
    if (key == 'historyKeyCollectionsOrder') {
      await _clearAllHistoryInternal();
      return;
    }
    if (!_cache.containsKey(key)) return;

    _cache.remove(key);
    if (key.startsWith('historyItem:')) {
      _historyOrder.remove(key);
      _historyDates.remove(key);
    }

    if (_db != null) {
      await _db!.delete('kv_store', where: 'key = ?', whereArgs: [key]);
      debugDiskWriteCount++;
    }
    notifyListeners();
  }

  /// Clears all `historyItem:*` entries in a single SQLite statement instead of N transactions.
  Future<void> clearAllHistory() {
    return _enqueue(_clearAllHistoryInternal);
  }

  Future<void> _clearAllHistoryInternal() async {
    final hadHistory = _historyOrder.isNotEmpty ||
        _cache.keys.any((k) => k.startsWith('historyItem:'));
    if (!hadHistory) return;

    _cache.removeWhere((k, _) => k.startsWith('historyItem:'));
    _historyOrder.clear();
    _historyDates.clear();

    if (_db != null) {
      await _db!.delete(
        'kv_store',
        where: "key LIKE 'historyItem:%' OR key = 'historyKeyCollectionsOrder'",
      );
      debugDiskWriteCount++;
    }
    notifyListeners();
  }

  List<String> getAllKeysSync() => _cache.keys.toList();

  /// Produces a backup map 100% compatible with Android AniFlix (`d:\projects\aniflix`).
  Future<Map<String, String>> getDataForBackup() async {
    final history = await toOldHistoryStructure(_historyOrder);

    final rawWatchLater = getSync('watchLater') ?? '[]';
    List<WatchLaterItem> watchLaterList = [];
    try {
      watchLaterList = (jsonDecode(rawWatchLater) as List<dynamic>)
          .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {}

    final rawSearch = getSync('searchHistory') ?? '[]';
    List<String> searchList = [];
    try {
      searchList =
          (jsonDecode(rawSearch) as List<dynamic>).map((e) => e.toString()).toList();
    } catch (_) {}

    return {
      'audioMixingMode': normalizeAudioMixingMode(getSync('audioMixingMode')),
      'colorScheme': normalizeColorScheme(getSync('colorScheme')),
      'enableBatteryTimeInfo':
          normalizeBoolString(getSync('enableBatteryTimeInfo')),
      'enableNowPlayingNotification':
          normalizeBoolString(getSync('enableNowPlayingNotification')),
      'history': jsonEncode(history.map((e) => e.toJson()).toList()),
      'searchHistory': jsonEncode(searchList),
      'watchLater': jsonEncode(watchLaterList.map((e) => e.toJson()).toList()),
    };
  }

  /// Encodes backup payload identically to Android `Buffer.from(JSON.stringify(...), 'utf8').toString('base64')`.
  Future<String> exportBackupBase64() async {
    final data = await getDataForBackup();
    return base64Encode(utf8.encode(jsonEncode(data)));
  }

  /// Decodes a Base64 `.aniflix.txt` backup file (tolerating BOM, line wraps, and URL-safe Base64).
  static Map<String, dynamic> decodeBackupContent(String rawContent) {
    final cleaned = rawContent.replaceFirst('\uFEFF', '').trim();
    if (cleaned.isEmpty) {
      throw const FormatException('File backup kosong');
    }
    if (cleaned.startsWith('{')) {
      final decoded = jsonDecode(cleaned);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      throw const FormatException('Format JSON backup tidak valid');
    }
    final compactBase64 = cleaned
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    final normalizedBase64 = base64.normalize(compactBase64);
    final decodedJson = utf8.decode(base64Decode(normalizedBase64));
    final parsed = jsonDecode(decodedJson);
    if (parsed is! Map) {
      throw const FormatException('Struktur data backup tidak valid');
    }
    return Map<String, dynamic>.from(parsed);
  }

  static List<dynamic> _parseJsonListField(Object? field) {
    if (field == null) return const [];
    if (field is List) return field;
    final str = field.toString().trim();
    if (str.isEmpty) return const [];
    final decoded = jsonDecode(str);
    if (decoded is List) return decoded;
    throw const FormatException('Field daftar backup bukan array JSON');
  }

  /// Restores and merges a backup map (Android or Windows) non-destructively by newest `date`,
  /// matching Android `Setting.tsx` (`restoreHistoryOrWatchLater` & `restoreSearchHistory`)
  /// and committing everything in a single SQLite transaction.
  Future<void> restoreFromBackupMap(Map<String, dynamic> backup) async {
    final batchWrites = <String, String>{};

    if (backup['audioMixingMode'] != null) {
      batchWrites['audioMixingMode'] =
          normalizeAudioMixingMode(backup['audioMixingMode'].toString());
    }
    if (backup['colorScheme'] != null) {
      batchWrites['colorScheme'] =
          normalizeColorScheme(backup['colorScheme'].toString());
    }
    if (backup['enableBatteryTimeInfo'] != null) {
      batchWrites['enableBatteryTimeInfo'] =
          normalizeBoolString(backup['enableBatteryTimeInfo']);
    }
    if (backup['enableNowPlayingNotification'] != null) {
      batchWrites['enableNowPlayingNotification'] =
          normalizeBoolString(backup['enableNowPlayingNotification']);
    }

    if (backup['searchHistory'] != null) {
      final incomingSearch = _parseJsonListField(backup['searchHistory'])
          .map((e) => e.toString())
          .toList();
      List<String> currentSearch = [];
      try {
        currentSearch = (jsonDecode(getSync('searchHistory') ?? '[]') as List<dynamic>)
            .map((e) => e.toString())
            .toList();
      } catch (_) {}
      for (final val in incomingSearch.reversed) {
        final trimmed = val.trim();
        if (trimmed.isNotEmpty && !currentSearch.contains(trimmed)) {
          currentSearch.insert(0, trimmed);
        }
      }
      batchWrites['searchHistory'] = jsonEncode(currentSearch);
    }

    if (backup['watchLater'] != null) {
      final incomingWl = _parseJsonListField(backup['watchLater'])
          .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      List<WatchLaterItem> currentWl = [];
      try {
        currentWl = (jsonDecode(getSync('watchLater') ?? '[]') as List<dynamic>)
            .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {}

      for (final result in incomingWl) {
        final idx = currentWl.indexWhere(
          (val) =>
              val.title.trim() == result.title.trim() &&
              (val.isComics == true) == (result.isComics == true) &&
              (val.isMovie == true) == (result.isMovie == true) &&
              (val.isNovel == true) == (result.isNovel == true),
        );
        if (idx >= 0) {
          if (currentWl[idx].date > result.date) {
            continue;
          }
          currentWl.removeAt(idx);
        }
        currentWl.add(result);
      }
      currentWl.sort((a, b) => b.date.compareTo(a.date));
      batchWrites['watchLater'] =
          jsonEncode(currentWl.map((e) => e.toJson()).toList());
    }

    if (backup['history'] != null) {
      final incomingHistory = _parseJsonListField(backup['history'])
          .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final currentHistory = await toOldHistoryStructure(_historyOrder);

      for (final result in incomingHistory) {
        final idx = currentHistory.indexWhere(
          (val) =>
              val.title.trim() == result.title.trim() &&
              (val.isComics == true) == (result.isComics == true) &&
              (val.isMovie == true) == (result.isMovie == true) &&
              (val.isNovel == true) == (result.isNovel == true),
        );
        if (idx >= 0) {
          if (currentHistory[idx].date > result.date) {
            continue;
          }
          currentHistory.removeAt(idx);
        }
        currentHistory.add(result);
      }
      currentHistory.sort((a, b) => b.date.compareTo(a.date));
      for (final item in currentHistory) {
        batchWrites[item.storageKey] = jsonEncode(item.toJson());
      }
    }

    await setBatch(batchWrites);
  }

  Future<List<HistoryItem>> toOldHistoryStructure(
      List<String> keyCollectionsOrder) async {
    final List<HistoryItem> history = [];
    for (final key in keyCollectionsOrder) {
      final data = getSync(key) ?? await get(key);
      if (data == null || data.isEmpty) continue;
      try {
        history.add(HistoryItem.fromJson(jsonDecode(data) as Map<String, dynamic>));
      } catch (_) {}
    }
    return history;
  }

  Future<void> migrateOldHistory(List<HistoryItem> oldHistory) async {
    final writes = <String, String>{};
    for (final x in oldHistory) {
      writes[x.storageKey] = jsonEncode(x.toJson());
    }
    await setBatch(writes);
  }

  @visibleForTesting
  Future<void> closeForTest() async {
    await flush();
    await _db?.close();
    _db = null;
    _cache.clear();
    _historyOrder.clear();
    _historyDates.clear();
    _activeWrite = null;
    debugDiskWriteCount = 0;
    _initialized = false;
  }
}
