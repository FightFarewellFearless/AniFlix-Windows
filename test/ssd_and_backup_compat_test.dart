import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:aniflix/models/anime.dart';
import 'package:aniflix/models/comics.dart';
import 'package:aniflix/models/film.dart';
import 'package:aniflix/models/history.dart';
import 'package:aniflix/models/novel.dart';
import 'package:aniflix/models/watch_later.dart';
import 'package:aniflix/services/cbz_service.dart';
import 'package:aniflix/services/database_manager.dart';
import 'package:aniflix/services/history_control.dart';

const Map<String, dynamic> _testDefaults = {
  'anime4kPreset': 'mode_a_fast',
  'audioMixingMode': 'auto',
  'colorScheme': 'auto',
  'enableBatteryTimeInfo': 'false',
  'enableNowPlayingNotification': 'false',
  'historyKeyCollectionsOrder': '[]',
  'searchHistory': '[]',
  'videoUpscalerMode': 'off',
  'vsrAutoSwitchGpu': 'true',
  'vsrScaleFactor': 'auto',
  'watchLater': '[]',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SSD write reduction & SQLite WAL optimization', () {
    late Directory tempDir;
    late String dbPath;
    final db = DatabaseManager.instance;

    setUp(() async {
      await db.closeForTest();
      tempDir = await Directory.systemTemp.createTemp('aniflix_ssd_test_');
      dbPath = p.join(tempDir.path, 'aniflix_kv.db');
    });

    tearDown(() async {
      await db.closeForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('enables WAL mode, removes legacy historyKeyCollectionsOrder row, and skips identical writes', () async {
      // Seed a legacy DB containing a monolithic historyKeyCollectionsOrder row & legacy 'mix' audio mode.
      sqfliteFfiInit();
      final rawDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (d, _) async {
            await d.execute(
              'CREATE TABLE kv_store (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            );
          },
        ),
      );
      const oldAnimeKey = 'historyItem:Frieren:false:false:false';
      await rawDb.insert('kv_store', {
        'key': oldAnimeKey,
        'value': jsonEncode({
          'title': 'Frieren',
          'episode': 'Episode 1',
          'link': 'https://otakudesu.blog/episode/frieren-ep-1/',
          'thumbnailUrl': 'https://img.example/frieren.jpg',
          'date': 1700000001000,
        }),
      });
      await rawDb.insert('kv_store', {
        'key': 'historyKeyCollectionsOrder',
        'value': jsonEncode([oldAnimeKey]),
      });
      await rawDb.insert('kv_store', {
        'key': 'audioMixingMode',
        'value': 'mix',
      });
      await rawDb.close();

      await db.init(customDbPath: dbPath, defaultsOverride: _testDefaults);

      // Verify legacy 'mix' normalized to Android-compatible 'mixWithOthers'.
      expect(db.getSync('audioMixingMode'), equals('mixWithOthers'));
      expect(db.historyKeys, equals([oldAnimeKey]));

      // Inspect raw SQLite table using a separate connection so closing it does not close DatabaseManager's instance.
      final inspectDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(singleInstance: false, readOnly: true),
      );
      final journalRows = await inspectDb.rawQuery('PRAGMA journal_mode;');
      expect(
        journalRows.first.values.first.toString().toLowerCase(),
        equals('wal'),
      );
      final orderRows = await inspectDb.query(
        'kv_store',
        where: 'key = ?',
        whereArgs: ['historyKeyCollectionsOrder'],
      );
      expect(orderRows, isEmpty);
      await inspectDb.close();

      // Repeatedly saving identical progress (e.g. while video is paused) must cause ZERO SQLite disk writes.
      const stream = FilmDetailStream(
        streamingLink: 'https://cdn.example/master.m3u8',
        subtitleLink: null,
        title: 'Inception',
        originalLanguage: 'en',
        country: 'US',
        releaseDate: '2010',
        backgroundImage: '',
        rating: '8.8',
        genres: ['Sci-Fi'],
        synopsis: '',
        thumbnailUrl: 'https://img.example/inc.jpg',
        season: '1',
        episode: null,
        variants: [],
        renewalToken: '',
        claimExpiresAt: 0,
        expiresTokenAt: 0,
      );

      await HistoryControl.setFilmStreamHistory('https://z4.idlixku.com/movie/inception', stream);
      final writesAfterOpen = db.debugDiskWriteCount;

      await HistoryControl.setHistory(
        targetData: stream,
        link: 'https://z4.idlixku.com/movie/inception',
        skipUpdateDate: true,
        isMovie: true,
        additionalData: const HistoryAdditionalData(
          lastDuration: 120,
          resolution: '1080p',
        ),
      );
      expect(db.debugDiskWriteCount, equals(writesAfterOpen + 1));

      // Simulate 50 identical progress ticks (e.g. paused player or unmoved scroll): 0 disk writes!
      for (int i = 0; i < 50; i++) {
        await HistoryControl.setHistory(
          targetData: stream,
          link: 'https://z4.idlixku.com/movie/inception',
          skipUpdateDate: true,
          isMovie: true,
          additionalData: const HistoryAdditionalData(
            lastDuration: 120,
            resolution: '1080p',
          ),
        );
      }
      expect(db.debugDiskWriteCount, equals(writesAfterOpen + 1));

      // Clearing all history executes in 1 single SQLite statement, not N deletes.
      final beforeClear = db.debugDiskWriteCount;
      await db.clearAllHistory();
      expect(db.historyKeys, isEmpty);
      expect(db.debugDiskWriteCount, equals(beforeClear + 1));
    });

    test('CbzService.readCbzInMemory decodes sorted pages in RAM without writing temp files', () async {
      final archive = Archive()
        ..addFile(ArchiveFile('02.png', 4, [10, 20, 30, 40]))
        ..addFile(ArchiveFile('01.jpg', 3, [1, 2, 3]))
        ..addFile(ArchiveFile('notes.txt', 2, [99, 100]));
      final cbzBytes = ZipEncoder().encode(archive);
      final cbzFile = File(p.join(tempDir.path, 'chapter1.cbz'));
      await cbzFile.writeAsBytes(cbzBytes);

      final pages = await CbzService.readCbzInMemory(cbzFile.path);
      expect(pages.length, equals(2));
      expect(pages[0].name, equals('01.jpg'));
      expect(pages[0].bytes, equals([1, 2, 3]));
      expect(pages[1].name, equals('02.png'));
      expect(pages[1].bytes, equals([10, 20, 30, 40]));
    });
  });

  group('Android <-> Windows mutual backup & restore compatibility', () {
    late Directory tempDir;
    late String dbPath;
    final db = DatabaseManager.instance;

    setUp(() async {
      await db.closeForTest();
      tempDir = await Directory.systemTemp.createTemp('aniflix_backup_compat_');
      dbPath = p.join(tempDir.path, 'aniflix_kv.db');
      await db.init(customDbPath: dbPath, defaultsOverride: _testDefaults);
    });

    tearDown(() async {
      await db.closeForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('restores Android backup with non-destructive date merge, BOM/wrapped base64, and Android audioMixingMode', () async {
      // Seed existing local Windows data:
      // - Frieren with NEWER date (should win over older Android backup entry)
      // - One Piece with OLDER date (should be updated by newer Android backup entry)
      await db.set('searchHistory', jsonEncode(['bleach', 'naruto']));
      await db.set(
        'watchLater',
        jsonEncode([
          const WatchLaterItem(
            link: 'https://otakudesu.blog/anime/local-newer/',
            title: 'Local Anime',
            rating: '8.9',
            releaseYear: '2026',
            thumbnailUrl: 'https://img.example/local.jpg',
            date: 1700000090000,
            genre: ['Fantasy'],
          ).toJson(),
        ]),
      );
      await db.migrateOldHistory([
        const HistoryItem(
          title: 'Frieren',
          episode: 'Episode 10',
          link: 'https://otakudesu.blog/episode/frieren-10/',
          thumbnailUrl: 'https://img.example/frieren.jpg',
          date: 1700000099000, // newer than Android backup
          lastDuration: 900,
        ),
        const HistoryItem(
          title: 'One Piece',
          episode: 'Episode 1100',
          link: 'https://otakudesu.blog/episode/op-1100/',
          thumbnailUrl: 'https://img.example/op.jpg',
          date: 1700000010000, // older than Android backup
          lastDuration: 120,
        ),
      ]);

      // Build an authentic Android Setting.tsx backup JSON payload.
      final androidBackupPayload = {
        'audioMixingMode': 'duckOthers',
        'colorScheme': 'dark',
        'enableBatteryTimeInfo': 'true',
        'enableNowPlayingNotification': 'true',
        'searchHistory': jsonEncode(['solo leveling', 'naruto', 'dandadan']),
        'watchLater': jsonEncode([
          {
            'link': 'https://komiku.org/manga/solo-leveling/',
            'title': 'Solo Leveling',
            'rating': 'Komik',
            'releaseYear': '2024',
            'thumbnailUrl': 'https://img.example/sl.jpg',
            'date': 1700000080000,
            'genre': ['Action'],
            'isComics': true,
          },
          {
            'link': 'https://otakudesu.blog/anime/local-older/',
            'title': 'Local Anime',
            'rating': '8.0',
            'releaseYear': '2025',
            'thumbnailUrl': 'https://img.example/local_old.jpg',
            'date': 1700000020000, // older than Windows local WatchLater
            'genre': ['Fantasy'],
          },
        ]),
        'history': jsonEncode([
          {
            'lastDuration': 420,
            'title': 'Frieren',
            'episode': 'Episode 8',
            'link': 'https://otakudesu.blog/episode/frieren-8/',
            'thumbnailUrl': 'https://img.example/frieren.jpg',
            'date': 1700000050000, // older -> local Windows Episode 10 must stay!
          },
          {
            'lastDuration': 1320,
            'resolution': '720p',
            'title': 'One Piece',
            'episode': 'Episode 1105',
            'link': 'https://otakudesu.blog/episode/op-1105/',
            'thumbnailUrl': 'https://img.example/op.jpg',
            'date': 1700000075000, // newer -> must replace local Episode 1100!
          },
          {
            'lastDuration': 12,
            'title': 'Solo Leveling',
            'episode': 'Chapter 15',
            'link': 'https://komiku.org/solo-leveling-chapter-15/',
            'thumbnailUrl': 'https://img.example/sl.jpg',
            'date': 1700000085000,
            'isMovie': false,
            'isComics': true,
          },
          {
            'lastDuration': 65,
            'title': 'Overlord',
            'episode': 'Volume 1 Chapter 2',
            'link': 'https://meionovels.com/novel/overlord/vol-1-ch-2/',
            'thumbnailUrl': 'https://img.example/overlord.jpg',
            'date': 1700000095000,
            'isMovie': false,
            'isComics': false,
            'isNovel': true,
          },
        ]),
      };

      final rawB64 = base64Encode(utf8.encode(jsonEncode(androidBackupPayload)));
      // Add UTF-8 BOM and 76-char line breaks to verify resilient Base64 decoding.
      final wrappedWithBom =
          '\uFEFF${rawB64.substring(0, 40)}\r\n${rawB64.substring(40)}\n';

      final writesBeforeRestore = db.debugDiskWriteCount;
      final decodedMap = DatabaseManager.decodeBackupContent(wrappedWithBom);
      await db.restoreFromBackupMap(decodedMap);

      // Entire restore committed in 1 single SQLite transaction!
      expect(db.debugDiskWriteCount, equals(writesBeforeRestore + 1));

      expect(db.getSync('audioMixingMode'), equals('duckOthers'));
      expect(db.getSync('colorScheme'), equals('dark'));
      expect(db.getSync('enableBatteryTimeInfo'), equals('true'));
      expect(db.getSync('enableNowPlayingNotification'), equals('true'));

      // Verify searchHistory merged without duplicates (matching Android restoreSearchHistory).
      final mergedSearch =
          (jsonDecode(db.getSync('searchHistory')!) as List<dynamic>).cast<String>();
      expect(
        mergedSearch,
        equals(['solo leveling', 'dandadan', 'bleach', 'naruto']),
      );

      // Verify watchLater merged by newest date without losing Local Anime (newer).
      final mergedWl = (jsonDecode(db.getSync('watchLater')!) as List<dynamic>)
          .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      expect(mergedWl.length, equals(2));
      expect(mergedWl[0].title, equals('Local Anime'));
      expect(mergedWl[0].link, equals('https://otakudesu.blog/anime/local-newer/'));
      expect(mergedWl[1].title, equals('Solo Leveling'));
      expect(mergedWl[1].isComics, isTrue);

      // Verify history order & date-based merge.
      expect(db.historyKeys.length, equals(4));
      final frieren = HistoryItem.fromJson(
        jsonDecode(db.getSync('historyItem:Frieren:false:false:false')!)
            as Map<String, dynamic>,
      );
      expect(frieren.episode, equals('Episode 10'));
      expect(frieren.lastDuration, equals(900));

      final onePiece = HistoryItem.fromJson(
        jsonDecode(db.getSync('historyItem:One Piece:false:false:false')!)
            as Map<String, dynamic>,
      );
      expect(onePiece.episode, equals('Episode 1105'));
      expect(onePiece.lastDuration, equals(1320));
    });

    test('exports Windows backup matching strict Android Setting.tsx & ComicsReading.tsx contracts', () async {
      // Write all 4 content types via HistoryControl just like Windows screens do.
      const animeStream = AniStreaming(
        title: 'Dandadan Episode 4',
        streamingLink: 'https://cdn.example/dandadan.mp4',
        streamingType: 'raw',
        downloadLink: '',
        resolution: '720p',
        resolutionRaw: [],
        reqNonceAction: '',
        reqResolutionWithNonceAction: '',
        episodeData: EpisodeNavigationData(animeDetail: 'https://otakudesu.blog/anime/dandadan/'),
        thumbnailUrl: 'https://img.example/dandadan.jpg',
      );
      await HistoryControl.setHistory(
        targetData: animeStream,
        link: 'https://otakudesu.blog/episode/dandadan-4/',
        additionalData: const HistoryAdditionalData(lastDuration: 540, resolution: '720p'),
      );

      const filmStream = FilmDetailStream(
        streamingLink: 'https://cdn.example/interstellar.m3u8',
        subtitleLink: null,
        title: 'Interstellar',
        originalLanguage: 'en',
        country: 'US',
        releaseDate: '2014',
        backgroundImage: '',
        rating: '8.7',
        genres: ['Sci-Fi'],
        synopsis: '',
        thumbnailUrl: 'https://img.example/interstellar.jpg',
        season: '1',
        episode: null,
        variants: [],
        renewalToken: '',
        claimExpiresAt: 0,
        expiresTokenAt: 0,
      );
      await HistoryControl.setFilmStreamHistory(
        'https://z4.idlixku.com/movie/interstellar',
        filmStream,
        historyData: const HistoryAdditionalData(lastDuration: 1845, resolution: '1080p'),
      );

      const comicsReading = ComicsReading(
        title: 'Blue Lock Chapter 250',
        chapter: '250',
        thumbnailUrl: 'https://img.example/bluelock.jpg',
        comicImages: ['https://img.example/1.jpg', 'https://img.example/2.jpg'],
        releaseDate: '2026',
      );
      await HistoryControl.setHistory(
        targetData: comicsReading,
        link: 'https://komiku.org/blue-lock-chapter-250/',
        isMovie: false,
        isComics: true,
        additionalData: const HistoryAdditionalData(lastDuration: 8.6), // fractional input must serialize as integer!
      );

      const novelReading = NovelReading(
        title: ' Mushoku Tensei ',
        chapter: 'Chapter 12',
        thumbnailUrl: 'https://img.example/mt.jpg',
        htmlReading: '<p>Hello</p>',
      );
      await HistoryControl.setHistory(
        targetData: novelReading,
        link: 'https://meionovels.com/novel/mushoku-tensei/chapter-12/',
        isMovie: false,
        isComics: false,
        isNovel: true,
        additionalData: const HistoryAdditionalData(lastDuration: 73.4),
      );

      await db.set('audioMixingMode', 'mix'); // legacy value must export as 'mixWithOthers'

      final exportedBase64 = await db.exportBackupBase64();
      // Simulate Android: JSON.parse(Buffer.from(data, 'base64').toString('utf8'))
      final androidParsed =
          jsonDecode(utf8.decode(base64Decode(exportedBase64))) as Map<String, dynamic>;

      expect(
        androidParsed.keys.toSet(),
        equals({
          'audioMixingMode',
          'colorScheme',
          'enableBatteryTimeInfo',
          'enableNowPlayingNotification',
          'history',
          'searchHistory',
          'watchLater',
        }),
      );
      expect(androidParsed['audioMixingMode'], equals('mixWithOthers'));

      final historyJsonList =
          (jsonDecode(androidParsed['history'] as String) as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(historyJsonList.length, equals(4));

      final animeJson = historyJsonList.firstWhere((e) => e['title'] == 'Dandadan');
      expect(animeJson.containsKey('isMovie'), isFalse);
      expect(animeJson.containsKey('isComics'), isFalse);
      expect(animeJson.containsKey('isNovel'), isFalse);
      expect(animeJson['lastDuration'], isA<int>());
      expect(animeJson['lastDuration'], equals(540));

      final filmJson = historyJsonList.firstWhere((e) => e['title'] == 'Interstellar');
      expect(filmJson['isMovie'], isTrue);
      expect(filmJson.containsKey('isComics'), isFalse);
      expect(filmJson.containsKey('isNovel'), isFalse);

      final comicsJson = historyJsonList.firstWhere((e) => e['title'] == 'Blue Lock');
      expect(comicsJson['isMovie'], isFalse);
      expect(comicsJson['isComics'], isTrue);
      expect(comicsJson.containsKey('isNovel'), isFalse);
      // Must be exact integer so Android ComicsReading `document.getElementById('${lastDuration}')` matches `<img id="9">`.
      expect(comicsJson['lastDuration'], isA<int>());
      expect(comicsJson['lastDuration'], equals(9));

      final novelJson = historyJsonList.firstWhere((e) => e['title'] == 'Mushoku Tensei');
      expect(novelJson['isMovie'], isFalse);
      expect(novelJson['isComics'], isFalse);
      expect(novelJson['isNovel'], isTrue);
      expect(novelJson['lastDuration'], isA<int>());
      expect(novelJson['lastDuration'], equals(73));
    });
  });
}
