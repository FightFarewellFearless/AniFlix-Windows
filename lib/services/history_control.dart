import 'dart:convert';

import '../models/anime.dart';
import '../models/comics.dart';
import '../models/film.dart';
import '../models/history.dart';
import '../models/movie.dart';
import '../models/novel.dart';
import '../models/watch_later.dart';
import 'database_manager.dart';
import 'sync_merge.dart';
import 'sync_service.dart';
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
      title = targetData.title.trim();
      episode = targetData.chapter;
      thumbnailUrl = targetData.thumbnailUrl;
    } else if (targetData is ComicsReading &&
        isComics == true &&
        targetData.releaseDate == null) {
      title = targetData.title.trim();
      episode = (link.contains('softkomik') ? 'Chapter ' : '') + targetData.chapter;
      thumbnailUrl = targetData.thumbnailUrl;
    } else if (targetData is FilmDetailStream) {
      title = targetData.title.trim();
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
      title =
          (episodeIndex >= 0 ? rawTitle.substring(0, episodeIndex) : rawTitle).trim();
    }

    if (title.isEmpty) return;

    final bool novelFlag = isNovel == true;
    final bool comicsFlag = !novelFlag && isComics == true;
    final bool movieFlag = !novelFlag && !comicsFlag && isMovie == true;

    final db = DatabaseManager.instance;
    final dataKey = 'historyItem:$title:$comicsFlag:$movieFlag:$novelFlag';
    final legacyDataKey = 'historyItem:$title:$comicsFlag:$movieFlag';

    await db.mutate((tx) async {
      String? existing = await tx.get(dataKey);
      final deleteKeys = <String>[];

      if (existing == null && !novelFlag) {
        final legacyExist = await tx.get(legacyDataKey);
        if (legacyExist != null) {
          existing = legacyExist;
          deleteKeys.add(legacyDataKey);
        }
      }

      HistoryItem? existingItem;
      if (existing != null) {
        try {
          final decoded = jsonDecode(existing);
          if (decoded is Map) {
            existingItem = HistoryItem.fromJson(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {
          existingItem = null;
        }
      }

      final int? existingDate =
          (existingItem != null && existingItem.date > 0) ? existingItem.date : null;
      final int nextDate = (skipUpdateDate && existingDate != null)
          ? existingDate
          : DateTime.now().millisecondsSinceEpoch;

      final rawDuration = additionalData?.lastDuration ?? existingItem?.lastDuration;
      final double? safeDuration =
          (rawDuration != null && rawDuration.isFinite && rawDuration >= 0)
              ? rawDuration
              : null;

      final updated = HistoryItem(
        title: title,
        episode: episode,
        link: link,
        thumbnailUrl: thumbnailUrl,
        date: nextDate,
        isMovie: novelFlag || comicsFlag ? false : (movieFlag ? true : null),
        isComics: novelFlag ? false : (comicsFlag ? true : null),
        isNovel: novelFlag ? true : null,
        resolution: additionalData?.resolution ?? existingItem?.resolution,
        lastDuration: safeDuration,
      );

      final encoded = jsonEncode(updated.toJson());
      // DatabaseManager maintains `historyKeys` in memory sorted by `date` and skips
      // no-op writes, so only this single ~300-byte entry is ever written to SQLite WAL.
      if (deleteKeys.isEmpty) {
        await tx.set(dataKey, encoded);
      } else {
        await tx.setBatch({dataKey: encoded}, deleteKeys: deleteKeys);
      }

      // Record mutation before releasing the DB queue so an in-flight sync sees it atomically.
      final bool isProgressOnly =
          skipUpdateDate && existingDate != null && deleteKeys.isEmpty;
      SyncService.instance.recordHistoryMutation(
        SyncMerge.canonicalMediaKey(
          title: title,
          isComics: comicsFlag,
          isMovie: movieFlag,
          isNovel: novelFlag,
        ),
        isProgressOnly: isProgressOnly,
      );
    });
  }

  /// Port of `src/utils/setFilmStreamHistory.ts` (called on initial stream open,
  /// NOT on periodic playback progress updates).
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
