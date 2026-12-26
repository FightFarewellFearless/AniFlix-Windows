import '../models/history.dart';
import '../models/watch_later.dart';
import 'database_manager.dart';

const int kSyncSchemaVersion = 1;
const int kTombstoneTtlMs = 35 * 24 * 60 * 60 * 1000;
const int kSameEpisodeTieWindowMs = 15000;
const int kDurationCarryWindowMs = 60000;
const int kMaxSearchHistory = 200;

const List<String> kSyncSettingKeys = [
  'colorScheme',
  'audioMixingMode',
  'enableBatteryTimeInfo',
  'enableNowPlayingNotification',
];

enum InitialSyncChoice { merge, useRemote, useLocal }

class SyncScopes {
  final bool history;
  final bool watchLater;
  final bool searchHistory;
  final bool settings;

  const SyncScopes({
    this.history = true,
    this.watchLater = true,
    this.searchHistory = true,
    this.settings = false,
  });

  factory SyncScopes.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const SyncScopes();
    return SyncScopes(
      history: json['history'] != false,
      watchLater: json['watchLater'] != false,
      searchHistory: json['searchHistory'] != false,
      settings: json['settings'] == true,
    );
  }

  SyncScopes copyWith({
    bool? history,
    bool? watchLater,
    bool? searchHistory,
    bool? settings,
  }) {
    return SyncScopes(
      history: history ?? this.history,
      watchLater: watchLater ?? this.watchLater,
      searchHistory: searchHistory ?? this.searchHistory,
      settings: settings ?? this.settings,
    );
  }

  Map<String, dynamic> toJson() => {
        'history': history,
        'watchLater': watchLater,
        'searchHistory': searchHistory,
        'settings': settings,
      };
}

class SyncConfig {
  final String roomId;
  final String writeToken;
  final String masterKey;
  int lastRevision;
  int? lastSyncAt;
  bool autoSync;
  SyncScopes scopes;
  bool dirty;
  int clockOffsetMs;

  SyncConfig({
    required this.roomId,
    required this.writeToken,
    required this.masterKey,
    this.lastRevision = 0,
    this.lastSyncAt,
    this.autoSync = true,
    this.scopes = const SyncScopes(),
    this.dirty = false,
    this.clockOffsetMs = 0,
  });

