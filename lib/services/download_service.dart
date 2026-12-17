import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/app_overlays.dart';
import 'database_manager.dart';
import 'device_user_agent.dart';

enum DownloadStatus {
  downloading,
  paused,
  completed,
  failed,
  cancelled,
}

class DownloadTask {
  final String id;
  final String url;
  final String title;
  final String resolution;
  final Map<String, String>? headers;
  final String fileName;
  final String savePath;
  int receivedBytes;
  int totalBytes;
  DownloadStatus status;
  double bytesPerSecond;
  String? error;
  final DateTime startedAt;
  DateTime? completedAt;

  DownloadTask({
    required this.id,
    required this.url,
    required this.title,
    required this.resolution,
    this.headers,
    required this.fileName,
    required this.savePath,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.status = DownloadStatus.downloading,
    this.bytesPerSecond = 0.0,
    this.error,
    DateTime? startedAt,
    this.completedAt,
  }) : startedAt = startedAt ?? DateTime.now();

  bool get completed => status == DownloadStatus.completed;
  bool get isActive => status == DownloadStatus.downloading;
  bool get isPaused => status == DownloadStatus.paused;
  bool get isFailed => status == DownloadStatus.failed;
  bool get isCancelled => status == DownloadStatus.cancelled;

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  double? get etaSeconds {
    if (totalBytes <= 0 || bytesPerSecond <= 0 || receivedBytes >= totalBytes) {
      return null;
    }
    return (totalBytes - receivedBytes) / bytesPerSecond;
  }
}

class DownloadService extends ChangeNotifier {
  static final DownloadService instance = DownloadService._();
  DownloadService._();

  static const String _customDirKey = 'IGNORE_DEFAULT_DB_customDownloadDir';

  final List<DownloadTask> tasks = [];
  final Map<String, http.Client> _activeClients = {};
  final Map<String, StreamSubscription<List<int>>> _activeSubs = {};
  final Map<String, IOSink> _activeSinks = {};
  final Map<String, Completer<void>> _activeCompleters = {};

  int get activeCount => tasks.where((t) => t.isActive).length;

