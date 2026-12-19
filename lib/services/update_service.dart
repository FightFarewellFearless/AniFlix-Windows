import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/app_info.dart';
import 'device_user_agent.dart';

enum UpdatePackageType { installerExe, portableZip }

class UpdateInfo {
  final String latestVersion;
  final String changelog;
  final String downloadUrl;
  final String assetName;
  final int assetSizeBytes;
  final UpdatePackageType packageType;
  final String? checksumUrl;
  final String releasePageUrl;
  final bool isPrerelease;

  const UpdateInfo({
    required this.latestVersion,
    required this.changelog,
    required this.downloadUrl,
    required this.assetName,
    required this.assetSizeBytes,
    required this.packageType,
    required this.checksumUrl,
    required this.releasePageUrl,
    required this.isPrerelease,
  });

  double get sizeMb => assetSizeBytes / (1024 * 1024);

  String get packageTypeLabel => packageType == UpdatePackageType.installerExe
      ? 'Installer (.exe)'
      : 'Portable (.zip)';
}

class _ParsedSemVer {
  final int major;
  final int minor;
  final int patch;
  final bool isPrerelease;
  final int? build;

  const _ParsedSemVer({
    required this.major,
    required this.minor,
    required this.patch,
    required this.isPrerelease,
    this.build,
  });

  static _ParsedSemVer? tryParse(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1).trim();
    }

    int? build;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      final buildStr = cleaned.substring(plusIdx + 1).trim();
      build = int.tryParse(buildStr);
      cleaned = cleaned.substring(0, plusIdx);
    }

    var isPrerelease = false;
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      final pre = cleaned.substring(dashIdx + 1).trim();
      if (pre.isNotEmpty) {
        isPrerelease = true;
      }
      cleaned = cleaned.substring(0, dashIdx);
    }

    final parts = cleaned.split('.');
    if (parts.isEmpty || parts.length > 3) return null;

    final nums = <int>[];
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0) return null;
      nums.add(n);
    }
    while (nums.length < 3) {
      nums.add(0);
    }

    return _ParsedSemVer(
      major: nums[0],
      minor: nums[1],
      patch: nums[2],
      isPrerelease: isPrerelease,
      build: build,
    );
  }
}

