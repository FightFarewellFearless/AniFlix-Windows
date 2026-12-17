import 'dart:convert';

import '../models/anime.dart';
import '../models/comics.dart';
import '../models/film.dart';
import '../models/history.dart';
import '../models/movie.dart';
import '../models/novel.dart';
import '../models/watch_later.dart';
import 'database_manager.dart';
import 'watch_later_control.dart';

class HistoryControl {
  static Future<void> setHistory({
    required Object targetData,
    required String link,
    bool skipUpdateDate = false,
    HistoryAdditionalData? additionalData,
    bool? isMovie,
    bool? isComics,
    bool? isNovel,
  }) async {
    late final String title;
    String? episode;
    late final String thumbnailUrl;

    if (targetData is NovelReading && isNovel == true) {
      title = targetData.title;
      episode = targetData.chapter;
      thumbnailUrl = targetData.thumbnailUrl;
    } else if (targetData is ComicsReading && isComics == true && targetData.releaseDate == null) {
      title = targetData.title;
      episode = (link.contains('softkomik') ? 'Chapter ' : '') + targetData.chapter;
      thumbnailUrl = targetData.thumbnailUrl;
    } else if (targetData is FilmDetailStream) {
      title = targetData.title;
      episode = targetData.episode != null
          ? 'Season ${targetData.season} Episode ${targetData.episode}'
          : null;
      thumbnailUrl = targetData.thumbnailUrl;
    } else {
      final String rawTitle;
      if (targetData is AniStreaming) {
        rawTitle = targetData.title;
        thumbnailUrl = targetData.thumbnailUrl;
      } else if (targetData is MovieStreamingDetail) {
        rawTitle = targetData.title;
        thumbnailUrl = targetData.thumbnailUrl;
      } else if (targetData is ComicsReading) {
        rawTitle = targetData.title;
        thumbnailUrl = targetData.thumbnailUrl;
      } else {
        throw ArgumentError('Unsupported targetData type: ${targetData.runtimeType}');
      }

      final keyword = (isComics == true) ? 'chapter' : 'episode';
      final episodeIndex = rawTitle.toLowerCase().lastIndexOf(keyword);
      episode = episodeIndex < 0 ? null : rawTitle.substring(episodeIndex).trim();
      title = (episodeIndex >= 0 ? rawTitle.substring(0, episodeIndex) : rawTitle).trim();
    }

    final db = DatabaseManager.instance;
    final dataKey =
        'historyItem:$title:${isComics ?? false}:${isMovie ?? false}:${isNovel ?? false}';
    final legacyDataKey =
        'historyItem:$title:${isComics ?? false}:${isMovie ?? false}';

    String? existing = await db.get(dataKey);
    bool hasMigrated = false;

    if (existing == null && isNovel != true) {
      final legacyExist = await db.get(legacyDataKey);
      if (legacyExist != null) {
        existing = legacyExist;
        hasMigrated = true;
        await db.delete(legacyDataKey);
      }
    }

    final existingItem = existing != null
        ? HistoryItem.fromJson(jsonDecode(existing) as Map<String, dynamic>)
        : null;

    if (existing == null || hasMigrated || !skipUpdateDate) {
      final orderRaw = (await db.get('historyKeyCollectionsOrder')) ?? '[]';
      final List<String> keyOrder =
          (jsonDecode(orderRaw) as List<dynamic>).map((e) => e.toString()).toList();

      if (hasMigrated) {
        keyOrder.remove(legacyDataKey);
      }

      if (existing == null || hasMigrated) {
        if (!keyOrder.contains(dataKey)) {
          keyOrder.insert(0, dataKey);
        }
      } else if (!skipUpdateDate) {
        keyOrder.remove(dataKey);
        keyOrder.insert(0, dataKey);
      }

      await db.set('historyKeyCollectionsOrder', jsonEncode(keyOrder));
    }

    final updated = HistoryItem(
      title: title,
      episode: episode,
      link: link,
      thumbnailUrl: thumbnailUrl,
      date: skipUpdateDate
          ? (existingItem?.date ?? DateTime.now().millisecondsSinceEpoch)
          : DateTime.now().millisecondsSinceEpoch,
      isMovie: isMovie,
      isComics: isComics,
      isNovel: isNovel,
      resolution: additionalData?.resolution ?? existingItem?.resolution,
      lastDuration: additionalData?.lastDuration ?? existingItem?.lastDuration,
    );

    await db.set(dataKey, jsonEncode(updated.toJson()));
  }

  /// Port of `src/utils/setFilmStreamHistory.ts`.
  static Future<String?> setFilmStreamHistory(
    String link,
    FilmDetailStream data, {
    HistoryAdditionalData? historyData,
  }) async {
    final title = data.title.trim();
    final db = DatabaseManager.instance;
    final watchLaterRaw = (await db.get('watchLater')) ?? '[]';
    final List<WatchLaterItem> watchLater = (jsonDecode(watchLaterRaw) as List<dynamic>)
        .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    final idx = watchLater.indexWhere(
      (z) => z.title.trim() == title && z.isMovie == true,
    );
    String? removedTitle;
    if (idx >= 0) {
      await WatchLaterControl.deleteAt(idx);
      removedTitle = title;
    }

    await setHistory(
      targetData: data,
      link: link,
      skipUpdateDate: false,
      additionalData: historyData,
      isMovie: true,
    );
    return removedTitle;
  }
}
