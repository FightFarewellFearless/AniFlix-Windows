import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:aniflix/services/update_service.dart';

void main() {
  group('UpdateService.isNewerVersion', () {
    test('detects major, minor, and patch increments with or without v prefix', () {
      expect(
        UpdateService.isNewerVersion('v2.2.1', currentVersion: '2.2.0', currentBuild: 15),
        isTrue,
      );
      expect(
        UpdateService.isNewerVersion('2.3.0', currentVersion: '2.2.0', currentBuild: 15),
        isTrue,
      );
      expect(
        UpdateService.isNewerVersion('V3.0.0', currentVersion: '2.2.0', currentBuild: 15),
        isTrue,
      );
      expect(
        UpdateService.isNewerVersion('v2.10.0', currentVersion: '2.2.0', currentBuild: 15),
        isTrue,
      );
    });

    test('returns false for equal or older versions', () {
      expect(
        UpdateService.isNewerVersion('v2.2.0', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
      expect(
        UpdateService.isNewerVersion('v2.1.9', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
      expect(
        UpdateService.isNewerVersion('v1.9.9', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
    });

    test('handles prerelease and +build comparisons', () {
      expect(
        UpdateService.isNewerVersion('v2.2.0-beta.1', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
      expect(
        UpdateService.isNewerVersion('v2.2.0', currentVersion: '2.2.0-beta.1', currentBuild: 15),
        isTrue,
      );
      expect(
        UpdateService.isNewerVersion('v2.2.0+16', currentVersion: '2.2.0', currentBuild: 15),
        isTrue,
      );
      expect(
        UpdateService.isNewerVersion('v2.2.0+15', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
    });

    test('returns false on unparseable tags', () {
      expect(
        UpdateService.isNewerVersion('desktop-beta', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
      expect(
        UpdateService.isNewerVersion('', currentVersion: '2.2.0', currentBuild: 15),
        isFalse,
      );
    });
  });

  group('UpdateService.parseReleaseJson', () {
    final sampleRelease = <String, dynamic>{
      'tag_name': 'v2.3.0',
      'draft': false,
      'prerelease': false,
      'html_url': 'https://github.com/FightFarewellFearless/Aniflix-Windows/releases/tag/v2.3.0',
      'body': '## Changes\n- Added OTA',
      'assets': [
        {
          'name': 'AniFlix-v2.3.0.apk',
          'size': 50000000,
          'browser_download_url': 'https://example.com/AniFlix-v2.3.0.apk',
        },
        {
          'name': 'AniFlix-Windows-v2.3.0-portable.zip',
          'size': 62000000,
          'browser_download_url': 'https://example.com/AniFlix-Windows-v2.3.0-portable.zip',
        },
        {
          'name': 'AniFlix-Windows-v2.3.0-setup.exe',
          'size': 48000000,
          'browser_download_url': 'https://example.com/AniFlix-Windows-v2.3.0-setup.exe',
        },
        {
          'name': 'SHA256SUMS.txt',
          'size': 256,
          'browser_download_url': 'https://example.com/SHA256SUMS.txt',
        },
      ],
    };

    test('prefers installer .exe when preferInstaller is true', () {
      final info = UpdateService.parseReleaseJson(
        sampleRelease,
        preferInstaller: true,
        currentVersion: '2.2.0',
        currentBuild: 15,
      );
      expect(info, isNotNull);
      expect(info!.packageType, UpdatePackageType.installerExe);
      expect(info.assetName, 'AniFlix-Windows-v2.3.0-setup.exe');
      expect(info.checksumUrl, 'https://example.com/SHA256SUMS.txt');
      expect(info.latestVersion, 'v2.3.0');
    });

    test('prefers portable .zip when preferInstaller is false', () {
      final info = UpdateService.parseReleaseJson(
        sampleRelease,
        preferInstaller: false,
        currentVersion: '2.2.0',
        currentBuild: 15,
      );
      expect(info, isNotNull);
      expect(info!.packageType, UpdatePackageType.portableZip);
      expect(info.assetName, 'AniFlix-Windows-v2.3.0-portable.zip');
      expect(info.checksumUrl, 'https://example.com/SHA256SUMS.txt');
    });

    test('ignores drafts, older versions, and releases with only non-Windows assets', () {
      final draft = Map<String, dynamic>.from(sampleRelease)..['draft'] = true;
      expect(
        UpdateService.parseReleaseJson(
          draft,
          preferInstaller: true,
          currentVersion: '2.2.0',
        ),
        isNull,
      );

      final sameVer = Map<String, dynamic>.from(sampleRelease)..['tag_name'] = 'v2.2.0';
      expect(
        UpdateService.parseReleaseJson(
          sameVer,
          preferInstaller: true,
          currentVersion: '2.2.0',
          currentBuild: 15,
        ),
        isNull,
      );

      final apkOnly = Map<String, dynamic>.from(sampleRelease)
        ..['assets'] = [
          {
            'name': 'AniFlix-v2.3.0.apk',
            'size': 50000000,
            'browser_download_url': 'https://example.com/AniFlix-v2.3.0.apk',
          },
        ];
      expect(
        UpdateService.parseReleaseJson(
          apkOnly,
          preferInstaller: false,
          currentVersion: '2.2.0',
        ),
        isNull,
      );
    });
  });

  group('UpdateService.extractExpectedSha256', () {
    const hashA = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    const hashB = 'FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210';

    test('parses multi-line SHA256SUMS.txt', () {
      const content = '''
# Generated checksums
$hashA  AniFlix-Windows-v2.3.0-portable.zip
$hashB *AniFlix-Windows-v2.3.0-setup.exe
''';
      expect(
        UpdateService.extractExpectedSha256(
          content,
          'AniFlix-Windows-v2.3.0-portable.zip',
        ),
        hashA,
      );
      expect(
        UpdateService.extractExpectedSha256(
          content,
          'AniFlix-Windows-v2.3.0-setup.exe',
        ),
        hashB.toLowerCase(),
      );
      expect(
        UpdateService.extractExpectedSha256(content, 'missing.zip'),
        isNull,
      );
    });

    test('parses standalone .sha256 single-hash file', () {
      expect(
        UpdateService.extractExpectedSha256('  $hashB  \n', 'anything.zip'),
        hashB.toLowerCase(),
      );
    });
  });

  group('UpdateService.findBundleRootDir', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('aniflix_update_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('finds aniflix.exe in flat extracted directory', () {
      final flatDir = Directory(p.join(tempRoot.path, 'flat'))..createSync();
      File(p.join(flatDir.path, 'aniflix.exe')).writeAsStringSync('stub');

      expect(UpdateService.findBundleRootDir(flatDir.path), flatDir.path);
    });

    test('finds aniflix.exe inside one-level nested subdirectory', () {
      final nestedOuter = Directory(p.join(tempRoot.path, 'nested'))..createSync();
      final inner = Directory(p.join(nestedOuter.path, 'Release'))..createSync();
      File(p.join(inner.path, 'aniflix.exe')).writeAsStringSync('stub');

      expect(UpdateService.findBundleRootDir(nestedOuter.path), inner.path);
    });

    test('returns null when aniflix.exe is absent', () {
      final emptyDir = Directory(p.join(tempRoot.path, 'empty'))..createSync();
      expect(UpdateService.findBundleRootDir(emptyDir.path), isNull);
    });
  });
}