class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const Duration _apiTimeout = Duration(seconds: 6);
  static const List<String> _ignoredExtensions = [
    '.apk',
    '.dmg',
    '.appimage',
    '.deb',
    '.tar.gz',
  ];

  static bool isNewerVersion(
    String remoteTag, {
    String currentVersion = AppInfo.version,
    int currentBuild = AppInfo.buildNumber,
  }) {
    final remote = _ParsedSemVer.tryParse(remoteTag);
    final current = _ParsedSemVer.tryParse(currentVersion);
    if (remote == null || current == null) return false;

    if (remote.major != current.major) return remote.major > current.major;
    if (remote.minor != current.minor) return remote.minor > current.minor;
    if (remote.patch != current.patch) return remote.patch > current.patch;

    if (remote.isPrerelease != current.isPrerelease) {
      return !remote.isPrerelease && current.isPrerelease;
    }

    if (remote.build != null) {
      return remote.build! > currentBuild;
    }

    return false;
  }

  static bool isInstalledViaSetup({String? executablePath}) {
    try {
      final exePath = executablePath ?? Platform.resolvedExecutable;
      final dir = File(exePath).parent.path;
      return File(p.join(dir, 'unins000.exe')).existsSync();
    } catch (_) {
      return false;
    }
  }

  static UpdateInfo? parseReleaseJson(
    Map<String, dynamic> release, {
    required bool preferInstaller,
    String currentVersion = AppInfo.version,
    int currentBuild = AppInfo.buildNumber,
  }) {
    if (release['draft'] == true) return null;

    final tagName = (release['tag_name'] as String?)?.trim() ?? '';
    if (!isNewerVersion(
      tagName,
      currentVersion: currentVersion,
      currentBuild: currentBuild,
    )) {
      return null;
    }

    final rawAssets = release['assets'] as List<dynamic>? ?? const [];
    final exeAssets = <Map<String, dynamic>>[];
    final zipAssets = <Map<String, dynamic>>[];
    final allAssets = <Map<String, dynamic>>[];

    for (final item in rawAssets) {
      if (item is! Map) continue;
      final asset = Map<String, dynamic>.from(item);
      final name = (asset['name'] as String?) ?? '';
      final url = (asset['browser_download_url'] as String?) ?? '';
      if (name.isEmpty || url.isEmpty) continue;

      allAssets.add(asset);
      final lower = name.toLowerCase();
      if (_ignoredExtensions.any(lower.endsWith)) continue;

      if (lower.endsWith('.exe')) {
        exeAssets.add(asset);
      } else if (lower.endsWith('.zip')) {
        zipAssets.add(asset);
      }
    }

    Map<String, dynamic>? selected;
    UpdatePackageType? packageType;

    if (preferInstaller) {
      if (exeAssets.isNotEmpty) {
        selected = exeAssets.first;
        packageType = UpdatePackageType.installerExe;
      } else if (zipAssets.isNotEmpty) {
        selected = zipAssets.first;
        packageType = UpdatePackageType.portableZip;
      }
    } else {
      if (zipAssets.isNotEmpty) {
        selected = zipAssets.first;
        packageType = UpdatePackageType.portableZip;
      } else if (exeAssets.isNotEmpty) {
        selected = exeAssets.first;
        packageType = UpdatePackageType.installerExe;
      }
    }

    if (selected == null || packageType == null) return null;

    final assetName = selected['name'] as String;
    final assetLower = assetName.toLowerCase();
    String? checksumUrl;

    for (final asset in allAssets) {
      final name = (asset['name'] as String).toLowerCase();
      if (name == '$assetLower.sha256') {
        checksumUrl = asset['browser_download_url'] as String?;
        break;
      }
    }
    if (checksumUrl == null) {
      for (final asset in allAssets) {
        final name = (asset['name'] as String).toLowerCase();
        if (name == 'sha256sums.txt') {
          checksumUrl = asset['browser_download_url'] as String?;
          break;
        }
      }
    }

    return UpdateInfo(
      latestVersion: tagName,
      changelog: (release['body'] as String?) ?? '',
      downloadUrl: selected['browser_download_url'] as String,
      assetName: assetName,
      assetSizeBytes: (selected['size'] as num?)?.toInt() ?? 0,
      packageType: packageType,
      checksumUrl: checksumUrl,
      releasePageUrl:
          (release['html_url'] as String?) ?? AppInfo.latestReleasePageUrl,
      isPrerelease: release['prerelease'] == true,
    );
  }

  static String? extractExpectedSha256(
    String checksumFileContent,
    String assetName,
  ) {
    final trimmed = checksumFileContent.trim();
    if (trimmed.isEmpty) return null;

    final standaloneMatch = RegExp(r'^([a-fA-F0-9]{64})$').firstMatch(trimmed);
    if (standaloneMatch != null) {
      return standaloneMatch.group(1)!.toLowerCase();
    }

    final targetBase = p.basename(assetName).toLowerCase();
    final lineRegex = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$');

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = lineRegex.firstMatch(line);
      if (match == null) continue;
      final hash = match.group(1)!.toLowerCase();
      final filePart = match.group(2)!.trim();
      final lineBase = p.basename(filePart).toLowerCase();
      if (lineBase == targetBase) {
        return hash;
      }
    }

    return null;
  }

  static String? findBundleRootDir(String extractedDirPath) {
    final rootDir = Directory(extractedDirPath);
    if (!rootDir.existsSync()) return null;

    if (File(p.join(rootDir.path, 'aniflix.exe')).existsSync()) {
      return rootDir.path;
    }

    for (final entity in rootDir.listSync(followLinks: false)) {
      if (entity is Directory) {
        if (File(p.join(entity.path, 'aniflix.exe')).existsSync()) {
          return entity.path;
        }
      }
    }

    return null;
  }

  Map<String, String> get _githubHeaders => {
        'User-Agent': deviceUserAgent,
        'Accept': 'application/vnd.github+json',
      };

  Future<UpdateInfo?> checkForUpdate({bool allowInDebug = false}) async {
    if (kDebugMode && !allowInDebug) return null;

    try {
      Map<String, dynamic>? release;
      final latestRes = await http
          .get(Uri.parse(AppInfo.latestReleaseApiUrl), headers: _githubHeaders)
          .timeout(_apiTimeout);

      if (latestRes.statusCode == 200) {
        final decoded = jsonDecode(latestRes.body);
        if (decoded is Map) {
          release = Map<String, dynamic>.from(decoded);
        }
      } else if (latestRes.statusCode == 404) {
        final listRes = await http
            .get(Uri.parse(AppInfo.releasesApiUrl), headers: _githubHeaders)
            .timeout(_apiTimeout);
        if (listRes.statusCode == 200) {
          final decoded = jsonDecode(listRes.body);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map && item['draft'] != true) {
                release = Map<String, dynamic>.from(item);
                break;
              }
            }
          }
        }
      }

      if (release == null) return null;
      return parseReleaseJson(
        release,
        preferInstaller: isInstalledViaSetup(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<String> downloadUpdate(
    UpdateInfo info, {
    void Function(double progress, String speedText, double totalMb)?
        onProgress,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final updatesDir = Directory(p.join(tempDir.path, 'aniflix_updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final safeName = p.basename(info.assetName);
    final outPath = p.join(updatesDir.path, safeName);
    final outFile = File(outPath);
    if (await outFile.exists()) {
      await outFile.delete();
    }

    final client = http.Client();
    IOSink? sink;
    try {
      final req = http.Request('GET', Uri.parse(info.downloadUrl));
      req.headers['User-Agent'] = deviceUserAgent;
      final streamed = await client.send(req);
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        throw HttpException(
          'Server mengembalikan status ${streamed.statusCode}',
          uri: Uri.parse(info.downloadUrl),
        );
      }

      final total =
          streamed.contentLength ?? (info.assetSizeBytes > 0 ? info.assetSizeBytes : 0);
      var received = 0;
      var lastBytes = 0;
      var lastTime = DateTime.now();

      sink = outFile.openWrite();
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;

        final now = DateTime.now();
        final diffSec = now.difference(lastTime).inMilliseconds / 1000.0;
        if (diffSec >= 0.25) {
          final speedMb = ((received - lastBytes) / 1024 / 1024) / diffSec;
          lastBytes = received;
          lastTime = now;
          onProgress?.call(
            total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0,
            '${speedMb.toStringAsFixed(2)} MB/s',
            total / (1024 * 1024),
          );
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      onProgress?.call(
        1.0,
        'Memverifikasi...',
        (total > 0 ? total : received) / (1024 * 1024),
      );

      if (info.checksumUrl != null) {
        final sumRes = await http
            .get(Uri.parse(info.checksumUrl!), headers: {'User-Agent': deviceUserAgent})
            .timeout(const Duration(seconds: 15));
        if (sumRes.statusCode == 200) {
          final expected = extractExpectedSha256(sumRes.body, info.assetName);
          if (expected != null) {
            final digest = await sha256.bind(outFile.openRead()).first;
            final actual = digest.toString().toLowerCase();
            if (actual != expected) {
              if (await outFile.exists()) {
                await outFile.delete();
              }
              throw Exception(
                'Verifikasi SHA-256 gagal. File unduhan mungkin rusak atau tidak lengkap.',
              );
            }
          }
        }
      }

      return outPath;
    } catch (e) {
      await sink?.close();
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<bool> _isDirWritable(String dirPath) async {
    final probe = File(p.join(dirPath, '.aniflix_write_test_$pid'));
    try {
      await probe.writeAsString('ok', flush: true);
      if (await probe.exists()) {
        await probe.delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  String _psSingleQuote(String value) => value.replaceAll("'", "''");

  Future<void> applyUpdateAndRestart(
    UpdateInfo info,
    String downloadedFilePath,
  ) async {
    if (kDebugMode) {
      throw StateError(
        'Auto-install dinonaktifkan di mode Debug agar build development tidak tertimpa.',
      );
    }

    if (info.packageType == UpdatePackageType.installerExe) {
      await Process.start(
        downloadedFilePath,
        ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
        mode: ProcessStartMode.detached,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      exit(0);
    }

    final tempDir = await getTemporaryDirectory();
    final updatesRoot = Directory(p.join(tempDir.path, 'aniflix_updates'));
    if (!await updatesRoot.exists()) {
      await updatesRoot.create(recursive: true);
    }

    final stagingDir = p.join(
      updatesRoot.path,
      'staging_${DateTime.now().millisecondsSinceEpoch}',
    );
    await Directory(stagingDir).create(recursive: true);
    await extractFileToDisk(downloadedFilePath, stagingDir);

    final bundleRoot = findBundleRootDir(stagingDir);
    if (bundleRoot == null) {
      throw Exception('Arsip update tidak mengandung aniflix.exe');
    }

    final installDir = File(Platform.resolvedExecutable).parent.path;
    final scriptPath = p.join(updatesRoot.path, 'apply_update.ps1');

    const psScript = r'''
param(
  [int]$ParentPid,
  [string]$SourceDir,
  [string]$TargetDir,
  [string]$StagingDir,
  [string]$ZipPath
)
$ErrorActionPreference = 'SilentlyContinue'
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
  if (-not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 300
}
Start-Sleep -Milliseconds 500
robocopy $SourceDir $TargetDir /E /IS /IT /R:5 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
$exe = Join-Path $TargetDir 'aniflix.exe'
if (Test-Path $exe) {
  Start-Process -FilePath $exe -WorkingDirectory $TargetDir
}
Remove-Item -LiteralPath $StagingDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
''';

    await File(scriptPath).writeAsString(psScript, flush: true);

    final args = [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      scriptPath,
      '-ParentPid',
      '$pid',
      '-SourceDir',
      bundleRoot,
      '-TargetDir',
      installDir,
      '-StagingDir',
      stagingDir,
      '-ZipPath',
      downloadedFilePath,
    ];

    final writable = await _isDirWritable(installDir);
    if (writable) {
      await Process.start(
        'powershell.exe',
        args,
        mode: ProcessStartMode.detached,
      );
    } else {
      final quotedArgs = args.map((a) => "'${_psSingleQuote(a)}'").join(', ');
      final elevatedCmd =
          "Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @($quotedArgs)";
      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', elevatedCmd],
        mode: ProcessStartMode.detached,
      );
    }

    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}
