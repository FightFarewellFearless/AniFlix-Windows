import 'dart:convert';
import 'dart:io';

import 'package:aniflix/services/database_manager.dart';
import 'package:aniflix/services/download_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DownloadTask serialization & DownloadService persistence', () {
    test('DownloadTask.toJson / fromJson round-trips video and CBZ tasks', () {
      final videoTask = DownloadTask(
        id: 't1',
        url: 'https://example.com/ep1.mp4',
        title: 'Anime Ep 1',
        resolution: '1080p',
        headers: const {'Referer': 'https://example.com/'},
        fileName: 'Anime Ep 1 1080p.mp4',
        savePath: r'C:\Downloads\Anime Ep 1 1080p.mp4',
        receivedBytes: 1024,
        totalBytes: 4096,
        status: DownloadStatus.queued,
        startedAt: DateTime(2026, 1, 2, 3, 4, 5),
      );
      final restoredVideo = DownloadTask.fromJson(videoTask.toJson());
      expect(restoredVideo.id, 't1');
      expect(restoredVideo.status, DownloadStatus.queued);
      expect(restoredVideo.isQueued, isTrue);
      expect(restoredVideo.isCbz, isFalse);
      expect(restoredVideo.headers?['Referer'], 'https://example.com/');
      expect(restoredVideo.receivedBytes, 1024);
      expect(restoredVideo.totalBytes, 4096);

      final cbzTask = DownloadTask(
        id: 't2',
        url: 'https://example.com/p1.jpg',
        title: 'Manga',
        resolution: 'CBZ',
        fileName: 'Manga - Ch 1.cbz',
        savePath: r'C:\Downloads\Manga - Ch 1.cbz',
        isCbz: true,
        cbzImageUrls: const ['https://example.com/p1.jpg', 'https://example.com/p2.jpg'],
        receivedBytes: 1,
        totalBytes: 2,
        status: DownloadStatus.downloading,
      );
      final restoredCbz = DownloadTask.fromJson(cbzTask.toJson());
      expect(restoredCbz.isCbz, isTrue);
      expect(restoredCbz.cbzImageUrls?.length, 2);
      expect(restoredCbz.etaSeconds, isNull);
    });

    test('loadPersistedTasks restores downloading/queued tasks as paused and clamps concurrency', () async {
      final tempDir = await Directory.systemTemp.createTemp('aniflix_dl_test_');
      try {
        final dbPath = p.join(tempDir.path, 'test.db');
        await DatabaseManager.instance.init(
          customDbPath: dbPath,
          defaultsOverride: const {
            'audioMixingMode': 'auto',
            'colorScheme': 'auto',
            'enableBatteryTimeInfo': 'false',
            'enableNowPlayingNotification': 'false',
            'searchHistory': '[]',
            'watchLater': '[]',
          },
        );

        final ds = DownloadService.instance;
        ds.tasks.clear();

        await ds.setMaxConcurrentDownloads(99);
        expect(ds.maxConcurrentDownloads, 8);
        await ds.setMaxConcurrentDownloads(0);
        expect(ds.maxConcurrentDownloads, 1);
        await ds.setMaxConcurrentDownloads(2);
        expect(ds.maxConcurrentDownloads, 2);

        final payload = jsonEncode([
          DownloadTask(
            id: 'active_1',
            url: 'https://example.com/a.mp4',
            title: 'A',
            resolution: '720p',
            fileName: 'A.mp4',
            savePath: p.join(tempDir.path, 'A.mp4'),
            status: DownloadStatus.downloading,
          ).toJson(),
          DownloadTask(
            id: 'queued_1',
            url: 'https://example.com/b.mp4',
            title: 'B',
            resolution: '720p',
            fileName: 'B.mp4',
            savePath: p.join(tempDir.path, 'B.mp4'),
            status: DownloadStatus.queued,
          ).toJson(),
          DownloadTask(
            id: 'done_1',
            url: 'https://example.com/c.mp4',
            title: 'C',
            resolution: '720p',
            fileName: 'C.mp4',
            savePath: p.join(tempDir.path, 'C.mp4'),
            status: DownloadStatus.completed,
          ).toJson(),
        ]);

        await DatabaseManager.instance.set(
          'IGNORE_DEFAULT_DB_downloadTasks',
          payload,
        );

        await ds.loadPersistedTasks();
        expect(ds.tasks.length, 3);
        expect(ds.tasks[0].status, DownloadStatus.paused);
        expect(ds.tasks[1].status, DownloadStatus.paused);
        expect(ds.tasks[2].status, DownloadStatus.completed);

        ds.tasks.clear();
        await DatabaseManager.instance.closeForTest();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
