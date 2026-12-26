import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/watch_later.dart';
import 'database_manager.dart';
import 'sync_crypto.dart';
import 'sync_merge.dart';

const String kDefaultSyncBaseUrl = 'https://vortexbridge.pirles.my.id/api/sync';
const String kSyncConfigKey = 'IGNORE_DEFAULT_DB_sync_config';
const String kSyncMetaKey = 'IGNORE_DEFAULT_DB_sync_meta';

enum SyncStatus { unlinked, idle, syncing, error }

class SyncResultSummary {
  final bool ok;
  final bool upToDate;
  final bool reseeded;
  final int historyCount;
  final int watchLaterCount;
  final int searchCount;
  final String? errorMessage;

  const SyncResultSummary({
    required this.ok,
    this.upToDate = false,
    this.reseeded = false,
    this.historyCount = 0,
    this.watchLaterCount = 0,
    this.searchCount = 0,
    this.errorMessage,
  });
}

class HostPairingSession {
  final String code;
  final String formattedCode;
  final String pairingId;
  final int expiresAt;

  const HostPairingSession({
    required this.code,
    required this.formattedCode,
    required this.pairingId,
    required this.expiresAt,
  });
}

class PairingConflictPreview {
  final SyncRoomCredentials creds;
  final int remoteRevision;
  final SyncPayloadV1 remotePayload;
  final bool remoteRepaired;
  final SyncPayloadCounts localCounts;
  final SyncPayloadCounts remoteCounts;
  final int serverTime;

  const PairingConflictPreview({
    required this.creds,
    required this.remoteRevision,
    required this.remotePayload,
    this.remoteRepaired = false,
    required this.localCounts,
    required this.remoteCounts,
    required this.serverTime,
  });
}

class PreviewPairingJoinResult {
  final bool autoCompleted;
  final SyncResultSummary? result;
  final InitialSyncChoice? mode;
  final PairingConflictPreview? preview;

  const PreviewPairingJoinResult.autoCompleted({
    required this.result,
    required this.mode,
  })  : autoCompleted = true,
        preview = null;

  const PreviewPairingJoinResult.conflict({required this.preview})
      : autoCompleted = false,
        result = null,
        mode = null;
}

class _SyncHttpException implements Exception {
  final int status;
  final String code;
  final String message;
  final Map<String, dynamic> body;

  const _SyncHttpException({
    required this.status,
    required this.code,
    required this.message,
    this.body = const {},
  });
}

class SyncService extends ChangeNotifier {
  static final SyncService instance = SyncService._();
  SyncService._();

  static const int _foregroundCooldownMs = 45000;
  static const Duration _mutationDebounce = Duration(seconds: 4);
  static const int _maxConflictRetries = 3;
  static const Duration _requestTimeout = Duration(seconds: 15);

  String _baseUrl = kDefaultSyncBaseUrl;
  http.Client _client = http.Client();
  VoidCallback? _onThemeChanged;

  SyncConfig? _config;
  SyncMeta _meta = SyncMeta();
  bool _initialized = false;
  SyncStatus _status = SyncStatus.unlinked;
  String? _errorMessage;
  int _clockOffsetMs = 0;
  Future<SyncResultSummary>? _inFlightSync;
  int _lastForegroundCheckAt = 0;
  Timer? _debounceTimer;
  final Map<String, int> _pendingHistoryUpdatedAt = {};
  int _mutationSeq = 0;
  bool _preInitDirty = false;

  bool get isLinked => _config != null;
  SyncStatus get status => _config == null ? SyncStatus.unlinked : _status;
  int? get lastSyncAt => _config?.lastSyncAt;
  int get lastRevision => _config?.lastRevision ?? 0;
  bool get autoSync => _config?.autoSync ?? true;
  SyncScopes get scopes => _config?.scopes ?? const SyncScopes();
  bool get dirty => (_config?.dirty ?? false) || _pendingHistoryUpdatedAt.isNotEmpty;
  String? get errorMessage => _errorMessage;

  @visibleForTesting
  void configureForTest({
    String? baseUrl,
    http.Client? client,
    VoidCallback? onThemeChanged,
  }) {
    if (baseUrl != null) _baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (client != null) _client = client;
    _onThemeChanged = onThemeChanged;
    _config = null;
    _meta = SyncMeta();
    _initialized = false;
    _status = SyncStatus.unlinked;
    _errorMessage = null;
    _clockOffsetMs = 0;
    _inFlightSync = null;
    _lastForegroundCheckAt = 0;
    _mutationSeq = 0;
    _preInitDirty = false;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingHistoryUpdatedAt.clear();
  }

  void _bumpMutationSeq() {
    _mutationSeq++;
    if (!_initialized) {
      _preInitDirty = true;
    }
  }

  int _nowServerMs() => DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;

  void _updateClockOffset(Object? serverTime) {
    if (serverTime is num && serverTime.isFinite && serverTime > 0) {
      _clockOffsetMs = serverTime.toInt() - DateTime.now().millisecondsSinceEpoch;
      if (_config != null) {
        _config!.clockOffsetMs = _clockOffsetMs;
      }
    }
  }

