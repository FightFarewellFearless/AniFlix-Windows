import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:aniflix/models/anime.dart';
import 'package:aniflix/models/history.dart';
import 'package:aniflix/models/watch_later.dart';
import 'package:aniflix/services/database_manager.dart';
import 'package:aniflix/services/history_control.dart';
import 'package:aniflix/services/sync_crypto.dart';
import 'package:aniflix/services/sync_merge.dart';
import 'package:aniflix/services/sync_service.dart';
import 'package:aniflix/state/app_overlays.dart';
import 'package:aniflix/theme/material_theme.dart';
import 'package:aniflix/widgets/sync_settings_section.dart';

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

/// Minimal in-memory HTTP fake matching VortexBridge syncModule contract for offline unit tests.
class _FakeSyncServer extends http.BaseClient {
  int nowMs;
  final Map<String, ({String tokenHash, int revision, String ciphertext, int expiresAt})> rooms = {};
  final Map<String, ({String roomId, String wrappedSecret, int expiresAt, int? claimedAt})> pairings = {};
  static const int _roomTtlMs = 30 * 24 * 60 * 60 * 1000;
  static const int _pairingTtlMs = 5 * 60 * 1000;

  _FakeSyncServer({required this.nowMs});

  http.Response _json(int status, Map<String, dynamic> body) {
    return http.Response(
      jsonEncode({...body, 'serverTime': nowMs}),
      status,
      headers: {'content-type': 'application/json'},
    );
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path.replaceFirst('/api/sync', '');
    final method = request.method.toUpperCase();
    final token = request.headers['x-sync-token'] ?? request.headers['X-Sync-Token'] ?? '';
    final bodyText = request is http.Request ? request.body : '';
    final body = bodyText.isNotEmpty
        ? Map<String, dynamic>.from(jsonDecode(bodyText) as Map)
        : <String, dynamic>{};

    http.Response res;
    if (path.startsWith('/rooms/') && method == 'GET') {
      final roomId = path.split('/')[2];
      final room = rooms[roomId];
      if (room == null || room.expiresAt <= nowMs) {
        rooms.remove(roomId);
        res = _json(404, {'error': 'room_not_found'});
      } else if (SyncCrypto.sha256Hex(token) != room.tokenHash) {
        res = _json(401, {'error': 'invalid_token'});
      } else {
        rooms[roomId] = (
          tokenHash: room.tokenHash,
          revision: room.revision,
          ciphertext: room.ciphertext,
          expiresAt: nowMs + _roomTtlMs,
        );
        final since = int.tryParse(request.url.queryParameters['sinceRevision'] ?? '');
        if (since != null && since == room.revision) {
          res = _json(200, {'upToDate': true, 'roomId': roomId, 'revision': room.revision});
        } else {
          res = _json(200, {
            'upToDate': false,
            'roomId': roomId,
            'revision': room.revision,
            'ciphertext': room.ciphertext,
          });
        }
      }
    } else if (path.startsWith('/rooms/') && method == 'PUT') {
      final roomId = path.split('/')[2];
      final ct = body['ciphertext'] as String;
      final hash = body['payloadSha256'] as String;
      final baseRev = (body['baseRevision'] as num).toInt();
      final allowCreate = body['allowCreate'] == true;
      if (SyncCrypto.sha256Hex(ct) != hash) {
        res = _json(400, {'error': 'checksum_mismatch'});
      } else {
        var room = rooms[roomId];
        if (room != null && room.expiresAt <= nowMs) {
          rooms.remove(roomId);
          room = null;
        }
        if (room == null) {
          if (baseRev != 0 && !allowCreate) {
            res = _json(404, {'error': 'room_not_found'});
          } else {
            rooms[roomId] = (
              tokenHash: SyncCrypto.sha256Hex(token),
              revision: 1,
              ciphertext: ct,
              expiresAt: nowMs + _roomTtlMs,
            );
            res = _json(201, {'roomId': roomId, 'revision': 1});
          }
        } else if (room.revision != baseRev) {
          res = _json(409, {
            'error': 'revision_conflict',
            'roomId': roomId,
            'revision': room.revision,
            'ciphertext': room.ciphertext,
          });
        } else {
          final nextRev = baseRev + 1;
          rooms[roomId] = (
            tokenHash: room.tokenHash,
            revision: nextRev,
            ciphertext: ct,
            expiresAt: nowMs + _roomTtlMs,
          );
          res = _json(200, {'roomId': roomId, 'revision': nextRev});
        }
      }
    } else if (path == '/pairings' && method == 'POST') {
      final pairingId = body['pairingId'] as String;
      final roomId = body['roomId'] as String;
      final wrappedSecret = body['wrappedSecret'] as String;
      pairings[pairingId] = (
        roomId: roomId,
        wrappedSecret: wrappedSecret,
        expiresAt: nowMs + _pairingTtlMs,
        claimedAt: null,
      );
      res = _json(201, {'pairingId': pairingId, 'expiresAt': nowMs + _pairingTtlMs});
    } else if (path.startsWith('/pairings/') && path.endsWith('/claim') && method == 'POST') {
      final pairingId = path.split('/')[2];
      final pairing = pairings[pairingId];
      if (pairing == null || pairing.claimedAt != null || pairing.expiresAt <= nowMs) {
        res = _json(404, {'error': 'pairing_invalid_or_expired'});
      } else {
        pairings[pairingId] = (
          roomId: pairing.roomId,
          wrappedSecret: '',
          expiresAt: pairing.expiresAt,
          claimedAt: nowMs,
        );
        res = _json(200, {'wrappedSecret': pairing.wrappedSecret});
      }
    } else if (path.startsWith('/pairings/') && path.endsWith('/status') && method == 'GET') {
      final pairingId = path.split('/')[2];
      final pairing = pairings[pairingId];
      if (pairing == null) {
        res = _json(404, {'error': 'pairing_expired'});
      } else {
        res = _json(200, {'claimed': pairing.claimedAt != null});
      }
    } else if (path.startsWith('/pairings/') && method == 'DELETE') {
      final pairingId = path.split('/')[2];
      pairings.remove(pairingId);
      res = _json(200, {'deleted': true});
    } else {
      res = _json(404, {'error': 'not_found'});
    }

    return http.StreamedResponse(
      Stream.value(utf8.encode(res.body)),
      res.statusCode,
      headers: res.headers,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Flutter sync crypto and golden cross-platform vector', () {
    test('matches Node.js and React Native golden vector byte-for-byte', () {
      const code = 'K7M9P4X2';
      const expectedPairingId =
          'cdae988910d30eba730f476bd6fb814f689556e70153bd35d413544b4aa2f19d';
      const expectedWrapMasterHex =
          '6786cc2849a1620e556148e61cae77f74fbc5854a2de16e7e517d688979c25b1';
      final iv = Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]);
      const plaintext =
          '{"v":1,"roomId":"0123456789abcdef0123456789abcdef","msg":"Halo AniFlix"}';
      const expectedEnvelope =
          '{"v":1,"alg":"A256CBC-HS256","iv":"AAECAwQFBgcICQoLDA0ODw==","ct":"D5SGXxOfw4/FUUKSA1MHuW4Mj14GCt2lYI8dd+1P4DtXKB+0q+xatM8p2okMBxvsens67Sqli0YfIUzJjuy+7Myui+Xv8xzLPlikYNIXC/8=","tag":"h3sy/zNTRPC3lh25gdo6F2RIOQJFpVuklGO+nXPgoCI="}';

      final derived = SyncCrypto.derivePairingIdAndWrapKey('k7m9-p4x2');
      expect(derived.normalizedCode, equals(code));
      expect(derived.pairingId, equals(expectedPairingId));
      expect(derived.wrapMasterHex, equals(expectedWrapMasterHex));

      final actualEnvelope = SyncCrypto.encryptEnvelope(
        plaintext,
        derived.wrapMasterHex,
        expectedPairingId,
        optionalIvBytes: iv,
      );
      expect(actualEnvelope, equals(expectedEnvelope));

      final decrypted = SyncCrypto.decryptEnvelope(
        expectedEnvelope,
        derived.wrapMasterHex,
        expectedPairingId,
      );
      expect(decrypted, equals(plaintext));

      final tampered = expectedEnvelope.replaceFirst(
        'AAECAwQFBgcICQoLDA0ODw==',
        'AAECAwQFBgcICQoLDA0OEw==',
      );
      expect(
        () => SyncCrypto.decryptEnvelope(tampered, derived.wrapMasterHex, expectedPairingId),
        throwsFormatException,
      );
      expect(
        () => SyncCrypto.decryptEnvelope(expectedEnvelope, derived.wrapMasterHex, 'wrong-aad'),
        throwsFormatException,
      );
    });