  factory SyncConfig.fromJson(Map<String, dynamic> json) {
    return SyncConfig(
      roomId: json['roomId'] as String,
      writeToken: json['writeToken'] as String,
      masterKey: json['masterKey'] as String,
      lastRevision: (json['lastRevision'] as num?)?.toInt() ?? 0,
      lastSyncAt: (json['lastSyncAt'] as num?)?.toInt(),
      autoSync: json['autoSync'] != false,
      scopes: SyncScopes.fromJson(
        json['scopes'] is Map ? Map<String, dynamic>.from(json['scopes'] as Map) : null,
      ),
      dirty: json['dirty'] == true,
      clockOffsetMs: (json['clockOffsetMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'roomId': roomId,
        'writeToken': writeToken,
        'masterKey': masterKey,
        'lastRevision': lastRevision,
        'lastSyncAt': lastSyncAt,
        'autoSync': autoSync,
        'scopes': scopes.toJson(),
        'dirty': dirty,
        'clockOffsetMs': clockOffsetMs,
      };
}

class SyncMeta {
  Map<String, int> historyUpdatedAt;
  Map<String, int> historyTombstones;
  int historyClearedAllAt;
  Map<String, int> watchLaterUpdatedAt;
  Map<String, int> watchLaterTombstones;
  int watchLaterClearedAllAt;
  Map<String, int> searchUpdatedAt;
  Map<String, int> searchTombstones;
  int searchClearedAllAt;
  Map<String, int> settingsUpdatedAt;

  SyncMeta({
    Map<String, int>? historyUpdatedAt,
    Map<String, int>? historyTombstones,
    this.historyClearedAllAt = 0,
    Map<String, int>? watchLaterUpdatedAt,
    Map<String, int>? watchLaterTombstones,
    this.watchLaterClearedAllAt = 0,
    Map<String, int>? searchUpdatedAt,
    Map<String, int>? searchTombstones,
    this.searchClearedAllAt = 0,
    Map<String, int>? settingsUpdatedAt,
  })  : historyUpdatedAt = historyUpdatedAt ?? {},
        historyTombstones = historyTombstones ?? {},
        watchLaterUpdatedAt = watchLaterUpdatedAt ?? {},
        watchLaterTombstones = watchLaterTombstones ?? {},
        searchUpdatedAt = searchUpdatedAt ?? {},
        searchTombstones = searchTombstones ?? {},
        settingsUpdatedAt = settingsUpdatedAt ?? {};

  static Map<String, int> _intMap(Object? raw) {
    final out = <String, int>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final v = entry.value;
        if (v is num && v.isFinite && v >= 0) {
          out[entry.key.toString()] = v.toInt();
        }
      }
    }
    return out;
  }

  factory SyncMeta.fromJson(Map<String, dynamic> json) {
    return SyncMeta(
      historyUpdatedAt: _intMap(json['historyUpdatedAt']),
      historyTombstones: _intMap(json['historyTombstones']),
      historyClearedAllAt: (json['historyClearedAllAt'] as num?)?.toInt() ?? 0,
      watchLaterUpdatedAt: _intMap(json['watchLaterUpdatedAt']),
      watchLaterTombstones: _intMap(json['watchLaterTombstones']),
      watchLaterClearedAllAt: (json['watchLaterClearedAllAt'] as num?)?.toInt() ?? 0,
      searchUpdatedAt: _intMap(json['searchUpdatedAt']),
      searchTombstones: _intMap(json['searchTombstones']),
      searchClearedAllAt: (json['searchClearedAllAt'] as num?)?.toInt() ?? 0,
      settingsUpdatedAt: _intMap(json['settingsUpdatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'historyUpdatedAt': historyUpdatedAt,
        'historyTombstones': historyTombstones,
        'historyClearedAllAt': historyClearedAllAt,
        'watchLaterUpdatedAt': watchLaterUpdatedAt,
        'watchLaterTombstones': watchLaterTombstones,
        'watchLaterClearedAllAt': watchLaterClearedAllAt,
        'searchUpdatedAt': searchUpdatedAt,
        'searchTombstones': searchTombstones,
        'searchClearedAllAt': searchClearedAllAt,
        'settingsUpdatedAt': settingsUpdatedAt,
      };
}

class SyncHistoryEntry {
  final HistoryItem item;
  final int updatedAt;

  const SyncHistoryEntry({required this.item, required this.updatedAt});

  Map<String, dynamic> toJson() => {
        'item': item.toJson(),
        'updatedAt': updatedAt,
      };
}

class SyncWatchLaterEntry {
  final WatchLaterItem item;
  final int updatedAt;

  const SyncWatchLaterEntry({required this.item, required this.updatedAt});

  Map<String, dynamic> toJson() => {
        'item': item.toJson(),
        'updatedAt': updatedAt,
      };
}

class SyncSearchEntry {
  final String query;
  final int updatedAt;

  const SyncSearchEntry({required this.query, required this.updatedAt});

  Map<String, dynamic> toJson() => {
        'query': query,
        'updatedAt': updatedAt,
      };
}

class SyncSettingEntry {
  final String value;
  final int updatedAt;

  const SyncSettingEntry({required this.value, required this.updatedAt});

  Map<String, dynamic> toJson() => {
        'value': value,
        'updatedAt': updatedAt,
      };
}

class SyncCollectionSection<T> {
  final int clearedAllAt;
  final Map<String, T> items;
  final Map<String, int> tombstones;

  const SyncCollectionSection({
    required this.clearedAllAt,
    required this.items,
    required this.tombstones,
  });
}

class SyncPayloadCounts {
  final int historyCount;
  final int watchLaterCount;
  final int searchCount;

  const SyncPayloadCounts({
    required this.historyCount,
    required this.watchLaterCount,
    required this.searchCount,
  });

  int get total => historyCount + watchLaterCount;
}

class SyncPayloadV1 {
  final int schemaVersion;
  final int savedAt;
  final SyncCollectionSection<SyncHistoryEntry> history;
  final SyncCollectionSection<SyncWatchLaterEntry> watchLater;
  final SyncCollectionSection<SyncSearchEntry> searchHistory;
  final Map<String, SyncSettingEntry> settings;

  const SyncPayloadV1({
    this.schemaVersion = kSyncSchemaVersion,
    required this.savedAt,
    required this.history,
    required this.watchLater,
    required this.searchHistory,
    required this.settings,
  });

  factory SyncPayloadV1.empty(int nowMs) => SyncPayloadV1(
        savedAt: nowMs,
        history: const SyncCollectionSection(clearedAllAt: 0, items: {}, tombstones: {}),
        watchLater: const SyncCollectionSection(clearedAllAt: 0, items: {}, tombstones: {}),
        searchHistory: const SyncCollectionSection(clearedAllAt: 0, items: {}, tombstones: {}),
        settings: const {},
      );

  SyncPayloadCounts get counts => SyncPayloadCounts(
        historyCount: history.items.length,
        watchLaterCount: watchLater.items.length,
        searchCount: searchHistory.items.length,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'savedAt': savedAt,
        'sections': {
          'history': {
            'clearedAllAt': history.clearedAllAt,
            'items': history.items.map((k, v) => MapEntry(k, v.toJson())),
            'tombstones': history.tombstones,
          },
          'watchLater': {
            'clearedAllAt': watchLater.clearedAllAt,
            'items': watchLater.items.map((k, v) => MapEntry(k, v.toJson())),
            'tombstones': watchLater.tombstones,
          },
          'searchHistory': {
            'clearedAllAt': searchHistory.clearedAllAt,
            'items': searchHistory.items.map((k, v) => MapEntry(k, v.toJson())),
            'tombstones': searchHistory.tombstones,
          },
          'settings': {
            'values': settings.map((k, v) => MapEntry(k, v.toJson())),
          },
        },
      };
}

class SyncMerge {
  static String canonicalMediaKey({
    required String title,
    bool? isComics,
    bool? isMovie,
    bool? isNovel,
  }) {
    final novel = isNovel == true;
    final comics = !novel && isComics == true;
    final movie = !novel && !comics && isMovie == true;
    return '${title.trim()}|$comics|$movie|$novel';
  }

  static String? canonicalKeyFromHistoryStorageKey(String storageKey) {
    if (!storageKey.startsWith('historyItem:')) return null;
    final parts = storageKey.split(':');
    if (parts.length < 4) return null;
    parts.removeAt(0);
    final flags = <String>[];
    while (parts.isNotEmpty &&
        flags.length < 3 &&
        (parts.last == 'true' || parts.last == 'false')) {
      flags.insert(0, parts.removeLast());
    }
    if (parts.isEmpty || (flags.length != 2 && flags.length != 3)) return null;
    final title = parts.join(':').trim();
    final isComics = flags[0] == 'true';
    final isMovie = flags[1] == 'true';
    final isNovel = flags.length == 3 ? flags[2] == 'true' : false;
    return canonicalMediaKey(
      title: title,
      isComics: isComics,
      isMovie: isMovie,
      isNovel: isNovel,
    );
  }

  static String normalizeSettingValue(String key, String raw) {
    if (key == 'colorScheme') return DatabaseManager.normalizeColorScheme(raw);
    if (key == 'audioMixingMode') return DatabaseManager.normalizeAudioMixingMode(raw);
    return DatabaseManager.normalizeBoolString(raw);
  }

  static bool _isValidNonNegNum(Object? v) {
    return v is num && v.isFinite && v >= 0;
  }

  static Map<String, int> _validateTombstones(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Data tombstone sync tidak valid');
    }
    final out = <String, int>{};
    for (final entry in raw.entries) {
      if (!_isValidNonNegNum(entry.value)) {
        throw const FormatException('Timestamp tombstone sync tidak valid');
      }
      out[entry.key.toString()] = (entry.value as num).toInt();
    }
    return out;
  }

  static ({HistoryItem item, bool repaired}) _validateHistoryItem(
    Object? raw, {
    bool salvage = false,
    int? fallbackDate,
  }) {
    if (raw is! Map) throw const FormatException('Item riwayat sync tidak valid');
    final title = raw['title'];
    final link = raw['link'];
    final thumb = raw['thumbnailUrl'];
    final date = raw['date'];
    final ep = raw['episode'];
    final res = raw['resolution'];
    final dur = raw['lastDuration'];

    if (title is! String || title.trim().isEmpty || link is! String) {
      throw const FormatException('Field item riwayat sync tidak valid');
    }

    bool repaired = false;

    final String safeThumb;
    if (thumb is String) {
      safeThumb = thumb;
    } else if (salvage && thumb == null) {
      safeThumb = '';
      repaired = true;
    } else {
      throw const FormatException('Field item riwayat sync tidak valid');
    }

    final int safeDate;
    if (_isValidNonNegNum(date)) {
      safeDate = (date as num).toInt();
    } else if (salvage && date == null && _isValidNonNegNum(fallbackDate)) {
      safeDate = fallbackDate!;
      repaired = true;
    } else {
      throw const FormatException('Field item riwayat sync tidak valid');
    }

    if (ep != null && ep is! String) {
      throw const FormatException('Field item riwayat sync tidak valid');
    }
    if (res != null && res is! String) {
      throw const FormatException('Field item riwayat sync tidak valid');
    }
    if (dur != null && (dur is! num || !dur.isFinite)) {
      throw const FormatException('Field item riwayat sync tidak valid');
    }

    return (
      repaired: repaired,
      item: HistoryItem(
        title: title.trim(),
        episode: ep as String?,
        link: link,
        thumbnailUrl: safeThumb,
        date: safeDate,
        isMovie: raw['isMovie'] == true,
        isComics: raw['isComics'] == true,
        isNovel: raw['isNovel'] == true,
        resolution: res as String?,
        lastDuration: (dur as num?)?.toDouble(),
      ),
    );
  }

  static ({WatchLaterItem item, bool repaired}) _validateWatchLaterItem(
    Object? raw, {
    bool salvage = false,
    int? fallbackDate,
  }) {
    if (raw is! Map) throw const FormatException('Item tonton nanti sync tidak valid');
    final title = raw['title'];
    final link = raw['link'];
    final rating = raw['rating'];
    final releaseYear = raw['releaseYear'];
    final thumb = raw['thumbnailUrl'];
    final date = raw['date'];
    final genre = raw['genre'];

    if (title is! String || title.trim().isEmpty || link is! String) {
      throw const FormatException('Field item tonton nanti sync tidak valid');
    }

    bool repaired = false;

    String readStr(Object? v) {
      if (v is String) return v;
      if (salvage && v == null) {
        repaired = true;
        return '';
      }
      throw const FormatException('Field item tonton nanti sync tidak valid');
    }

    final safeRating = readStr(rating);
    final safeReleaseYear = readStr(releaseYear);
    final safeThumb = readStr(thumb);

    final int safeDate;
    if (_isValidNonNegNum(date)) {
      safeDate = (date as num).toInt();
    } else if (salvage && date == null && _isValidNonNegNum(fallbackDate)) {
      safeDate = fallbackDate!;
      repaired = true;
    } else {
      throw const FormatException('Field item tonton nanti sync tidak valid');
    }

    final List<String> safeGenre;
    if (genre is List) {
      safeGenre = genre.map((e) => e.toString()).toList();
    } else if (salvage && genre == null) {
      safeGenre = const [];
      repaired = true;
    } else {
      throw const FormatException('Field item tonton nanti sync tidak valid');
    }

    return (
      repaired: repaired,
      item: WatchLaterItem(
        link: link,
        title: title.trim(),
        rating: safeRating,
        releaseYear: safeReleaseYear,
        thumbnailUrl: safeThumb,
        date: safeDate,
        genre: safeGenre,
        isMovie: raw['isMovie'] == true,
        isComics: raw['isComics'] == true,
        isNovel: raw['isNovel'] == true,
      ),
    );
  }

  static ({HistoryItem item, bool repaired})? sanitizeLocalHistoryItem(
    Object? raw,
    int fallbackDate,
  ) {
    if (raw is! Map) return null;
    final title = raw['title'];
    final link = raw['link'];
    if (title is! String || title.trim().isEmpty || link is! String) return null;

    final safeFallback =
        fallbackDate > 0 ? fallbackDate : DateTime.now().millisecondsSinceEpoch;
    bool repaired = false;

    final thumbRaw = raw['thumbnailUrl'];
    final String safeThumb;
    if (thumbRaw is String) {
      safeThumb = thumbRaw;
    } else {
      safeThumb = '';
      repaired = true;
    }

    final dateRaw = raw['date'];
    final int safeDate;
    if (dateRaw is num && dateRaw.isFinite && dateRaw > 0) {
      safeDate = dateRaw.toInt();
    } else {
      safeDate = safeFallback;
      repaired = true;
    }

    final epRaw = raw['episode'];
    final String? safeEp;
    if (epRaw is String) {
      safeEp = epRaw;
    } else if (epRaw == null) {
      safeEp = null;
    } else {
      safeEp = null;
      repaired = true;
    }

    final resRaw = raw['resolution'];
    final String? safeRes;
    if (resRaw is String) {
      safeRes = resRaw;
    } else if (resRaw == null) {
      safeRes = null;
    } else {
      safeRes = null;
      repaired = true;
    }

    final durRaw = raw['lastDuration'];
    final double? safeDur;
    if (durRaw is num && durRaw.isFinite && durRaw >= 0) {
      safeDur = durRaw.toDouble();
    } else if (durRaw == null) {
      safeDur = null;
    } else {
      safeDur = null;
      repaired = true;
    }

    return (
      repaired: repaired,
      item: HistoryItem(
        title: title.trim(),
        episode: safeEp,
        link: link,
        thumbnailUrl: safeThumb,
        date: safeDate,
        isMovie: raw['isMovie'] == true,
        isComics: raw['isComics'] == true,
        isNovel: raw['isNovel'] == true,
        resolution: safeRes,
        lastDuration: safeDur,
      ),
    );
  }

  static ({WatchLaterItem item, bool repaired})? sanitizeLocalWatchLaterItem(
    Object? raw,
    int fallbackDate,
  ) {
    if (raw is! Map) return null;
    final title = raw['title'];
    final link = raw['link'];
    if (title is! String || title.trim().isEmpty || link is! String) return null;

    final safeFallback =
        fallbackDate > 0 ? fallbackDate : DateTime.now().millisecondsSinceEpoch;
    bool repaired = false;

    String coerceStr(Object? v) {
      if (v is String) return v;
      repaired = true;
      return '';
    }

    final safeRating = coerceStr(raw['rating']);
    final safeReleaseYear = coerceStr(raw['releaseYear']);
    final safeThumb = coerceStr(raw['thumbnailUrl']);

    final dateRaw = raw['date'];
    final int safeDate;
    if (dateRaw is num && dateRaw.isFinite && dateRaw > 0) {
      safeDate = dateRaw.toInt();
    } else {
      safeDate = safeFallback;
      repaired = true;
    }

    final genreRaw = raw['genre'];
    final List<String> safeGenre;
    if (genreRaw is List) {
      safeGenre = genreRaw.map((e) => e.toString()).toList();
    } else {
      safeGenre = const [];
      repaired = true;
    }

    return (
      repaired: repaired,
      item: WatchLaterItem(
        link: link,
        title: title.trim(),
        rating: safeRating,
        releaseYear: safeReleaseYear,
        thumbnailUrl: safeThumb,
        date: safeDate,
        genre: safeGenre,
        isMovie: raw['isMovie'] == true,
        isComics: raw['isComics'] == true,
        isNovel: raw['isNovel'] == true,
      ),
    );
  }

  static ({SyncPayloadV1 payload, bool repaired}) _validatePayloadInternal(
    Object? raw, {
    required bool salvage,
  }) {
    if (raw is! Map) throw const FormatException('Payload sync bukan objek');
    if (raw['schemaVersion'] != kSyncSchemaVersion) {
      throw const FormatException('Versi skema sync tidak didukung');
    }
    if (!_isValidNonNegNum(raw['savedAt'])) {
      throw const FormatException('Timestamp payload sync tidak valid');
    }
    final sections = raw['sections'];
    if (sections is! Map) throw const FormatException('Bagian data sync tidak lengkap');

    final hRaw = sections['history'];
    final wRaw = sections['watchLater'];
    final sRaw = sections['searchHistory'];
    final stRaw = sections['settings'];
    if (hRaw is! Map || wRaw is! Map || sRaw is! Map || stRaw is! Map) {
      throw const FormatException('Struktur kategori sync tidak valid');
    }

    bool repaired = false;
    final savedAt = (raw['savedAt'] as num).toInt();

    if (!_isValidNonNegNum(hRaw['clearedAllAt']) || hRaw['items'] is! Map) {
      throw const FormatException('Data riwayat sync tidak valid');
    }
    final historyItems = <String, SyncHistoryEntry>{};
    for (final entry in (hRaw['items'] as Map).entries) {
      final val = entry.value;
      if (val is! Map || !_isValidNonNegNum(val['updatedAt'])) {
        throw const FormatException('Entri riwayat sync tidak valid');
      }
      final updatedAt = (val['updatedAt'] as num).toInt();
      final validated = _validateHistoryItem(
        val['item'],
        salvage: salvage,
        fallbackDate: updatedAt > 0 ? updatedAt : savedAt,
      );
      if (validated.repaired) repaired = true;
      historyItems[entry.key.toString()] = SyncHistoryEntry(
        item: validated.item,
        updatedAt: updatedAt,
      );
    }

    if (!_isValidNonNegNum(wRaw['clearedAllAt']) || wRaw['items'] is! Map) {
      throw const FormatException('Data tonton nanti sync tidak valid');
    }
    final wlItems = <String, SyncWatchLaterEntry>{};
    for (final entry in (wRaw['items'] as Map).entries) {
      final val = entry.value;
      if (val is! Map || !_isValidNonNegNum(val['updatedAt'])) {
        throw const FormatException('Entri tonton nanti sync tidak valid');
      }
      final updatedAt = (val['updatedAt'] as num).toInt();
      final validated = _validateWatchLaterItem(
        val['item'],
        salvage: salvage,
        fallbackDate: updatedAt > 0 ? updatedAt : savedAt,
      );
      if (validated.repaired) repaired = true;
      wlItems[entry.key.toString()] = SyncWatchLaterEntry(
        item: validated.item,
        updatedAt: updatedAt,
      );
    }

    if (!_isValidNonNegNum(sRaw['clearedAllAt']) || sRaw['items'] is! Map) {
      throw const FormatException('Data riwayat pencarian sync tidak valid');
    }
    final searchItems = <String, SyncSearchEntry>{};
    for (final entry in (sRaw['items'] as Map).entries) {
      final val = entry.value;
      if (val is! Map || val['query'] is! String || !_isValidNonNegNum(val['updatedAt'])) {
        throw const FormatException('Entri riwayat pencarian sync tidak valid');
      }
      final trimmed = (val['query'] as String).trim();
      if (trimmed.isEmpty) continue;
      searchItems[entry.key.toString()] = SyncSearchEntry(
        query: trimmed,
        updatedAt: (val['updatedAt'] as num).toInt(),
      );
    }

    if (stRaw['values'] is! Map) {
      throw const FormatException('Data pengaturan sync tidak valid');
    }
    final settingsValues = <String, SyncSettingEntry>{};
    final rawValues = stRaw['values'] as Map;
    for (final key in kSyncSettingKeys) {
      final val = rawValues[key];
      if (val == null) continue;
      if (val is! Map || val['value'] is! String || !_isValidNonNegNum(val['updatedAt'])) {
        throw const FormatException('Entri pengaturan sync tidak valid');
      }
      settingsValues[key] = SyncSettingEntry(
        value: normalizeSettingValue(key, val['value'] as String),
        updatedAt: (val['updatedAt'] as num).toInt(),
      );
    }

    return (
      repaired: repaired,
      payload: SyncPayloadV1(
        savedAt: savedAt,
        history: SyncCollectionSection(
          clearedAllAt: (hRaw['clearedAllAt'] as num).toInt(),
          items: historyItems,
          tombstones: _validateTombstones(hRaw['tombstones']),
        ),
        watchLater: SyncCollectionSection(
          clearedAllAt: (wRaw['clearedAllAt'] as num).toInt(),
          items: wlItems,
          tombstones: _validateTombstones(wRaw['tombstones']),
        ),
        searchHistory: SyncCollectionSection(
          clearedAllAt: (sRaw['clearedAllAt'] as num).toInt(),
          items: searchItems,
          tombstones: _validateTombstones(sRaw['tombstones']),
        ),
        settings: settingsValues,
      ),
    );
  }

  static SyncPayloadV1 validatePayload(Object? raw) {
    return _validatePayloadInternal(raw, salvage: false).payload;
  }

  static ({SyncPayloadV1 payload, bool repaired}) validatePayloadWithRepair(Object? raw) {
    return _validatePayloadInternal(raw, salvage: true);
  }

  static SyncHistoryEntry _resolveHistoryWinner(SyncHistoryEntry a, SyncHistoryEntry b) {
    final sameEpisode =
        a.item.link == b.item.link && (a.item.episode ?? '') == (b.item.episode ?? '');
    final timeDiff = (a.updatedAt - b.updatedAt).abs();

    if (sameEpisode) {
      if (timeDiff <= kSameEpisodeTieWindowMs) {
        final durA = a.item.lastDuration ?? -1;
        final durB = b.item.lastDuration ?? -1;
        if (durA != durB) return durA > durB ? a : b;
        if (a.updatedAt != b.updatedAt) return a.updatedAt > b.updatedAt ? a : b;
        return a.item.date >= b.item.date ? a : b;
      }
      final winner = a.updatedAt > b.updatedAt ? a : b;
      final loser = identical(winner, a) ? b : a;
      if (winner.item.lastDuration == null &&
          loser.item.lastDuration != null &&
          timeDiff <= kDurationCarryWindowMs) {
        final w = winner.item;
        return SyncHistoryEntry(
          updatedAt: winner.updatedAt,
          item: HistoryItem(
            title: w.title,
            episode: w.episode,
            link: w.link,
            thumbnailUrl: w.thumbnailUrl,
            date: w.date,
            isMovie: w.isMovie,
            isComics: w.isComics,
            isNovel: w.isNovel,
            resolution: w.resolution,
            lastDuration: loser.item.lastDuration,
          ),
        );
      }
      return winner;
    }

    if (a.updatedAt != b.updatedAt) return a.updatedAt > b.updatedAt ? a : b;
    if (a.item.date != b.item.date) return a.item.date > b.item.date ? a : b;
    return a.item.link.compareTo(b.item.link) >= 0 ? a : b;
  }

  static bool _keepTombstone(int itemDelAt, int clearedAllAt, int nowServerMs) {
    return itemDelAt > clearedAllAt && (nowServerMs - itemDelAt) <= kTombstoneTtlMs;
  }

  static SyncPayloadV1 mergePayloads(
    SyncPayloadV1 local,
    SyncPayloadV1 remote,
    SyncScopes scopes,
    int nowServerMs,
  ) {
    // Disabled scopes preserve remote unchanged so one device never wipes another.
    final SyncCollectionSection<SyncHistoryEntry> mergedHistory;
    if (!scopes.history) {
      mergedHistory = remote.history;
    } else {
      final clearedAllAt = local.history.clearedAllAt > remote.history.clearedAllAt
          ? local.history.clearedAllAt
          : remote.history.clearedAllAt;
      final keys = <String>{
        ...local.history.items.keys,
        ...remote.history.items.keys,
        ...local.history.tombstones.keys,
        ...remote.history.tombstones.keys,
      };
      final items = <String, SyncHistoryEntry>{};
      final tombstones = <String, int>{};

      for (final key in keys) {
        final lEntry = local.history.items[key];
        final rEntry = remote.history.items[key];
        final lDel = local.history.tombstones[key] ?? 0;
        final rDel = remote.history.tombstones[key] ?? 0;
        final itemDelAt = lDel > rDel ? lDel : rDel;
        final delAt = itemDelAt > clearedAllAt ? itemDelAt : clearedAllAt;

        final SyncHistoryEntry? winner = (lEntry != null && rEntry != null)
            ? _resolveHistoryWinner(lEntry, rEntry)
            : (lEntry ?? rEntry);

        if (winner != null && winner.updatedAt > delAt) {
          items[key] = winner;
        } else if (_keepTombstone(itemDelAt, clearedAllAt, nowServerMs)) {
          tombstones[key] = itemDelAt;
        }
      }
      mergedHistory = SyncCollectionSection(
        clearedAllAt: clearedAllAt,
        items: items,
        tombstones: tombstones,
      );
    }

    final SyncCollectionSection<SyncWatchLaterEntry> mergedWatchLater;
    if (!scopes.watchLater) {
      mergedWatchLater = remote.watchLater;
    } else {
      final clearedAllAt = local.watchLater.clearedAllAt > remote.watchLater.clearedAllAt
          ? local.watchLater.clearedAllAt
          : remote.watchLater.clearedAllAt;
      final keys = <String>{
        ...local.watchLater.items.keys,
        ...remote.watchLater.items.keys,
        ...local.watchLater.tombstones.keys,
        ...remote.watchLater.tombstones.keys,
      };
      final items = <String, SyncWatchLaterEntry>{};
      final tombstones = <String, int>{};

      for (final key in keys) {
        final lEntry = local.watchLater.items[key];
        final rEntry = remote.watchLater.items[key];
        final lDel = local.watchLater.tombstones[key] ?? 0;
        final rDel = remote.watchLater.tombstones[key] ?? 0;
        final itemDelAt = lDel > rDel ? lDel : rDel;
        final delAt = itemDelAt > clearedAllAt ? itemDelAt : clearedAllAt;

        final SyncWatchLaterEntry? winner;
        if (lEntry != null && rEntry != null) {
          if (lEntry.updatedAt != rEntry.updatedAt) {
            winner = lEntry.updatedAt > rEntry.updatedAt ? lEntry : rEntry;
          } else {
            winner = lEntry.item.date >= rEntry.item.date ? lEntry : rEntry;
          }
        } else {
          winner = lEntry ?? rEntry;
        }

        if (winner != null && winner.updatedAt > delAt) {
          items[key] = winner;
        } else if (_keepTombstone(itemDelAt, clearedAllAt, nowServerMs)) {
          tombstones[key] = itemDelAt;
        }
      }
      mergedWatchLater = SyncCollectionSection(
        clearedAllAt: clearedAllAt,
        items: items,
        tombstones: tombstones,
      );
    }

    final SyncCollectionSection<SyncSearchEntry> mergedSearch;
    if (!scopes.searchHistory) {
      mergedSearch = remote.searchHistory;
    } else {
      final clearedAllAt = local.searchHistory.clearedAllAt > remote.searchHistory.clearedAllAt
          ? local.searchHistory.clearedAllAt
          : remote.searchHistory.clearedAllAt;
      final keys = <String>{
        ...local.searchHistory.items.keys,
        ...remote.searchHistory.items.keys,
        ...local.searchHistory.tombstones.keys,
        ...remote.searchHistory.tombstones.keys,
      };
      final alive = <SyncSearchEntry>[];
      final tombstones = <String, int>{};

      for (final key in keys) {
        final lEntry = local.searchHistory.items[key];
        final rEntry = remote.searchHistory.items[key];
        final lDel = local.searchHistory.tombstones[key] ?? 0;
        final rDel = remote.searchHistory.tombstones[key] ?? 0;
        final itemDelAt = lDel > rDel ? lDel : rDel;
        final delAt = itemDelAt > clearedAllAt ? itemDelAt : clearedAllAt;

        final SyncSearchEntry? winner;
        if (lEntry != null && rEntry != null) {
          winner = lEntry.updatedAt >= rEntry.updatedAt ? lEntry : rEntry;
        } else {
          winner = lEntry ?? rEntry;
        }

        if (winner != null && winner.updatedAt > delAt) {
          alive.add(SyncSearchEntry(
            query: winner.query.trim(),
            updatedAt: winner.updatedAt,
          ));
        } else if (_keepTombstone(itemDelAt, clearedAllAt, nowServerMs)) {
          tombstones[key] = itemDelAt;
        }
      }

      alive.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      final items = <String, SyncSearchEntry>{};
      for (final entry in alive.take(kMaxSearchHistory)) {
        items[entry.query] = entry;
      }
      mergedSearch = SyncCollectionSection(
        clearedAllAt: clearedAllAt,
        items: items,
        tombstones: tombstones,
      );
    }

    final Map<String, SyncSettingEntry> mergedSettings;
    if (!scopes.settings) {
      mergedSettings = remote.settings;
    } else {
      mergedSettings = {};
      for (final key in kSyncSettingKeys) {
        final lEntry = local.settings[key];
        final rEntry = remote.settings[key];
        final SyncSettingEntry? winner;
        if (lEntry != null && rEntry != null) {
          winner = lEntry.updatedAt >= rEntry.updatedAt ? lEntry : rEntry;
        } else {
          winner = lEntry ?? rEntry;
        }
        if (winner != null) {
          mergedSettings[key] = SyncSettingEntry(
            value: normalizeSettingValue(key, winner.value),
            updatedAt: winner.updatedAt,
          );
        }
      }
    }

    return SyncPayloadV1(
      savedAt: nowServerMs,
      history: mergedHistory,
      watchLater: mergedWatchLater,
      searchHistory: mergedSearch,
      settings: mergedSettings,
    );
  }

  /// Stamps clearedAllAt above remote timestamps so stale remote items stay deleted.
  static SyncPayloadV1 buildUseLocalOverridePayload(
    SyncPayloadV1 local,
    SyncPayloadV1 remote,
    SyncScopes scopes,
    int nowServerMs,
  ) {
    int maxStamp = nowServerMs;
    if (remote.history.clearedAllAt + 1 > maxStamp) {
      maxStamp = remote.history.clearedAllAt + 1;
    }
    if (remote.watchLater.clearedAllAt + 1 > maxStamp) {
      maxStamp = remote.watchLater.clearedAllAt + 1;
    }
    if (remote.searchHistory.clearedAllAt + 1 > maxStamp) {
      maxStamp = remote.searchHistory.clearedAllAt + 1;
    }

    final history = !scopes.history
        ? remote.history
        : SyncCollectionSection(
            clearedAllAt: maxStamp,
            items: local.history.items.map(
              (k, v) => MapEntry(
                k,
                SyncHistoryEntry(
                  item: v.item,
                  updatedAt: v.updatedAt > maxStamp + 1 ? v.updatedAt : maxStamp + 1,
                ),
              ),
            ),
            tombstones: const {},
          );

    final watchLater = !scopes.watchLater
        ? remote.watchLater
        : SyncCollectionSection(
            clearedAllAt: maxStamp,
            items: local.watchLater.items.map(
              (k, v) => MapEntry(
                k,
                SyncWatchLaterEntry(
                  item: v.item,
                  updatedAt: v.updatedAt > maxStamp + 1 ? v.updatedAt : maxStamp + 1,
                ),
              ),
            ),
            tombstones: const {},
          );

    final searchHistory = !scopes.searchHistory
        ? remote.searchHistory
        : SyncCollectionSection(
            clearedAllAt: maxStamp,
            items: local.searchHistory.items.map(
              (k, v) => MapEntry(
                k,
                SyncSearchEntry(
                  query: v.query.trim(),
                  updatedAt: v.updatedAt > maxStamp + 1 ? v.updatedAt : maxStamp + 1,
                ),
              ),
            ),
            tombstones: const {},
          );

    final settings = !scopes.settings
        ? remote.settings
        : local.settings.map(
            (k, v) => MapEntry(
              k,
              SyncSettingEntry(
                value: normalizeSettingValue(k, v.value),
                updatedAt: v.updatedAt > maxStamp + 1 ? v.updatedAt : maxStamp + 1,
              ),
            ),
          );

    return SyncPayloadV1(
      savedAt: nowServerMs,
      history: history,
      watchLater: watchLater,
      searchHistory: searchHistory,
      settings: settings,
    );
  }
}