  Future<void> init({VoidCallback? onThemeChanged}) async {
    if (onThemeChanged != null) {
      _onThemeChanged = onThemeChanged;
    }
    if (_initialized) return;

    final db = DatabaseManager.instance;
    final rawConfig = db.getSync(kSyncConfigKey);
    final rawMeta = db.getSync(kSyncMetaKey);

    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawConfig);
        if (decoded is Map &&
            decoded['roomId'] is String &&
            decoded['writeToken'] is String &&
            decoded['masterKey'] is String) {
          _config = SyncConfig.fromJson(Map<String, dynamic>.from(decoded));
          _clockOffsetMs = _config!.clockOffsetMs;
          _status = SyncStatus.idle;
        }
      } catch (_) {
        _config = null;
        _status = SyncStatus.unlinked;
      }
    }

    SyncMeta loadedMeta = SyncMeta();
    if (rawMeta != null && rawMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map) {
          loadedMeta = SyncMeta.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        loadedMeta = SyncMeta();
      }
    }

    // Preserve mutations recorded before init() finished loading persisted sync metadata.
    final preInit = _meta;
    ({Map<String, int> updatedAt, Map<String, int> tombstones, int clearedAllAt})
        mergeMetaSection(
      Map<String, int> baseUpdated,
      Map<String, int> baseTombstones,
      int baseCleared,
      Map<String, int> incUpdated,
      Map<String, int> incTombstones,
      int incCleared,
    ) {
      final clearedAllAt = baseCleared > incCleared ? baseCleared : incCleared;
      final updatedAt = Map<String, int>.from(baseUpdated);
      final tombstones = Map<String, int>.from(baseTombstones);
      for (final entry in incUpdated.entries) {
        final prev = updatedAt[entry.key] ?? 0;
        final next = entry.value > prev ? entry.value : prev;
        updatedAt[entry.key] = next;
        if ((tombstones[entry.key] ?? 0) <= next) {
          tombstones.remove(entry.key);
        }
      }
      for (final entry in incTombstones.entries) {
        final prev = tombstones[entry.key] ?? 0;
        final next = entry.value > prev ? entry.value : prev;
        tombstones[entry.key] = next;
        if ((updatedAt[entry.key] ?? 0) <= next) {
          updatedAt.remove(entry.key);
        }
      }
      return (updatedAt: updatedAt, tombstones: tombstones, clearedAllAt: clearedAllAt);
    }

    final mergedHist = mergeMetaSection(
      loadedMeta.historyUpdatedAt,
      loadedMeta.historyTombstones,
      loadedMeta.historyClearedAllAt,
      preInit.historyUpdatedAt,
      preInit.historyTombstones,
      preInit.historyClearedAllAt,
    );
    final mergedWl = mergeMetaSection(
      loadedMeta.watchLaterUpdatedAt,
      loadedMeta.watchLaterTombstones,
      loadedMeta.watchLaterClearedAllAt,
      preInit.watchLaterUpdatedAt,
      preInit.watchLaterTombstones,
      preInit.watchLaterClearedAllAt,
    );
    final mergedSearch = mergeMetaSection(
      loadedMeta.searchUpdatedAt,
      loadedMeta.searchTombstones,
      loadedMeta.searchClearedAllAt,
      preInit.searchUpdatedAt,
      preInit.searchTombstones,
      preInit.searchClearedAllAt,
    );
    final mergedSettings = Map<String, int>.from(loadedMeta.settingsUpdatedAt);
    for (final entry in preInit.settingsUpdatedAt.entries) {
      final prev = mergedSettings[entry.key] ?? 0;
      if (entry.value > prev) {
        mergedSettings[entry.key] = entry.value;
      }
    }

    _meta = SyncMeta(
      historyUpdatedAt: mergedHist.updatedAt,
      historyTombstones: mergedHist.tombstones,
      historyClearedAllAt: mergedHist.clearedAllAt,
      watchLaterUpdatedAt: mergedWl.updatedAt,
      watchLaterTombstones: mergedWl.tombstones,
      watchLaterClearedAllAt: mergedWl.clearedAllAt,
      searchUpdatedAt: mergedSearch.updatedAt,
      searchTombstones: mergedSearch.tombstones,
      searchClearedAllAt: mergedSearch.clearedAllAt,
      settingsUpdatedAt: mergedSettings,
    );

    _initialized = true;
    if (_preInitDirty && _config != null) {
      _preInitDirty = false;
      _config!.dirty = true;
      unawaited(_persistState());
      if (_config!.autoSync) {
        _scheduleDebouncedSync();
      }
    }
    notifyListeners();
  }

  Future<void> _persistState() async {
    await DatabaseManager.instance.mutate((tx) async {
      final entries = <String, String>{
        kSyncMetaKey: jsonEncode(_meta.toJson()),
      };
      final deletes = <String>[];
      if (_config != null) {
        entries[kSyncConfigKey] = jsonEncode(_config!.toJson());
      } else {
        deletes.add(kSyncConfigKey);
      }
      await tx.setBatch(entries, deleteKeys: deletes, notify: false);
    });
  }

  bool _flushPendingHistoryTimestamps() {
    if (_pendingHistoryUpdatedAt.isEmpty) return false;
    for (final entry in _pendingHistoryUpdatedAt.entries) {
      final prev = _meta.historyUpdatedAt[entry.key] ?? 0;
      final next = entry.value > prev ? entry.value : prev;
      _meta.historyUpdatedAt[entry.key] = next;
      if ((_meta.historyTombstones[entry.key] ?? 0) <= next) {
        _meta.historyTombstones.remove(entry.key);
      }
    }
    _pendingHistoryUpdatedAt.clear();
    if (_config != null) _config!.dirty = true;
    return true;
  }

  void _clearDebounceTimer() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void _scheduleDebouncedSync() {
    _clearDebounceTimer();
    if (_config == null || !_config!.autoSync) return;
    _debounceTimer = Timer(_mutationDebounce, () {
      _debounceTimer = null;
      if (_config != null && _config!.autoSync) {
        unawaited(syncNow());
      }
    });
  }

  void _markDirty({bool schedule = true}) {
    if (_config == null) return;
    _config!.dirty = true;
    notifyListeners();
    if (schedule) _scheduleDebouncedSync();
  }

  // Called by playback and list mutators so sync timestamps stay decoupled from UI display date.
  void recordHistoryMutation(String canonicalKey, {bool isProgressOnly = false}) {
    _bumpMutationSeq();
    final ts = _nowServerMs();
    if (isProgressOnly) {
      // Keep progress-only timestamps in memory during playback to avoid extra SQLite writes.
      _pendingHistoryUpdatedAt[canonicalKey] = ts;
      if (_config != null) _config!.dirty = true;
      return;
    }
    _pendingHistoryUpdatedAt.remove(canonicalKey);
    _meta.historyUpdatedAt[canonicalKey] = ts;
    _meta.historyTombstones.remove(canonicalKey);
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordHistoryDeletion(String canonicalKey) {
    _bumpMutationSeq();
    final ts = _nowServerMs();
    _pendingHistoryUpdatedAt.remove(canonicalKey);
    _meta.historyUpdatedAt.remove(canonicalKey);
    _meta.historyTombstones[canonicalKey] = ts;
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordHistoryClearAll() {
    _bumpMutationSeq();
    final ts = _nowServerMs();
    _pendingHistoryUpdatedAt.clear();
    if (ts > _meta.historyClearedAllAt) {
      _meta.historyClearedAllAt = ts;
    }
    _meta.historyUpdatedAt.clear();
    _meta.historyTombstones.clear();
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordWatchLaterUpsert(WatchLaterItem item) {
    _bumpMutationSeq();
    final key = SyncMerge.canonicalMediaKey(
      title: item.title,
      isComics: item.isComics,
      isMovie: item.isMovie,
      isNovel: item.isNovel,
    );
    final ts = _nowServerMs();
    _meta.watchLaterUpdatedAt[key] = ts;
    _meta.watchLaterTombstones.remove(key);
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordWatchLaterDeletion(WatchLaterItem item) {
    _bumpMutationSeq();
    final key = SyncMerge.canonicalMediaKey(
      title: item.title,
      isComics: item.isComics,
      isMovie: item.isMovie,
      isNovel: item.isNovel,
    );
    final ts = _nowServerMs();
    _meta.watchLaterUpdatedAt.remove(key);
    _meta.watchLaterTombstones[key] = ts;
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordSearchUpsert(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _bumpMutationSeq();
    final ts = _nowServerMs();
    _meta.searchUpdatedAt[trimmed] = ts;
    _meta.searchTombstones.remove(trimmed);
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordSearchDeletion(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _bumpMutationSeq();
    final ts = _nowServerMs();
    _meta.searchUpdatedAt.remove(trimmed);
    _meta.searchTombstones[trimmed] = ts;
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordSearchClearAll() {
    _bumpMutationSeq();
    final ts = _nowServerMs();
    if (ts > _meta.searchClearedAllAt) {
      _meta.searchClearedAllAt = ts;
    }
    _meta.searchUpdatedAt.clear();
    _meta.searchTombstones.clear();
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  void recordSettingChange(String key, String value) {
    if (!kSyncSettingKeys.contains(key)) return;
    _bumpMutationSeq();
    _meta.settingsUpdatedAt[key] = _nowServerMs();
    if (_config != null && _config!.scopes.settings) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    } else if (_config != null) {
      unawaited(_persistState());
    }
  }

  void onExternalDataImported() {
    _bumpMutationSeq();
    if (_config != null) {
      _markDirty(schedule: true);
      unawaited(_persistState());
    }
  }

  Future<void> onAppForeground() async {
    await init();
    if (_config == null || !_config!.autoSync) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!_config!.dirty &&
        _pendingHistoryUpdatedAt.isEmpty &&
        now - _lastForegroundCheckAt < _foregroundCooldownMs) {
      return;
    }
    _lastForegroundCheckAt = now;
    unawaited(syncNow());
  }

  Future<void> onAppBackground() async {
    await init();
    await DatabaseManager.instance.flush();
    final flushed = _flushPendingHistoryTimestamps();
    if (flushed) {
      await _persistState();
    }
    if (_config == null) return;
    if (_config!.autoSync && (_config!.dirty || _debounceTimer != null)) {
      _clearDebounceTimer();
      unawaited(syncNow());
    }
  }

  Future<void> onPlaybackExit() async {
    await init();
    await DatabaseManager.instance.flush();
    final flushed = _flushPendingHistoryTimestamps();
    if (flushed) {
      await _persistState();
    }
    if (_config != null && _config!.autoSync && _config!.dirty) {
      _clearDebounceTimer();
      unawaited(syncNow());
    }
  }

  Future<void> updateAutoSync(bool enabled) async {
    await init();
    final config = _config;
    if (config == null) return;
    config.autoSync = enabled;
    if (!enabled) _clearDebounceTimer();
    await _persistState();
    if (_config != config) return;
    notifyListeners();
  }

  Future<void> updateScopes(SyncScopes nextScopes) async {
    await init();
    final config = _config;
    if (config == null) return;
    config.scopes = nextScopes;
    config.dirty = true;
    await _persistState();
    if (_config != config) return;
    notifyListeners();
    if (config.autoSync) _scheduleDebouncedSync();
  }

  Future<void> unlink() async {
    await init();
    _clearDebounceTimer();
    _pendingHistoryUpdatedAt.clear();
    _config = null;
    _status = SyncStatus.unlinked;
    _errorMessage = null;
    await _persistState();
    notifyListeners();
  }

  String _mapFriendlyError(Object err) {
    if (err is _SyncHttpException) {
      if (err.code == 'rate_limited') {
        final sec = (err.body['retryAfterSec'] as num?)?.toInt() ?? 60;
        return 'Terlalu banyak percobaan. Coba lagi dalam $sec detik.';
      }
      if (err.code == 'pairing_invalid_or_expired' || err.code == 'pairing_expired') {
        return 'Kode pairing tidak valid, sudah digunakan, atau kedaluwarsa.';
      }
      if (err.code == 'invalid_token') {
        return 'Kredensial sinkronisasi ditolak server.';
      }
      if (err.code == 'payload_too_large') {
        return 'Ukuran data terlalu besar untuk disinkronkan.';
      }
      return err.message;
    }
    if (err is TimeoutException) {
      return 'Koneksi ke server sinkronisasi melebihi batas waktu.';
    }
    final text = err.toString();
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return 'Tidak dapat terhubung ke server sinkronisasi. Periksa koneksi internet.';
    }
    if (err is FormatException) {
      return err.message;
    }
    return 'Terjadi kesalahan saat menyinkronkan data: $err';
  }

  Future<({int status, Map<String, dynamic> data})> _requestJson(
    String path, {
    String method = 'GET',
    String? token,
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-Sync-Token': ?token,
      if (body != null) 'Content-Type': 'application/json',
    };

    late final http.Response res;
    if (method == 'PUT') {
      res = await _client
          .put(uri, headers: headers, body: body != null ? jsonEncode(body) : null)
          .timeout(_requestTimeout);
    } else if (method == 'POST') {
      res = await _client
          .post(uri, headers: headers, body: body != null ? jsonEncode(body) : null)
          .timeout(_requestTimeout);
    } else if (method == 'DELETE') {
      res = await _client.delete(uri, headers: headers).timeout(_requestTimeout);
    } else {
      res = await _client.get(uri, headers: headers).timeout(_requestTimeout);
    }

    Map<String, dynamic> data = {};
    if (res.body.isNotEmpty) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        data = Map<String, dynamic>.from(decoded);
      } else {
        throw _SyncHttpException(
          status: res.statusCode,
          code: 'invalid_response',
          message: 'Respons server tidak valid.',
        );
      }
    }
    _updateClockOffset(data['serverTime']);
    return (status: res.statusCode, data: data);
  }

  Future<SyncPayloadV1> buildLocalPayload() async {
    await DatabaseManager.instance.flush();
    return _buildLocalPayloadFromTx(null);
  }

  Future<SyncPayloadV1> _buildLocalPayloadFromTx(DatabaseTransaction? tx) async {
    _flushPendingHistoryTimestamps();
    final db = DatabaseManager.instance;
    final now = _nowServerMs();
    final repairedEntries = <String, String>{};

    final historyKeys = tx != null ? tx.historyKeys : db.historyKeys;
    final historyItems = <String, SyncHistoryEntry>{};
    for (final key in historyKeys) {
      final raw = tx != null ? tx.getSync(key) : db.getSync(key);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        final rawMap = Map<String, dynamic>.from(decoded);
        final rawTitle = rawMap['title'];
        if (rawTitle is! String || rawTitle.trim().isEmpty) continue;
        final inferredKey = SyncMerge.canonicalMediaKey(
          title: rawTitle,
          isComics: rawMap['isComics'] == true,
          isMovie: rawMap['isMovie'] == true,
          isNovel: rawMap['isNovel'] == true,
        );
        final metaTs = _meta.historyUpdatedAt[inferredKey] ?? 0;
        final sanitized = SyncMerge.sanitizeLocalHistoryItem(
          rawMap,
          metaTs > 0 ? metaTs : now,
        );
        if (sanitized == null) continue;

        final item = sanitized.item;
        final cKey = SyncMerge.canonicalMediaKey(
          title: item.title,
          isComics: item.isComics,
          isMovie: item.isMovie,
          isNovel: item.isNovel,
        );
        final prevTs = _meta.historyUpdatedAt[cKey] ?? 0;
        final updatedAt = prevTs > item.date ? prevTs : item.date;
        historyItems[cKey] = SyncHistoryEntry(item: item, updatedAt: updatedAt);
        _meta.historyUpdatedAt[cKey] = updatedAt;

        if (sanitized.repaired) {
          repairedEntries[key] = jsonEncode(item.toJson());
        }
      } catch (_) {}
    }

    final historyTombstones = <String, int>{};
    for (final entry in _meta.historyTombstones.entries) {
      if (entry.value > _meta.historyClearedAllAt &&
          (now - entry.value) <= kTombstoneTtlMs) {
        historyTombstones[entry.key] = entry.value;
      }
    }

    final wlItems = <String, SyncWatchLaterEntry>{};
    try {
      final rawWl = (tx != null ? tx.getSync('watchLater') : db.getSync('watchLater')) ?? '[]';
      final decoded = jsonDecode(rawWl) as List<dynamic>;
      final sanitizedList = <WatchLaterItem>[];
      bool wlRepaired = false;
      for (final rawItem in decoded) {
        if (rawItem is! Map) {
          wlRepaired = true;
          continue;
        }
        final rawMap = Map<String, dynamic>.from(rawItem);
        final rawTitle = rawMap['title'];
        if (rawTitle is! String || rawTitle.trim().isEmpty) {
          wlRepaired = true;
          continue;
        }
        final inferredKey = SyncMerge.canonicalMediaKey(
          title: rawTitle,
          isComics: rawMap['isComics'] == true,
          isMovie: rawMap['isMovie'] == true,
          isNovel: rawMap['isNovel'] == true,
        );
        final metaTs = _meta.watchLaterUpdatedAt[inferredKey] ?? 0;
        final sanitized = SyncMerge.sanitizeLocalWatchLaterItem(
          rawMap,
          metaTs > 0 ? metaTs : now,
        );
        if (sanitized == null) {
          wlRepaired = true;
          continue;
        }
        if (sanitized.repaired) wlRepaired = true;
        final item = sanitized.item;
        sanitizedList.add(item);

        final cKey = SyncMerge.canonicalMediaKey(
          title: item.title,
          isComics: item.isComics,
          isMovie: item.isMovie,
          isNovel: item.isNovel,
        );
        final prevTs = _meta.watchLaterUpdatedAt[cKey] ?? 0;
        final updatedAt = prevTs > item.date ? prevTs : item.date;
        final existing = wlItems[cKey];
        if (existing == null || updatedAt >= existing.updatedAt) {
          wlItems[cKey] = SyncWatchLaterEntry(item: item, updatedAt: updatedAt);
          _meta.watchLaterUpdatedAt[cKey] = updatedAt;
        }
      }
      if (wlRepaired) {
        repairedEntries['watchLater'] =
            jsonEncode(sanitizedList.map((e) => e.toJson()).toList());
      }
    } catch (_) {}

    final wlTombstones = <String, int>{};
    for (final entry in _meta.watchLaterTombstones.entries) {
      if (entry.value > _meta.watchLaterClearedAllAt &&
          (now - entry.value) <= kTombstoneTtlMs) {
        wlTombstones[entry.key] = entry.value;
      }
    }

    final searchItems = <String, SyncSearchEntry>{};
    try {
      final rawSearch =
          (tx != null ? tx.getSync('searchHistory') : db.getSync('searchHistory')) ?? '[]';
      final decoded = jsonDecode(rawSearch) as List<dynamic>;
      for (int i = 0; i < decoded.length; i++) {
        final trimmed = decoded[i].toString().trim();
        if (trimmed.isEmpty || searchItems.containsKey(trimmed)) continue;
        final prevTs = _meta.searchUpdatedAt[trimmed] ?? 0;
        final fallbackTs = now - (i + 1) * 1000;
        final updatedAt = prevTs > 0 ? prevTs : (fallbackTs > 0 ? fallbackTs : 1);
        searchItems[trimmed] = SyncSearchEntry(query: trimmed, updatedAt: updatedAt);
        _meta.searchUpdatedAt[trimmed] = updatedAt;
      }
    } catch (_) {}

    final searchTombstones = <String, int>{};
    for (final entry in _meta.searchTombstones.entries) {
      if (entry.value > _meta.searchClearedAllAt &&
          (now - entry.value) <= kTombstoneTtlMs) {
        searchTombstones[entry.key] = entry.value;
      }
    }

    final settingsValues = <String, SyncSettingEntry>{};
    for (final key in kSyncSettingKeys) {
      final rawVal = tx != null ? tx.getSync(key) : db.getSync(key);
      if (rawVal == null) continue;
      settingsValues[key] = SyncSettingEntry(
        value: SyncMerge.normalizeSettingValue(key, rawVal),
        updatedAt: _meta.settingsUpdatedAt[key] ?? 0,
      );
    }

    if (repairedEntries.isNotEmpty) {
      if (tx != null) {
        await tx.setBatch(repairedEntries, notify: true);
      } else {
        await db.setBatch(repairedEntries, notify: true);
      }
      if (_config != null) {
        _config!.dirty = true;
      }
    }

    return SyncPayloadV1(
      savedAt: now,
      history: SyncCollectionSection(
        clearedAllAt: _meta.historyClearedAllAt,
        items: historyItems,
        tombstones: historyTombstones,
      ),
      watchLater: SyncCollectionSection(
        clearedAllAt: _meta.watchLaterClearedAllAt,
        items: wlItems,
        tombstones: wlTombstones,
      ),
      searchHistory: SyncCollectionSection(
        clearedAllAt: _meta.searchClearedAllAt,
        items: searchItems,
        tombstones: searchTombstones,
      ),
      settings: settingsValues,
    );
  }

  Future<({SyncPayloadV1 appliedPayload, bool hadConcurrentLocalMutations})>
      _applyPayloadToLocal(
    SyncPayloadV1 incomingPayload,
    SyncScopes activeScopes, {
    int? expectedMutationSeq,
  }) async {
    SyncPayloadV1 appliedPayload = incomingPayload;
    bool hadConcurrentLocalMutations = false;
    bool themeChanged = false;

    await DatabaseManager.instance.mutate((tx) async {
      if (expectedMutationSeq != null &&
          (_mutationSeq != expectedMutationSeq || _pendingHistoryUpdatedAt.isNotEmpty)) {
        hadConcurrentLocalMutations = true;
        final latestLocal = await _buildLocalPayloadFromTx(tx);
        appliedPayload = SyncMerge.mergePayloads(
          latestLocal,
          incomingPayload,
          activeScopes,
          _nowServerMs(),
        );
        if (_config != null) {
          _config!.dirty = true;
        }
      }

      final payload = appliedPayload;
      final entries = <String, String>{};
      final deleteKeys = <String>[];

      if (activeScopes.history) {
        final existingKeys = tx.historyKeys.toList();
        final nextStorageKeys = <String>{};
        _meta.historyUpdatedAt = {};
        _meta.historyTombstones = Map<String, int>.from(payload.history.tombstones);
        _meta.historyClearedAllAt = payload.history.clearedAllAt;

        for (final entry in payload.history.items.entries) {
          final item = entry.value.item;
          final storageKey = item.storageKey;
          entries[storageKey] = jsonEncode(item.toJson());
          nextStorageKeys.add(storageKey);
          _meta.historyUpdatedAt[entry.key] = entry.value.updatedAt;
        }

        for (final oldKey in existingKeys) {
          if (!nextStorageKeys.contains(oldKey)) {
            deleteKeys.add(oldKey);
          }
        }
      }

      if (activeScopes.watchLater) {
        final sorted = payload.watchLater.items.entries.toList()
          ..sort((a, b) => b.value.item.date.compareTo(a.value.item.date));
        entries['watchLater'] =
            jsonEncode(sorted.map((e) => e.value.item.toJson()).toList());
        _meta.watchLaterUpdatedAt = {};
        _meta.watchLaterTombstones = Map<String, int>.from(payload.watchLater.tombstones);
        _meta.watchLaterClearedAllAt = payload.watchLater.clearedAllAt;
        for (final e in sorted) {
          _meta.watchLaterUpdatedAt[e.key] = e.value.updatedAt;
        }
      }

      if (activeScopes.searchHistory) {
        final sorted = payload.searchHistory.items.values.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        final capped = sorted.take(kMaxSearchHistory).toList();
        entries['searchHistory'] = jsonEncode(capped.map((e) => e.query).toList());
        _meta.searchUpdatedAt = {};
        _meta.searchTombstones = Map<String, int>.from(payload.searchHistory.tombstones);
        _meta.searchClearedAllAt = payload.searchHistory.clearedAllAt;
        for (final e in capped) {
          _meta.searchUpdatedAt[e.query] = e.updatedAt;
        }
      }

      if (activeScopes.settings) {
        for (final key in kSyncSettingKeys) {
          final entry = payload.settings[key];
          if (entry == null) continue;
          final normalized = SyncMerge.normalizeSettingValue(key, entry.value);
          entries[key] = normalized;
          _meta.settingsUpdatedAt[key] = entry.updatedAt;
          if (key == 'colorScheme') {
            themeChanged = true;
          }
        }
      }

      entries[kSyncMetaKey] = jsonEncode(_meta.toJson());
      if (_config != null) {
        entries[kSyncConfigKey] = jsonEncode(_config!.toJson());
      }

      await tx.setBatch(entries, deleteKeys: deleteKeys, notify: true);
    });

    if (themeChanged) {
      _onThemeChanged?.call();
    }

    return (
      appliedPayload: appliedPayload,
      hadConcurrentLocalMutations: hadConcurrentLocalMutations,
    );
  }

  ({String ciphertext, String payloadSha256}) _encryptPayload(
    SyncPayloadV1 payload,
    SyncRoomCredentials creds,
  ) {
    // Strictly validate outgoing payloads so corrupted items can never poison the sync room.
    final validated = SyncMerge.validatePayload(payload.toJson());
    final ciphertext = SyncCrypto.encryptEnvelope(
      jsonEncode(validated.toJson()),
      creds.masterKey,
      creds.roomId,
    );
    return (
      ciphertext: ciphertext,
      payloadSha256: SyncCrypto.sha256Hex(ciphertext),
    );
  }

  ({SyncPayloadV1 payload, bool repaired}) _decryptPayloadWithRepair(
    String ciphertext,
    SyncRoomCredentials creds,
  ) {
    final plaintext = SyncCrypto.decryptEnvelope(
      ciphertext,
      creds.masterKey,
      creds.roomId,
    );
    return SyncMerge.validatePayloadWithRepair(jsonDecode(plaintext));
  }

  Future<({int revision, SyncPayloadV1 payload, bool reseeded})> _pushWithRetry(
    SyncRoomCredentials creds,
    int initialBaseRevision,
    SyncPayloadV1 initialPayload,
    SyncScopes activeScopes, {
    bool allowCreate = false,
  }) async {
    int baseRevision = initialBaseRevision;
    SyncPayloadV1 payloadToSend = initialPayload;
    bool reseeded = false;

    for (int attempt = 0; attempt <= _maxConflictRetries; attempt++) {
      final encrypted = _encryptPayload(payloadToSend, creds);
      final res = await _requestJson(
        '/rooms/${creds.roomId}',
        method: 'PUT',
        token: creds.writeToken,
        body: {
          'baseRevision': baseRevision,
          'ciphertext': encrypted.ciphertext,
          'payloadSha256': encrypted.payloadSha256,
          'allowCreate': attempt == 0 ? allowCreate : false,
        },
      );

      if (res.status == 200 || res.status == 201) {
        return (
          revision: (res.data['revision'] as num?)?.toInt() ?? (baseRevision + 1),
          payload: payloadToSend,
          reseeded: reseeded || (allowCreate && res.status == 201),
        );
      }

      if (res.status == 409 && res.data['ciphertext'] is String) {
        final remotePayload =
            _decryptPayloadWithRepair(res.data['ciphertext'] as String, creds).payload;
        baseRevision = (res.data['revision'] as num?)?.toInt() ?? (baseRevision + 1);
        payloadToSend = SyncMerge.mergePayloads(
          payloadToSend,
          remotePayload,
          activeScopes,
          _nowServerMs(),
        );
        continue;
      }

      if (res.status == 404 && !reseeded) {
        reseeded = true;
        final reseedEnc = _encryptPayload(payloadToSend, creds);
        final reseedRes = await _requestJson(
          '/rooms/${creds.roomId}',
          method: 'PUT',
          token: creds.writeToken,
          body: {
            'baseRevision': 0,
            'ciphertext': reseedEnc.ciphertext,
            'payloadSha256': reseedEnc.payloadSha256,
            'allowCreate': true,
          },
        );
        if (reseedRes.status == 200 || reseedRes.status == 201) {
          return (
            revision: (reseedRes.data['revision'] as num?)?.toInt() ?? 1,
            payload: payloadToSend,
            reseeded: true,
          );
        }
        throw _SyncHttpException(
          status: reseedRes.status,
          code: reseedRes.data['error']?.toString() ?? 'reseed_failed',
          message: 'Gagal membuat ulang ruang sinkronisasi.',
          body: reseedRes.data,
        );
      }

      throw _SyncHttpException(
        status: res.status,
        code: res.data['error']?.toString() ?? 'push_failed',
        message: 'Gagal mengunggah data sinkronisasi.',
        body: res.data,
      );
    }

    throw const _SyncHttpException(
      status: 409,
      code: 'conflict_retry_exhausted',
      message: 'Konflik sinkronisasi berulang. Coba lagi.',
    );
  }

  Future<SyncResultSummary> syncNow() async {
    await init();
    if (_config == null) {
      return const SyncResultSummary(
        ok: false,
        errorMessage: 'Perangkat belum tertaut ke ruang sinkronisasi.',
      );
    }
    if (_inFlightSync != null) return _inFlightSync!;

    final future = _performSync();
    _inFlightSync = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    }
  }

  Future<SyncResultSummary> _performSync() async {
    final cfg = _config;
    if (cfg == null) {
      return const SyncResultSummary(
        ok: false,
        errorMessage: 'Perangkat belum tertaut ke ruang sinkronisasi.',
      );
    }

    _status = SyncStatus.syncing;
    _errorMessage = null;
    notifyListeners();

    try {
      final creds = SyncRoomCredentials(
        roomId: cfg.roomId,
        writeToken: cfg.writeToken,
        masterKey: cfg.masterKey,
      );
      await DatabaseManager.instance.flush();
      int seqSnapshot = _mutationSeq;
      bool hadDirty = cfg.dirty || _pendingHistoryUpdatedAt.isNotEmpty;
      SyncPayloadV1 localPayload = await buildLocalPayload();
      if (cfg.dirty) {
        hadDirty = true;
      }

      final getRes = await _requestJson(
        '/rooms/${cfg.roomId}?sinceRevision=${cfg.lastRevision}',
        token: cfg.writeToken,
      );

      if (_mutationSeq != seqSnapshot || _pendingHistoryUpdatedAt.isNotEmpty) {
        hadDirty = true;
      }

      // Room expired past retention TTL: reseed automatically with the same credentials.
      if (getRes.status == 404) {
        seqSnapshot = _mutationSeq;
        localPayload = await buildLocalPayload();
        final pushed = await _pushWithRetry(
          creds,
          0,
          localPayload,
          cfg.scopes,
          allowCreate: true,
        );
        final hasMoreLocal =
            _mutationSeq != seqSnapshot || _pendingHistoryUpdatedAt.isNotEmpty;
        cfg.lastRevision = pushed.revision;
        cfg.lastSyncAt = _nowServerMs();
        cfg.dirty = hasMoreLocal;
        _status = SyncStatus.idle;
        await _persistState();
        notifyListeners();
        if (hasMoreLocal && cfg.autoSync) {
          _scheduleDebouncedSync();
        }
        final counts = pushed.payload.counts;
        return SyncResultSummary(
          ok: true,
          reseeded: true,
          historyCount: counts.historyCount,
          watchLaterCount: counts.watchLaterCount,
          searchCount: counts.searchCount,
        );
      }

      if (getRes.status != 200) {
        throw _SyncHttpException(
          status: getRes.status,
          code: getRes.data['error']?.toString() ?? 'pull_failed',
          message: 'Gagal mengambil data sinkronisasi.',
          body: getRes.data,
        );
      }

      if (getRes.data['upToDate'] == true && !hadDirty) {
        // Skip persisting lastSyncAt on no-op checks to avoid unnecessary SSD writes.
        cfg.lastSyncAt = _nowServerMs();
        _status = SyncStatus.idle;
        notifyListeners();
        final counts = localPayload.counts;
        return SyncResultSummary(
          ok: true,
          upToDate: true,
          historyCount: counts.historyCount,
          watchLaterCount: counts.watchLaterCount,
          searchCount: counts.searchCount,
        );
      }

      int remoteRevision = (getRes.data['revision'] as num?)?.toInt() ?? 0;
      bool remoteRepaired = false;
      late final SyncPayloadV1 mergedPayload;

      if (getRes.data['upToDate'] == true) {
        final fullRes = await _requestJson(
          '/rooms/${cfg.roomId}',
          token: cfg.writeToken,
        );
        if (fullRes.status == 404) {
          seqSnapshot = _mutationSeq;
          localPayload = await buildLocalPayload();
          final pushed = await _pushWithRetry(
            creds,
            0,
            localPayload,
            cfg.scopes,
            allowCreate: true,
          );
          final hasMoreLocal =
              _mutationSeq != seqSnapshot || _pendingHistoryUpdatedAt.isNotEmpty;
          cfg.lastRevision = pushed.revision;
          cfg.lastSyncAt = _nowServerMs();
          cfg.dirty = hasMoreLocal;
          _status = SyncStatus.idle;
          await _persistState();
          notifyListeners();
          if (hasMoreLocal && cfg.autoSync) {
            _scheduleDebouncedSync();
          }
          final counts = pushed.payload.counts;
          return SyncResultSummary(
            ok: true,
            reseeded: true,
            historyCount: counts.historyCount,
            watchLaterCount: counts.watchLaterCount,
            searchCount: counts.searchCount,
          );
        }
        if (fullRes.status != 200 || fullRes.data['ciphertext'] is! String) {
          throw _SyncHttpException(
            status: fullRes.status,
            code: fullRes.data['error']?.toString() ?? 'pull_failed',
            message: 'Gagal mengambil data terbaru dari server.',
            body: fullRes.data,
          );
        }
        remoteRevision = (fullRes.data['revision'] as num?)?.toInt() ?? remoteRevision;
        final decrypted =
            _decryptPayloadWithRepair(fullRes.data['ciphertext'] as String, creds);
        remoteRepaired = decrypted.repaired;
        // Re-snapshot local state after network I/O so concurrent edits are never dropped.
        seqSnapshot = _mutationSeq;
        localPayload = await buildLocalPayload();
        mergedPayload = SyncMerge.mergePayloads(
          localPayload,
          decrypted.payload,
          cfg.scopes,
          _nowServerMs(),
        );
      } else {
        if (getRes.data['ciphertext'] is! String) {
          throw const _SyncHttpException(
            status: 500,
            code: 'invalid_response',
            message: 'Data server tidak lengkap.',
          );
        }
        final decrypted =
            _decryptPayloadWithRepair(getRes.data['ciphertext'] as String, creds);
        remoteRepaired = decrypted.repaired;
        if (_mutationSeq != seqSnapshot || _pendingHistoryUpdatedAt.isNotEmpty) {
          hadDirty = true;
        }
        seqSnapshot = _mutationSeq;
        localPayload = await buildLocalPayload();
        mergedPayload = SyncMerge.mergePayloads(
          localPayload,
          decrypted.payload,
          cfg.scopes,
          _nowServerMs(),
        );

        if (!hadDirty && !remoteRepaired) {
          cfg.lastRevision = remoteRevision;
          cfg.lastSyncAt = _nowServerMs();
          cfg.dirty = false;
          final applied = await _applyPayloadToLocal(
            mergedPayload,
            cfg.scopes,
            expectedMutationSeq: seqSnapshot,
          );
          final needsFollowUp = applied.hadConcurrentLocalMutations ||
              _mutationSeq != seqSnapshot ||
              _pendingHistoryUpdatedAt.isNotEmpty;
          if (needsFollowUp) {
            cfg.dirty = true;
          }
          _status = SyncStatus.idle;
          notifyListeners();
          if (needsFollowUp && cfg.autoSync) {
            _scheduleDebouncedSync();
          }
          final counts = applied.appliedPayload.counts;
          return SyncResultSummary(
            ok: true,
            historyCount: counts.historyCount,
            watchLaterCount: counts.watchLaterCount,
            searchCount: counts.searchCount,
          );
        }
      }

      final pushed = await _pushWithRetry(
        creds,
        remoteRevision,
        mergedPayload,
        cfg.scopes,
      );
      cfg.lastRevision = pushed.revision;
      cfg.lastSyncAt = _nowServerMs();
      cfg.dirty = false;
      final applied = await _applyPayloadToLocal(
        pushed.payload,
        cfg.scopes,
        expectedMutationSeq: seqSnapshot,
      );
      final needsFollowUp = applied.hadConcurrentLocalMutations ||
          _mutationSeq != seqSnapshot ||
          _pendingHistoryUpdatedAt.isNotEmpty;
      if (needsFollowUp) {
        cfg.dirty = true;
      }
      _status = SyncStatus.idle;
      notifyListeners();
      if (needsFollowUp && cfg.autoSync) {
        _scheduleDebouncedSync();
      }
      final counts = applied.appliedPayload.counts;
      return SyncResultSummary(
        ok: true,
        historyCount: counts.historyCount,
        watchLaterCount: counts.watchLaterCount,
        searchCount: counts.searchCount,
      );
    } catch (err) {
      _status = SyncStatus.error;
      _errorMessage = _mapFriendlyError(err);
      notifyListeners();
      return SyncResultSummary(ok: false, errorMessage: _errorMessage);
    }
  }

  Future<HostPairingSession> createPairingSession() async {
    await init();
    _errorMessage = null;

    if (_config == null) {
      final creds = SyncCrypto.generateRoomCredentials();
      final localPayload = await buildLocalPayload();
      final pushed = await _pushWithRetry(
        creds,
        0,
        localPayload,
        const SyncScopes(),
        allowCreate: true,
      );
      _config = SyncConfig(
        roomId: creds.roomId,
        writeToken: creds.writeToken,
        masterKey: creds.masterKey,
        lastRevision: pushed.revision,
        lastSyncAt: _nowServerMs(),
        autoSync: true,
        scopes: const SyncScopes(),
        dirty: false,
        clockOffsetMs: _clockOffsetMs,
      );
      _status = SyncStatus.idle;
      await _persistState();
      notifyListeners();
    } else {
      final syncRes = await syncNow();
      if (!syncRes.ok) {
        throw Exception(syncRes.errorMessage ?? 'Gagal menyiapkan ruang sinkronisasi.');
      }
    }

    final cfg = _config!;
    final code = SyncCrypto.generatePairingCode();
    final wrapped = SyncCrypto.wrapRoomCredentials(
      SyncRoomCredentials(
        roomId: cfg.roomId,
        writeToken: cfg.writeToken,
        masterKey: cfg.masterKey,
      ),
      code,
    );

    final res = await _requestJson(
      '/pairings',
      method: 'POST',
      token: cfg.writeToken,
      body: {
        'pairingId': wrapped.pairingId,
        'roomId': cfg.roomId,
        'wrappedSecret': wrapped.wrappedSecret,
      },
    );

    if (res.status != 201) {
      throw Exception(
        _mapFriendlyError(
          _SyncHttpException(
            status: res.status,
            code: res.data['error']?.toString() ?? 'pairing_create_failed',
            message: 'Gagal membuat kode pairing.',
            body: res.data,
          ),
        ),
      );
    }

    return HostPairingSession(
      code: code,
      formattedCode: SyncCrypto.formatPairingCode(code),
      pairingId: wrapped.pairingId,
      expiresAt: (res.data['expiresAt'] as num?)?.toInt() ?? (_nowServerMs() + 5 * 60 * 1000),
    );
  }

  Future<String> pollPairingStatus(String pairingId) async {
    await init();
    if (_config == null) return 'expired';
    final res = await _requestJson(
      '/pairings/$pairingId/status',
      token: _config!.writeToken,
    );
    if (res.status == 404) return 'expired';
    if (res.status != 200) {
      throw Exception(
        _mapFriendlyError(
          _SyncHttpException(
            status: res.status,
            code: res.data['error']?.toString() ?? 'status_failed',
            message: 'Gagal memeriksa status pairing.',
            body: res.data,
          ),
        ),
      );
    }
    return res.data['claimed'] == true ? 'claimed' : 'pending';
  }

  Future<void> cancelPairingSession(String pairingId) async {
    if (_config == null) return;
    try {
      await _requestJson(
        '/pairings/$pairingId',
        method: 'DELETE',
        token: _config!.writeToken,
      );
    } catch (_) {}
  }

  Future<PreviewPairingJoinResult> previewPairingJoin(String rawCode) async {
    await init();
    _status = SyncStatus.syncing;
    _errorMessage = null;
    notifyListeners();

    try {
      final normalized = rawCode.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (normalized.length != kSyncPairingCodeLength) {
        throw const FormatException('Kode pairing harus terdiri dari 8 karakter.');
      }
      final pairingId = SyncCrypto.sha256Hex('aniflix-sync-v1:pair-id:$normalized');

      final claimRes = await _requestJson(
        '/pairings/$pairingId/claim',
        method: 'POST',
      );
      if (claimRes.status != 200 || claimRes.data['wrappedSecret'] is! String) {
        throw _SyncHttpException(
          status: claimRes.status,
          code: claimRes.data['error']?.toString() ?? 'pairing_invalid_or_expired',
          message: 'Kode pairing tidak valid, sudah digunakan, atau kedaluwarsa.',
          body: claimRes.data,
        );
      }

      final creds = SyncCrypto.unwrapRoomCredentials(
        claimRes.data['wrappedSecret'] as String,
        normalized,
      );
      final getRes = await _requestJson(
        '/rooms/${creds.roomId}',
        token: creds.writeToken,
      );
      if (getRes.status != 200 || getRes.data['ciphertext'] is! String) {
        throw _SyncHttpException(
          status: getRes.status,
          code: getRes.data['error']?.toString() ?? 'pull_failed',
          message: 'Gagal mengunduh data dari ruang sinkronisasi.',
          body: getRes.data,
        );
      }

      final remoteRevision = (getRes.data['revision'] as num?)?.toInt() ?? 1;
      final decrypted =
          _decryptPayloadWithRepair(getRes.data['ciphertext'] as String, creds);
      final remotePayload = decrypted.payload;
      final localPayload = await buildLocalPayload();
      final localCounts = localPayload.counts;
      final remoteCounts = remotePayload.counts;

      final preview = PairingConflictPreview(
        creds: creds,
        remoteRevision: remoteRevision,
        remotePayload: remotePayload,
        remoteRepaired: decrypted.repaired,
        localCounts: localCounts,
        remoteCounts: remoteCounts,
        serverTime: _nowServerMs(),
      );

      // Skip the conflict dialog whenever at least one side has no meaningful library items.
      if (localCounts.total == 0 && remoteCounts.total > 0) {
        final result = await completePairingJoin(preview, InitialSyncChoice.useRemote);
        return PreviewPairingJoinResult.autoCompleted(
          result: result,
          mode: InitialSyncChoice.useRemote,
        );
      }
      if (localCounts.total > 0 && remoteCounts.total == 0) {
        final result = await completePairingJoin(preview, InitialSyncChoice.useLocal);
        return PreviewPairingJoinResult.autoCompleted(
          result: result,
          mode: InitialSyncChoice.useLocal,
        );
      }
      if (localCounts.total == 0 && remoteCounts.total == 0) {
        final result = await completePairingJoin(preview, InitialSyncChoice.merge);
        return PreviewPairingJoinResult.autoCompleted(
          result: result,
          mode: InitialSyncChoice.merge,
        );
      }

      _status = _config != null ? SyncStatus.idle : SyncStatus.unlinked;
      notifyListeners();
      return PreviewPairingJoinResult.conflict(preview: preview);
    } catch (err) {
      _status = _config != null ? SyncStatus.error : SyncStatus.unlinked;
      _errorMessage = _mapFriendlyError(err);
      notifyListeners();
      throw Exception(_errorMessage);
    }
  }

  Future<SyncResultSummary> completePairingJoin(
    PairingConflictPreview preview,
    InitialSyncChoice choice,
  ) async {
    _status = SyncStatus.syncing;
    _errorMessage = null;
    notifyListeners();

    try {
      const activeScopes = SyncScopes();
      final seqSnapshot = _mutationSeq;
      final localPayload = await buildLocalPayload();
      final now = _nowServerMs();

      _config = SyncConfig(
        roomId: preview.creds.roomId,
        writeToken: preview.creds.writeToken,
        masterKey: preview.creds.masterKey,
        lastRevision: preview.remoteRevision,
        lastSyncAt: now,
        autoSync: true,
        scopes: activeScopes,
        dirty: false,
        clockOffsetMs: _clockOffsetMs,
      );

      if (choice == InitialSyncChoice.useRemote && !preview.remoteRepaired) {
        final applied = await _applyPayloadToLocal(
          preview.remotePayload,
          activeScopes,
          expectedMutationSeq: seqSnapshot,
        );
        _status = SyncStatus.idle;
        notifyListeners();
        final counts = applied.appliedPayload.counts;
        return SyncResultSummary(
          ok: true,
          historyCount: counts.historyCount,
          watchLaterCount: counts.watchLaterCount,
          searchCount: counts.searchCount,
        );
      }

      final outgoing = choice == InitialSyncChoice.useRemote
          ? preview.remotePayload
          : choice == InitialSyncChoice.useLocal
              ? SyncMerge.buildUseLocalOverridePayload(
                  localPayload,
                  preview.remotePayload,
                  activeScopes,
                  now,
                )
              : SyncMerge.mergePayloads(
                  localPayload,
                  preview.remotePayload,
                  activeScopes,
                  now,
                );

      final pushed = await _pushWithRetry(
        preview.creds,
        preview.remoteRevision,
        outgoing,
        activeScopes,
      );
      _config!.lastRevision = pushed.revision;
      _config!.lastSyncAt = _nowServerMs();
      _config!.dirty = false;
      final applied = await _applyPayloadToLocal(
        pushed.payload,
        activeScopes,
        expectedMutationSeq: seqSnapshot,
      );
      _status = SyncStatus.idle;
      notifyListeners();
      final counts = applied.appliedPayload.counts;
      return SyncResultSummary(
        ok: true,
        historyCount: counts.historyCount,
        watchLaterCount: counts.watchLaterCount,
        searchCount: counts.searchCount,
      );
    } catch (err) {
      _status = SyncStatus.error;
      _errorMessage = _mapFriendlyError(err);
      notifyListeners();
      return SyncResultSummary(ok: false, errorMessage: _errorMessage);
    }
  }
}