    test('wraps and unwraps room credentials safely', () {
      final code = SyncCrypto.generatePairingCode();
      expect(SyncCrypto.normalizePairingCode(SyncCrypto.formatPairingCode(code)), equals(code));
      final creds = SyncCrypto.generateRoomCredentials();
      final wrapped = SyncCrypto.wrapRoomCredentials(creds, code);
      final unwrapped = SyncCrypto.unwrapRoomCredentials(wrapped.wrappedSecret, code);
      expect(unwrapped.roomId, equals(creds.roomId));
      expect(unwrapped.writeToken, equals(creds.writeToken));
      expect(unwrapped.masterKey, equals(creds.masterKey));
      expect(() => SyncCrypto.unwrapRoomCredentials(wrapped.wrappedSecret, 'ABCD2345'), throwsFormatException);
    });
  });

  group('Flutter sync merge & service behavior', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() async {
      await DatabaseManager.instance.closeForTest();
      tempDir = await Directory.systemTemp.createTemp('aniflix_flutter_sync_');
      dbPath = p.join(tempDir.path, 'aniflix_kv.db');
      await DatabaseManager.instance.init(
        customDbPath: dbPath,
        defaultsOverride: _testDefaults,
      );
    });

    tearDown(() async {
      await DatabaseManager.instance.closeForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('merge honors tombstones, clearedAllAt, tie-breaker, and disabled scopes', () {
      const now = 2000000;
      final animeKey = SyncMerge.canonicalMediaKey(title: 'Frieren');
      final deletedKey = SyncMerge.canonicalMediaKey(title: 'OldShow');
      final revivedKey = SyncMerge.canonicalMediaKey(title: 'RevivedShow');

      final local = SyncPayloadV1(
        savedAt: now,
        history: SyncCollectionSection(
          clearedAllAt: 0,
          items: {
            animeKey: const SyncHistoryEntry(
              updatedAt: 1500000,
              item: HistoryItem(
                title: 'Frieren',
                episode: 'Episode 10',
                link: 'https://example.com/frieren-10',
                thumbnailUrl: 'https://img.example/f.jpg',
                date: 1400000,
                lastDuration: 900,
              ),
            ),
          },
          tombstones: {deletedKey: 1600000, revivedKey: 1600000},
        ),
        watchLater: const SyncCollectionSection(clearedAllAt: 0, items: {}, tombstones: {}),
        searchHistory: const SyncCollectionSection(
          clearedAllAt: 0,
          items: {'local only': SyncSearchEntry(query: 'local only', updatedAt: 1900000)},
          tombstones: {},
        ),
        settings: const {},
      );

      final remote = SyncPayloadV1(
        savedAt: now,
        history: SyncCollectionSection(
          clearedAllAt: 0,
          items: {
            animeKey: const SyncHistoryEntry(
              updatedAt: 1505000,
              item: HistoryItem(
                title: 'Frieren',
                episode: 'Episode 10',
                link: 'https://example.com/frieren-10',
                thumbnailUrl: 'https://img.example/f.jpg',
                date: 1400000,
                lastDuration: 420,
              ),
            ),
            deletedKey: const SyncHistoryEntry(
              updatedAt: 1550000,
              item: HistoryItem(
                title: 'OldShow',
                episode: 'Episode 1',
                link: 'https://example.com/old-1',
                thumbnailUrl: 'https://img.example/o.jpg',
                date: 1550000,
              ),
            ),
            revivedKey: const SyncHistoryEntry(
              updatedAt: 1700000,
              item: HistoryItem(
                title: 'RevivedShow',
                episode: 'Episode 2',
                link: 'https://example.com/rev-2',
                thumbnailUrl: 'https://img.example/r.jpg',
                date: 1700000,
              ),
            ),
          },
          tombstones: const {},
        ),
        watchLater: const SyncCollectionSection(clearedAllAt: 0, items: {}, tombstones: {}),
        searchHistory: const SyncCollectionSection(
          clearedAllAt: 0,
          items: {'remote keep': SyncSearchEntry(query: 'remote keep', updatedAt: 1800000)},
          tombstones: {},
        ),
        settings: const {},
      );

      final merged = SyncMerge.mergePayloads(
        local,
        remote,
        const SyncScopes(searchHistory: false),
        now,
      );

      expect(merged.history.items[animeKey]?.item.lastDuration, equals(900));
      expect(merged.history.items.containsKey(deletedKey), isFalse);
      expect(merged.history.items.containsKey(revivedKey), isTrue);
      expect(merged.searchHistory.items.keys.toList(), equals(['remote keep']));
    });

    test('host creates room, join conflict detected when both sides populated, and auto-reseed works', () async {
      final server = _FakeSyncServer(nowMs: 1750000000000);
      final sync = SyncService.instance;
      sync.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);

      // Seed local data as host and create pairing session.
      const hostItem = HistoryItem(
        title: 'One Piece',
        episode: 'Episode 1000',
        link: 'https://example.com/op-1000',
        thumbnailUrl: 'https://img.example/op.jpg',
        date: 1750000000000,
        lastDuration: 300,
      );
      await DatabaseManager.instance.set(hostItem.storageKey, jsonEncode(hostItem.toJson()));
      final session = await sync.createPairingSession();
      expect(session.formattedCode.length, equals(9));

      // Reconfigure as a second device that already has different data -> conflict preview required.
      await DatabaseManager.instance.closeForTest();
      final dbPath2 = p.join(tempDir.path, 'aniflix_kv_2.db');
      await DatabaseManager.instance.init(
        customDbPath: dbPath2,
        defaultsOverride: _testDefaults,
      );
      const joinItem = WatchLaterItem(
        link: 'https://example.com/aot',
        title: 'Attack on Titan',
        rating: '9.0',
        releaseYear: '2013',
        thumbnailUrl: 'https://img.example/aot.jpg',
        date: 1750000001000,
        genre: ['Action'],
      );
      await DatabaseManager.instance.set('watchLater', jsonEncode([joinItem.toJson()]));

      sync.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);
      final previewRes = await sync.previewPairingJoin(session.formattedCode);
      expect(previewRes.autoCompleted, isFalse);
      expect(previewRes.preview!.localCounts.total, equals(1));
      expect(previewRes.preview!.remoteCounts.total, equals(1));

      final done = await sync.completePairingJoin(previewRes.preview!, InitialSyncChoice.merge);
      expect(done.ok, isTrue);
      expect(done.historyCount, equals(1));
      expect(done.watchLaterCount, equals(1));

      // Advance past 30 days -> room expires -> syncNow auto-reseeds cleanly.
      server.nowMs += 31 * 24 * 60 * 60 * 1000;
      final reseedRes = await sync.syncNow();
      expect(reseedRes.ok, isTrue);
      expect(reseedRes.reseeded, isTrue);

      // No-op upToDate sync must cause ZERO SQLite disk writes.
      final writesBefore = DatabaseManager.instance.debugDiskWriteCount;
      final upToDateRes = await sync.syncNow();
      expect(upToDateRes.ok, isTrue);
      expect(upToDateRes.upToDate, isTrue);
      expect(DatabaseManager.instance.debugDiskWriteCount, equals(writesBefore));
    });

    test('recovers poisoned remote room with missing history date and heals both local and server', () async {
      const now = 1770000000000;
      final server = _FakeSyncServer(nowMs: now);
      final creds = SyncCrypto.generateRoomCredentials();

      final poisonedPayload = {
        'schemaVersion': 1,
        'savedAt': now,
        'sections': {
          'history': {
            'clearedAllAt': 0,
            'items': {
              'Frieren|false|false|false': {
                'updatedAt': now - 5000,
                'item': {
                  'title': 'Frieren',
                  'episode': 'Episode 12',
                  'link': 'https://example.com/frieren-12',
                  'thumbnailUrl': 'https://img.example/f.jpg',
                  'lastDuration': 320,
                  // date intentionally omitted (simulating legacy Android bug corruption)
                },
              },
            },
            'tombstones': <String, int>{},
          },
          'watchLater': {'clearedAllAt': 0, 'items': <String, dynamic>{}, 'tombstones': <String, int>{}},
          'searchHistory': {'clearedAllAt': 0, 'items': <String, dynamic>{}, 'tombstones': <String, int>{}},
          'settings': {'values': <String, dynamic>{}},
        },
      };

      expect(() => SyncMerge.validatePayload(poisonedPayload), throwsFormatException);
      final repaired = SyncMerge.validatePayloadWithRepair(poisonedPayload);
      expect(repaired.repaired, isTrue);
      expect(repaired.payload.history.items['Frieren|false|false|false']?.item.date, equals(now - 5000));

      final poisonedCiphertext = SyncCrypto.encryptEnvelope(
        jsonEncode(poisonedPayload),
        creds.masterKey,
        creds.roomId,
      );
      server.rooms[creds.roomId] = (
        tokenHash: SyncCrypto.sha256Hex(creds.writeToken),
        revision: 1,
        ciphertext: poisonedCiphertext,
        expiresAt: now + 30 * 24 * 60 * 60 * 1000,
      );

      await DatabaseManager.instance.set(
        kSyncConfigKey,
        jsonEncode(SyncConfig(
          roomId: creds.roomId,
          writeToken: creds.writeToken,
          masterKey: creds.masterKey,
          lastRevision: 0,
          autoSync: false,
          dirty: false,
        ).toJson()),
      );

      final sync = SyncService.instance;
      sync.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);
      final res = await sync.syncNow();
      expect(res.ok, isTrue);

      // Server room must now be healed at revision 2 and pass strict validation.
      final healedRoom = server.rooms[creds.roomId]!;
      expect(healedRoom.revision, equals(2));
      final healedPlain = jsonDecode(
        SyncCrypto.decryptEnvelope(healedRoom.ciphertext, creds.masterKey, creds.roomId),
      );
      expect(() => SyncMerge.validatePayload(healedPlain), returnsNormally);
      expect(
        DatabaseManager.instance.getSync('historyItem:Frieren:false:false:false'),
        contains('"date":${now - 5000}'),
      );

      // Local corrupted row with missing/zero date must also self-heal in buildLocalPayload & HistoryControl.
      await DatabaseManager.instance.set(
        'historyItem:BrokenLocal:false:false:false',
        jsonEncode({
          'title': 'BrokenLocal',
          'episode': 'Episode 2',
          'link': 'https://example.com/bl-2',
          'thumbnailUrl': 'https://img.example/bl.jpg',
          'date': 0,
        }),
      );
      final payload = await sync.buildLocalPayload();
      expect(() => SyncMerge.validatePayload(payload.toJson()), returnsNormally);
      final repairedLocal = jsonDecode(
        DatabaseManager.instance.getSync('historyItem:BrokenLocal:false:false:false')!,
      ) as Map<String, dynamic>;
      expect((repairedLocal['date'] as num).toInt(), greaterThan(0));
    });

    test('does not delete concurrent history mutations arriving while sync PUT is in flight', () async {
      const now = 1780000000000;
      final baseServer = _FakeSyncServer(nowMs: now);
      final putStarted = Completer<void>();
      final releasePut = Completer<void>();
      bool holdNextPut = false;

      final gatedClient = _GatedSyncClient(
        inner: baseServer,
        shouldDelay: (req) {
          if (holdNextPut && req.method.toUpperCase() == 'PUT' && req.url.path.contains('/rooms/')) {
            holdNextPut = false;
            return true;
          }
          return false;
        },
        onDelayed: () {
          if (!putStarted.isCompleted) putStarted.complete();
          return releasePut.future;
        },
      );

      final sync = SyncService.instance;
      sync.configureForTest(baseUrl: 'https://fake.local/api/sync', client: gatedClient);

      const existing = HistoryItem(
        title: 'ExistingShow',
        episode: 'Episode 1',
        link: 'https://example.com/existing-1',
        thumbnailUrl: 'https://img.example/e.jpg',
        date: now - 10000,
      );
      await DatabaseManager.instance.set(existing.storageKey, jsonEncode(existing.toJson()));
      await sync.createPairingSession();

      // Trigger dirty sync and pause its PUT in flight.
      holdNextPut = true;
      baseServer.nowMs += 5000;
      sync.recordHistoryMutation('ExistingShow|false|false|false');
      final syncFuture = sync.syncNow();
      await putStarted.future;

      // While PUT is in flight, user starts streaming a brand-new anime.
      baseServer.nowMs += 2000;
      const concurrent = HistoryItem(
        title: 'ConcurrentAnime',
        episode: 'Episode 1',
        link: 'https://example.com/concurrent-1',
        thumbnailUrl: 'https://img.example/c.jpg',
        date: now + 7000,
      );
      await DatabaseManager.instance.set(concurrent.storageKey, jsonEncode(concurrent.toJson()));
      sync.recordHistoryMutation('ConcurrentAnime|false|false|false');

      // Release PUT and verify ConcurrentAnime was NOT deleted and dirty stayed true.
      releasePut.complete();
      final firstRes = await syncFuture;
      expect(firstRes.ok, isTrue);
      expect(
        DatabaseManager.instance.getSync('historyItem:ConcurrentAnime:false:false:false'),
        contains('ConcurrentAnime'),
      );
      expect(sync.dirty, isTrue);

      // Follow-up sync pushes ConcurrentAnime cleanly to the server.
      final secondRes = await sync.syncNow();
      expect(secondRes.ok, isTrue);
      expect(sync.dirty, isFalse);
      final creds = jsonDecode(DatabaseManager.instance.getSync(kSyncConfigKey)!) as Map<String, dynamic>;
      final finalRoom = baseServer.rooms[creds['roomId']]!;
      final finalPlain = jsonDecode(
        SyncCrypto.decryptEnvelope(
          finalRoom.ciphertext,
          creds['masterKey'] as String,
          creds['roomId'] as String,
        ),
      ) as Map<String, dynamic>;
      final histItems = (finalPlain['sections']['history']['items'] as Map);
      expect(histItems.containsKey('ConcurrentAnime|false|false|false'), isTrue);
    });

    test('preserves pre-init mutations and atomically migrates legacy history keys with valid date', () async {
      final creds = SyncCrypto.generateRoomCredentials();
      await DatabaseManager.instance.setBatch({
        kSyncConfigKey: jsonEncode(SyncConfig(
          roomId: creds.roomId,
          writeToken: creds.writeToken,
          masterKey: creds.masterKey,
          lastRevision: 1,
          autoSync: false,
          dirty: false,
        ).toJson()),
        kSyncMetaKey: jsonEncode(SyncMeta(
          historyUpdatedAt: {'OldShow|false|false|false': 1700000000000},
        ).toJson()),
        'historyItem:Bleach:false:false': jsonEncode({
          'title': 'Bleach',
          'episode': 'Episode 1',
          'link': 'https://example.com/b-1',
          'thumbnailUrl': 'https://img.example/b.jpg',
          'date': 0,
        }),
      });

      final sync = SyncService.instance;
      sync.configureForTest(baseUrl: 'https://fake.local/api/sync', client: _FailingSyncClient());
      sync.recordHistoryMutation('EarlyShow|false|false|false');
      await sync.init();
      await DatabaseManager.instance.flush();

      expect(sync.dirty, isTrue);
      final persistedMeta = jsonDecode(DatabaseManager.instance.getSync(kSyncMetaKey)!) as Map<String, dynamic>;
      final updatedAtMap = persistedMeta['historyUpdatedAt'] as Map<String, dynamic>;
      expect(updatedAtMap['OldShow|false|false|false'], equals(1700000000000));
      expect((updatedAtMap['EarlyShow|false|false|false'] as num).toInt(), greaterThan(0));

      // Migrating legacy 3-colon key with corrupted date=0 during skipUpdateDate=true must repair date.
      const anime = AniStreaming(
        title: 'Bleach Episode 1',
        streamingLink: 'https://example.com/stream.mp4',
        streamingType: 'raw',
        downloadLink: '',
        thumbnailUrl: 'https://img.example/b.jpg',
        resolutionRaw: [],
        episodeData: EpisodeNavigationData(animeDetail: 'https://example.com/bleach'),
        reqNonceAction: '',
        reqResolutionWithNonceAction: '',
      );
      await HistoryControl.setHistory(
        targetData: anime,
        link: 'https://example.com/b-1',
        skipUpdateDate: true,
        additionalData: const HistoryAdditionalData(lastDuration: 75),
      );
      expect(DatabaseManager.instance.getSync('historyItem:Bleach:false:false'), isNull);
      final migrated = jsonDecode(
        DatabaseManager.instance.getSync('historyItem:Bleach:false:false:false')!,
      ) as Map<String, dynamic>;
      expect((migrated['date'] as num).toInt(), greaterThan(0));
      expect((migrated['lastDuration'] as num).toDouble(), equals(75));
    });
  });

  group('SyncSettingsSection interactive click-through (Light & Dark, narrow & desktop)', () {
    late Directory tempDir;

    setUp(() async {
      await DatabaseManager.instance.closeForTest();
      tempDir = await Directory.systemTemp.createTemp('aniflix_sync_widget_');
      await DatabaseManager.instance.init(
        customDbPath: p.join(tempDir.path, 'aniflix_kv.db'),
        defaultsOverride: _testDefaults,
      );
    });

    tearDown(() async {
      await DatabaseManager.instance.closeForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('renders cleanly across light/dark themes and 390px/1200px widths', (tester) async {
      final server = _FakeSyncServer(nowMs: 1750000000000);
      SyncService.instance.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);

      for (final width in [390.0, 1200.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        for (final theme in [AppMaterialTheme.lightTheme(), AppMaterialTheme.darkTheme()]) {
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: DialogManager.navigatorKey,
              scaffoldMessengerKey: DialogManager.messengerKey,
              theme: theme,
              home: const Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: SyncSettingsSection(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Sinkronisasi Perangkat'), findsOneWidget);
          expect(find.text('Belum tertaut'), findsOneWidget);
          expect(find.text('Tampilkan Kode Pairing'), findsOneWidget);
          expect(find.text('Masukkan Kode Pairing'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('host pairing dialog opens, copies code, and closes with Escape', (tester) async {
      final server = _FakeSyncServer(nowMs: 1750000000000);
      SyncService.instance.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);

      final clipboardCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          clipboardCalls.add(args['text']?.toString() ?? '');
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: DialogManager.navigatorKey,
          scaffoldMessengerKey: DialogManager.messengerKey,
          theme: AppMaterialTheme.darkTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: SyncSettingsSection(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tampilkan Kode Pairing'));
      await tester.pump();
      final codeFinder = find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}$').hasMatch(w.data ?? ''),
      );
      await _pumpUntil(tester, () => codeFinder.evaluate().isNotEmpty);

      expect(find.text('Kode Pairing Perangkat'), findsOneWidget);
      expect(codeFinder, findsOneWidget);

      await tester.tap(find.byTooltip('Salin kode pairing'));
      await tester.pump();
      expect(clipboardCalls.length, equals(1));
      expect(clipboardCalls.first, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}$')));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Kode Pairing Perangkat'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('join validation, linked toggles, unlink confirmation, and error retry state work', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final server = _FakeSyncServer(nowMs: 1750000000000);
      final roomCreds = SyncCrypto.generateRoomCredentials();
      const seedCode = 'K7M9P4X2';
      final wrapped = SyncCrypto.wrapRoomCredentials(roomCreds, seedCode);
      final emptyCipher = SyncCrypto.encryptEnvelope(
        jsonEncode(SyncPayloadV1.empty(1750000000000).toJson()),
        roomCreds.masterKey,
        roomCreds.roomId,
      );
      server.rooms[roomCreds.roomId] = (
        tokenHash: SyncCrypto.sha256Hex(roomCreds.writeToken),
        revision: 1,
        ciphertext: emptyCipher,
        expiresAt: 1750000000000 + 30 * 24 * 60 * 60 * 1000,
      );
      server.pairings[wrapped.pairingId] = (
        roomId: roomCreds.roomId,
        wrappedSecret: wrapped.wrappedSecret,
        expiresAt: 1750000000000 + 5 * 60 * 1000,
        claimedAt: null,
      );

      SyncService.instance.configureForTest(baseUrl: 'https://fake.local/api/sync', client: server);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: DialogManager.navigatorKey,
          scaffoldMessengerKey: DialogManager.messengerKey,
          theme: AppMaterialTheme.lightTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: SyncSettingsSection(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open join dialog and submit invalid short code -> shows validation error.
      await tester.tap(find.text('Masukkan Kode Pairing'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'AB12');
      await tester.tap(find.text('Tautkan Perangkat'));
      await tester.pump();
      expect(find.text('Masukkan 8 karakter kode pairing.'), findsOneWidget);

      // Submit valid 8-char pairing code -> joins and shows linked controls.
      await tester.enterText(find.byType(TextField), seedCode);
      await tester.tap(find.text('Tautkan Perangkat'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => SyncService.instance.isLinked && find.text('Tautan aktif').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text('Tautan aktif'), findsOneWidget);

      // Manual sync, auto-sync toggle, and settings scope toggle all respond.
      DialogManager.messengerKey.currentState?.clearSnackBars();
      await tester.pump();
      await tester.tap(find.text('Sinkronkan Sekarang'));
      await tester.pump();
      await _pumpUntil(tester, () => SyncService.instance.status != SyncStatus.syncing);
      await tester.pumpAndSettle();
      expect(SyncService.instance.isLinked, isTrue);

      DialogManager.messengerKey.currentState?.clearSnackBars();
      await tester.pumpAndSettle();
      final autoSyncTile = find.widgetWithText(SwitchListTile, 'Sinkronisasi Otomatis');
      expect(SyncService.instance.autoSync, isTrue);
      final writesBeforeAutoSync = DatabaseManager.instance.debugDiskWriteCount;
      await tester.ensureVisible(autoSyncTile);
      await tester.tap(autoSyncTile);
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            SyncService.instance.autoSync == false &&
            DatabaseManager.instance.debugDiskWriteCount > writesBeforeAutoSync,
      );
      await tester.pumpAndSettle();
      expect(SyncService.instance.autoSync, isFalse);

      final settingsScopeTile = find.widgetWithText(SwitchListTile, 'Pengaturan umum');
      expect(SyncService.instance.scopes.settings, isFalse);
      final writesBeforeScope = DatabaseManager.instance.debugDiskWriteCount;
      await tester.ensureVisible(settingsScopeTile);
      await tester.tap(settingsScopeTile);
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            SyncService.instance.scopes.settings == true &&
            DatabaseManager.instance.debugDiskWriteCount > writesBeforeScope,
      );
      await tester.pumpAndSettle();
      expect(SyncService.instance.scopes.settings, isTrue);

      // Force a failing client to verify error state + Coba Lagi button.
      final failingClient = _FailingSyncClient();
      SyncService.instance.configureForTest(baseUrl: 'https://fake.local/api/sync', client: failingClient);
      await tester.runAsync(() async {
        await SyncService.instance.init();
        await SyncService.instance.syncNow();
      });
      await tester.pumpAndSettle();
      expect(find.text('Sinkronisasi tertunda'), findsOneWidget);
      expect(find.text('Coba Lagi'), findsOneWidget);

      // Unlink confirmation dialog returns UI to Belum tertaut.
      final unlinkBtn = find.text('Putuskan Tautan');
      await tester.ensureVisible(unlinkBtn);
      await tester.tap(unlinkBtn);
      await tester.pumpAndSettle();
      expect(find.text('Putuskan tautan perangkat ini?'), findsOneWidget);
      final writesBeforeUnlink = DatabaseManager.instance.debugDiskWriteCount;
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Putuskan Tautan')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            !SyncService.instance.isLinked &&
            DatabaseManager.instance.debugDiskWriteCount > writesBeforeUnlink &&
            find.text('Belum tertaut').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text('Belum tertaut'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      break;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
}

class _FailingSyncClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw http.ClientException('Simulated offline error');
  }
}

class _GatedSyncClient extends http.BaseClient {
  final http.Client inner;
  final bool Function(http.BaseRequest request) shouldDelay;
  final Future<void> Function() onDelayed;

  _GatedSyncClient({
    required this.inner,
    required this.shouldDelay,
    required this.onDelayed,
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (shouldDelay(request)) {
      await onDelayed();
    }
    return inner.send(request);
  }
}