  DownloadTask? findTaskByUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    for (final t in tasks) {
      if (t.url.trim() == trimmed) return t;
    }
    return null;
  }

  static String sanitizeFileName(String raw) {
    return raw.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_').trim();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double val = bytes.toDouble();
    int idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    if (idx == 0) return '$bytes B';
    if (idx >= 2) return '${val.toStringAsFixed(2)} ${units[idx]}';
    return '${val.toStringAsFixed(1)} ${units[idx]}';
  }

  static String formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '0 B/s';
    return '${formatBytes(bytesPerSec.round())}/s';
  }

  static String formatEta(double? seconds) {
    if (seconds == null || seconds.isNaN || seconds.isInfinite || seconds <= 0) {
      return '';
    }
    final total = seconds.ceil();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) return '${h}j ${m}m';
    if (m > 0) return '${m}m ${s}d';
    return '${s}d';
  }

  Future<Directory> getDownloadsFolder() async {
    final customDir = DatabaseManager.instance.getSync(_customDirKey);
    if (customDir != null && customDir.trim().isNotEmpty) {
      final dir = Directory(customDir.trim());
      if (await dir.exists()) {
        return dir;
      }
    }
    final downloads = await getDownloadsDirectory();
    if (downloads != null) return downloads;
    return getApplicationDocumentsDirectory();
  }

  Future<void> setCustomDownloadsFolder(String? path) async {
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await DatabaseManager.instance.delete(_customDirKey);
    } else {
      await DatabaseManager.instance.set(_customDirKey, trimmed);
    }
    notifyListeners();
  }

  Future<String> startDownload({
    required String url,
    required String title,
    required String resolution,
    Map<String, String>? headers,
    String? customFileName,
    String? customDirectory,
  }) async {
    final rawBase = (customFileName != null && customFileName.trim().isNotEmpty)
        ? customFileName.trim()
        : (resolution.trim().isEmpty ? title : '$title $resolution');
    final strippedBase = rawBase.toLowerCase().endsWith('.mp4')
        ? rawBase.substring(0, rawBase.length - 4)
        : rawBase;
    final baseName = sanitizeFileName(strippedBase);
    final safeBase = baseName.isEmpty ? 'video' : baseName;

    final downloadsDir = (customDirectory != null && customDirectory.trim().isNotEmpty)
        ? Directory(customDirectory.trim())
        : await getDownloadsFolder();
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }

    String fileName = '$safeBase.mp4';
    String savePath = p.join(downloadsDir.path, fileName);
    int counter = 1;
    while (await File(savePath).exists()) {
      fileName = '$safeBase ($counter).mp4';
      savePath = p.join(downloadsDir.path, fileName);
      counter++;
    }

    final task = DownloadTask(
      id: '${DateTime.now().millisecondsSinceEpoch}_$fileName',
      url: url,
      title: title,
      resolution: resolution,
      headers: headers,
      fileName: fileName,
      savePath: savePath,
    );
    tasks.insert(0, task);
    notifyListeners();

    _runDownload(task);
    return savePath;
  }

  int? _parseTotalFromContentRange(String? header) {
    if (header == null || header.isEmpty) return null;
    final slashIdx = header.lastIndexOf('/');
    if (slashIdx < 0) return null;
    return int.tryParse(header.substring(slashIdx + 1).trim());
  }

  Future<void> _runDownload(
    DownloadTask task, {
    bool resume = false,
  }) async {
    final client = http.Client();
    _activeClients[task.id] = client;
    IOSink? sink;
    final completer = Completer<void>();
    _activeCompleters[task.id] = completer;

    try {
      final file = File(task.savePath);
      final canResume = resume && task.receivedBytes > 0 && await file.exists();
      if (canResume) {
        task.receivedBytes = await file.length();
      } else if (!resume) {
        task.receivedBytes = 0;
      }

      final req = http.Request('GET', Uri.parse(task.url));
      req.headers.addAll({
        'User-Agent': deviceUserAgent,
        if (task.url.contains('mp4upload')) 'Referer': 'https://www.mp4upload.com/',
        if (canResume) 'Range': 'bytes=${task.receivedBytes}-',
        ...?task.headers,
      });

      final streamed = await client.send(req);
      if (task.status != DownloadStatus.downloading) {
        client.close();
        return;
      }

      if (streamed.statusCode < 200 || streamed.statusCode >= 400) {
        throw HttpException('HTTP ${streamed.statusCode}');
      }

      final isPartial = streamed.statusCode == 206 && canResume;
      if (isPartial) {
        final rangeTotal = _parseTotalFromContentRange(streamed.headers['content-range']);
        if (rangeTotal != null && rangeTotal > 0) {
          task.totalBytes = rangeTotal;
        } else if ((streamed.contentLength ?? 0) > 0) {
          task.totalBytes = task.receivedBytes + streamed.contentLength!;
        }
        sink = file.openWrite(mode: FileMode.append);
      } else {
        task.receivedBytes = 0;
        task.totalBytes = streamed.contentLength ?? 0;
        sink = file.openWrite(mode: FileMode.write);
      }
      _activeSinks[task.id] = sink;

      DateTime lastUpdate = DateTime.now();
      int bytesSinceLast = 0;

      late final StreamSubscription<List<int>> sub;
      sub = streamed.stream.listen(
        (chunk) {
          if (task.status != DownloadStatus.downloading) return;
          sink?.add(chunk);
          task.receivedBytes += chunk.length;
          bytesSinceLast += chunk.length;

          final now = DateTime.now();
          final elapsedMs = now.difference(lastUpdate).inMilliseconds;
          if (elapsedMs >= 200) {
            final instantSpeed = bytesSinceLast * 1000.0 / elapsedMs;
            task.bytesPerSecond = task.bytesPerSecond > 0
                ? (task.bytesPerSecond * 0.6) + (instantSpeed * 0.4)
                : instantSpeed;
            lastUpdate = now;
            bytesSinceLast = 0;
            notifyListeners();
          }
        },
        onDone: () async {
          _activeSinks.remove(task.id);
          try {
            await sink?.flush();
            await sink?.close();
          } catch (_) {}
          sink = null;
          if (task.status == DownloadStatus.downloading) {
            task.status = DownloadStatus.completed;
            task.bytesPerSecond = 0;
            task.completedAt = DateTime.now();
            notifyListeners();
            DialogManager.showToast('Unduhan selesai: ${task.fileName}');
          }
          _activeCompleters.remove(task.id);
          if (!completer.isCompleted) completer.complete();
        },
        onError: (Object e) async {
          _activeSinks.remove(task.id);
          try {
            await sink?.close();
          } catch (_) {}
          sink = null;
          if (task.status == DownloadStatus.downloading) {
            task.status = DownloadStatus.failed;
            task.bytesPerSecond = 0;
            task.error = e.toString();
            notifyListeners();
            DialogManager.showToast('Unduhan gagal: ${task.fileName}');
          }
          _activeCompleters.remove(task.id);
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );
      _activeSubs[task.id] = sub;

      await completer.future;
    } catch (e) {
      _activeSinks.remove(task.id);
      try {
        await sink?.close();
      } catch (_) {}
      if (task.status == DownloadStatus.downloading) {
        task.status = DownloadStatus.failed;
        task.bytesPerSecond = 0;
        task.error = e.toString();
        notifyListeners();
        DialogManager.showToast('Unduhan gagal: ${task.fileName}');
      }
    } finally {
      _activeSubs.remove(task.id);
      _activeClients.remove(task.id);
      final removedSink = _activeSinks.remove(task.id);
      if (removedSink != null) {
        try {
          await removedSink.close();
        } catch (_) {}
      }
      _activeCompleters.remove(task.id);
      if (!completer.isCompleted) completer.complete();
      client.close();
    }
  }

  Future<void> _abortActiveStream(String taskId) async {
    final sub = _activeSubs.remove(taskId);
    await sub?.cancel();
    final client = _activeClients.remove(taskId);
    client?.close();
    final sink = _activeSinks.remove(taskId);
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    final completer = _activeCompleters.remove(taskId);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _deleteFileSafely(String filePath) async {
    final f = File(filePath);
    if (!await f.exists()) return;
    try {
      await f.delete();
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      try {
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> pauseDownload(String taskId) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final task = tasks[idx];
    if (!task.isActive) return;
    task.status = DownloadStatus.paused;
    task.bytesPerSecond = 0;
    notifyListeners();
    await _abortActiveStream(taskId);
  }

  Future<void> resumeDownload(String taskId) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final task = tasks[idx];
    if (task.isActive || task.completed) return;
    task.status = DownloadStatus.downloading;
    task.error = null;
    task.bytesPerSecond = 0;
    notifyListeners();
    _runDownload(task, resume: true);
  }

  Future<void> cancelDownload(String taskId) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final task = tasks[idx];
    task.status = DownloadStatus.cancelled;
    task.bytesPerSecond = 0;
    notifyListeners();
    await _abortActiveStream(taskId);
    await _deleteFileSafely(task.savePath);
    DialogManager.showToast('Unduhan dibatalkan dan file dihapus');
  }

  Future<void> retryDownload(String taskId) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final task = tasks[idx];
    await _abortActiveStream(taskId);
    task.receivedBytes = 0;
    task.totalBytes = 0;
    task.error = null;
    task.bytesPerSecond = 0;
    task.completedAt = null;
    task.status = DownloadStatus.downloading;
    notifyListeners();
    _runDownload(task, resume: false);
  }

  Future<void> removeTask(String taskId, {bool deleteFile = true}) async {
    final idx = tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final task = tasks[idx];
    if (task.isActive || task.isPaused) {
      task.status = DownloadStatus.cancelled;
      await _abortActiveStream(taskId);
    }
    if (deleteFile) {
      await _deleteFileSafely(task.savePath);
    }
    tasks.removeAt(idx);
    notifyListeners();
    if (deleteFile) {
      DialogManager.showToast('Unduhan dan file dihapus');
    }
  }

  void clearFinished() {
    tasks.removeWhere((t) => !t.isActive && !t.isPaused);
    notifyListeners();
  }

  Future<void> openDownloadedFile(String filePath) async {
    final f = File(filePath);
    if (!await f.exists()) {
      DialogManager.showToast('File tidak ditemukan di disk');
      return;
    }
    try {
      final ok = await launchUrl(Uri.file(filePath));
      if (!ok && Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', filePath]);
      }
    } catch (e) {
      if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', filePath]);
      } else {
        DialogManager.showToast('Gagal membuka file: $e');
      }
    }
  }

  Future<void> revealInExplorer(String filePath) async {
    try {
      if (Platform.isWindows) {
        if (await File(filePath).exists()) {
          await Process.run('explorer.exe', ['/select,', filePath]);
          return;
        }
        final parent = File(filePath).parent;
        if (await parent.exists()) {
          await Process.run('explorer.exe', [parent.path]);
          return;
        }
      }
      await launchUrl(Uri.file(File(filePath).parent.path));
    } catch (e) {
      DialogManager.showToast('Gagal membuka folder: $e');
    }
  }

  Future<void> openDownloadsFolder() async {
    try {
      final dir = await getDownloadsFolder();
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [dir.path]);
      } else {
        await launchUrl(Uri.file(dir.path));
      }
    } catch (e) {
      DialogManager.showToast('Gagal membuka folder unduhan: $e');
    }
  }
}
