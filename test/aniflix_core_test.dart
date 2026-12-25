import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:aniflix/models/anime.dart';
import 'package:aniflix/models/film.dart';
import 'package:aniflix/models/history.dart';
import 'package:aniflix/scrapers/anime_movie_scraper.dart';
import 'package:aniflix/scrapers/film_scraper.dart';
import 'package:aniflix/screens/detail/detail_shared.dart';
import 'package:aniflix/screens/watch_read/video_film_screen.dart';
import 'package:aniflix/services/crypto_js_decrypt.dart';
import 'package:aniflix/services/domain_changer.dart';
import 'package:aniflix/services/download_service.dart';
import 'package:aniflix/services/film_web_bridge_service.dart';
import 'package:aniflix/services/hls_proxy_server.dart';
import 'package:aniflix/services/subtitle_parser.dart';
import 'package:aniflix/services/unpacker.dart';
import 'package:aniflix/services/video_upscale_service.dart';

String _encryptOpenSslAesCbc(String plaintext, String passphrase, List<int> salt) {
  final derived = BytesBuilder();
  Uint8List? prev;
  final passBytes = utf8.encode(passphrase);
  while (derived.length < 48) {
    final input = BytesBuilder();
    if (prev != null) input.add(prev);
    input.add(passBytes);
    input.add(salt);
    final digest = Uint8List.fromList(md5.convert(input.toBytes()).bytes);
    derived.add(digest);
    prev = digest;
  }
  final keyAndIv = Uint8List.fromList(derived.toBytes().sublist(0, 48));
  final key = enc.Key(keyAndIv.sublist(0, 32));
  final iv = enc.IV(keyAndIv.sublist(32, 48));
  final encrypted = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc))
      .encrypt(plaintext, iv: iv);

  final out = BytesBuilder()
    ..add(utf8.encode('Salted__'))
    ..add(salt)
    ..add(encrypted.bytes);
  return base64.encode(out.toBytes());
}

void main() {
  group('CryptoJsDecrypt', () {
    test('decrypts OpenSSL Salted__ AES-256-CBC payload', () {
      const secret = 'nYTInq9MwR4pWa8yeXtu/2iO3t9nGP65WHpWEvqpEdU=';
      const sampleJson = '{"imageSrc":["https://img.example.com/1.jpg"]}';
      final payload = _encryptOpenSslAesCbc(sampleJson, secret, [1, 2, 3, 4, 5, 6, 7, 8]);

      final decrypted = CryptoJsDecrypt.decrypt(payload, secret);
      expect(decrypted, equals(sampleJson));
    });

    test('throws FormatException on invalid header or short payload', () {
      expect(() => CryptoJsDecrypt.decrypt('abc=', 'key'), throwsFormatException);
      final badHeader = base64.encode(utf8.encode('NotSalt!1234567890123456'));
      expect(() => CryptoJsDecrypt.decrypt(badHeader, 'key'), throwsFormatException);
    });
  });

  group('PackerUnpacker', () {
    test('detects and unpacks Dean Edwards P.A.C.K.E.R. JS', () {
      const packed =
          "eval(function(p,a,c,k,e,d){e=function(c){return c};if(!''.replace(/^/,String)){while(c--){d[c]=k[c]||c}k=[function(e){return d[e]}];e=function(){return'\\\\w+'};c=1};while(c--){if(k[c]){p=p.replace(new RegExp('\\\\b'+e(c)+'\\\\b','g'),k[c])}}return p}('0 1=\"2://3.4/5.6\";',7,7,'var|src|https|cdn|example|video|mp4'.split('|'),0,{}))";
      expect(PackerUnpacker.detect(packed), isTrue);
      final unpacked = PackerUnpacker.unpack(packed);
      expect(unpacked, equals('var src="https://cdn.example/video.mp4";'));
    });
  });

  group('SubtitleParser', () {
    test('parses VTT & SRT cues, strips tags, and stringifies WEBVTT', () {
      const raw = '''WEBVTT

1
00:00:01,500 --> 00:00:03.250
<i>Halo</i> dunia!\\NBaris dua

2
00:01:05.000 --> 00:01:07.000
<b>Tes</b> &amp; Cek
''';
      final items = SubtitleParser.parseSubtitles(raw);
      expect(items.length, equals(2));
      expect(items[0].startTime, closeTo(1.5, 0.001));
      expect(items[0].endTime, closeTo(3.25, 0.001));
      expect(items[0].text, equals('Halo dunia! Baris dua'));
      expect(items[1].startTime, closeTo(65.0, 0.001));
      expect(items[1].text, equals('Tes & Cek'));

      final outVtt = SubtitleParser.stringifySubtitles(items);
      expect(outVtt, startsWith('WEBVTT'));
      expect(outVtt, contains('00:00:01.500 --> 00:00:03.250'));
      expect(outVtt, contains('Tes &amp; Cek'));
    });

    test('decodes UTF-8 BOM and UTF-16LE BOM subtitle buffers', () {
      final utf8Bom = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('WEBVTT')]);
      expect(SubtitleParser.decodeSubtitleBuffer(utf8Bom), equals('WEBVTT'));

      final utf16Le = Uint8List.fromList([0xFF, 0xFE, 0x48, 0x00, 0x69, 0x00]);
      expect(SubtitleParser.decodeSubtitleBuffer(utf16Le), equals('Hi'));
    });
  });

  group('DomainChanger', () {
    test('updates legacy domains to current domain while preserving path & query', () {
      final updatedAnime = DomainChanger.generateUrlWithLatestDomain(
        'https://otakudesu.cloud/anime/naruto/?ep=1',
      );
      expect(updatedAnime, contains('otakudesu'));
      expect(updatedAnime, endsWith('/anime/naruto/?ep=1'));

      final updatedMovie = DomainChanger.generateUrlWithLatestDomain(
        'https://154.26.137.28/anime/test/',
      );
      expect(updatedMovie, equals('https://154.26.137.28/anime/test/'));

      final updatedNovel = DomainChanger.generateUrlWithLatestDomain(
        'https://old.meionovels.org/novel/abc/',
      );
      expect(updatedNovel, equals('https://old.meionovels.com/novel/abc/'));
    });
  });

  group('FilmScraper HLS helpers', () {
    const sampleMaster = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480,NAME="480p"
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1920x1080,NAME="1080p"
https://cdn.example.com/high/index.m3u8''';

    test('resolveMasterPlaylist extracts and sorts variants descending by bandwidth', () {
      final variants = FilmScraper.resolveMasterPlaylist(
        sampleMaster,
        'https://cdn.example.com/master.m3u8',
      );
      expect(variants.length, equals(2));
      expect(variants.first.name, equals('1080p'));
      expect(variants.first.bw, equals(2400000));
      expect(variants.last.url, equals('https://cdn.example.com/low/index.m3u8'));
    });

    test('filterManifestByResolution keeps matching variant', () {
      final filtered = FilmScraper.filterManifestByResolution(sampleMaster, '1080p');
      expect(filtered, contains('NAME="1080p"'));
      expect(filtered, isNot(contains('NAME="480p"')));
    });

    test('resolveMasterPlaylist estimates labels from bandwidth when NAME and RESOLUTION are absent', () {
      const bandwidthOnlyMaster = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=153985
data-533972.json
#EXT-X-STREAM-INF:BANDWIDTH=637234
data-867494.json''';

      final variants = FilmScraper.resolveMasterPlaylist(
        bandwidthOnlyMaster,
        'https://cdn.example.com/hls/master.m3u8',
      );
      expect(variants.length, equals(2));
      expect(variants[0].name, equals('720p'));
      expect(variants[0].bw, equals(637234));
      expect(variants[0].resolution, equals('Unknown'));
      expect(variants[0].url, equals('https://cdn.example.com/hls/data-867494.json'));
      expect(variants[1].name, equals('360p'));
      expect(variants[1].bw, equals(153985));
      expect(variants[1].resolution, equals('Unknown'));
      expect(variants[1].url, equals('https://cdn.example.com/hls/data-533972.json'));
    });

    test('resolveMasterPlaylist covers 3-tier CDN encoding and out-of-range bandwidths', () {
      const rangeMaster = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=48000
v0.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=167000
v1.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=684000
v2.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1450000
v3.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=12500000
v4.m3u8''';

      final variants = FilmScraper.resolveMasterPlaylist(
        rangeMaster,
        'https://cdn.example.com/master.m3u8',
      );
      expect(
        variants.map((v) => v.name).toList(),
        equals(['12.5 Mbps', '1080p', '720p', '360p', '48 kbps']),
      );
    });

    test('resolveMasterPlaylist disambiguates duplicate estimated buckets', () {
      const dupMaster = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=550000
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900000
mid.m3u8''';

      final variants = FilmScraper.resolveMasterPlaylist(
        dupMaster,
        'https://cdn.example.com/master.m3u8',
      );
      expect(
        variants.map((v) => v.name).toList(),
        equals(['720p (900 kbps)', '720p (550 kbps)']),
      );
    });

    test('filterManifestByResolution supports estimated labels and falls back when unmatched', () {
      const bandwidthOnlyMaster = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=153985
data-533972.json
#EXT-X-STREAM-INF:BANDWIDTH=637234
data-867494.json''';

      final only720p = FilmScraper.filterManifestByResolution(bandwidthOnlyMaster, '720p');
      expect(only720p, contains('data-867494.json'));
      expect(only720p, isNot(contains('data-533972.json')));

      final only360p = FilmScraper.filterManifestByResolution(bandwidthOnlyMaster, '360p');
      expect(only360p, contains('data-533972.json'));
      expect(only360p, isNot(contains('data-867494.json')));

      const dupMaster = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=550000
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900000
mid.m3u8''';

      final onlyLow = FilmScraper.filterManifestByResolution(dupMaster, '720p (550 kbps)');
      expect(onlyLow, contains('low.m3u8'));
      expect(onlyLow, isNot(contains('mid.m3u8')));

      final unmatched = FilmScraper.filterManifestByResolution(bandwidthOnlyMaster, '1080p');
      expect(unmatched, equals(bandwidthOnlyMaster));
    });

    test('rewriteManifestToLocalProxy rewrites segment URLs to localhost proxy', () {
      const mediaPlaylist = '''#EXTM3U
#EXTINF:6.0,
seg1.ts
#EXTINF:6.0,
seg2.ts''';
      final rewritten = FilmScraper.rewriteManifestToLocalProxy(
        port: 43621,
        data: mediaPlaylist,
        baseUrl: 'https://cdn.example.com/stream',
        masterResolution: 'Auto',
      );
      expect(
        rewritten,
        contains('http://localhost:43621/segment?url=https%3A%2F%2Fcdn.example.com%2Fstream%2Fseg1.ts'),
      );
    });
  });

  group('FilmWebBridgeService', () {
    test('dispatches fetch over JS executor, strips forbidden headers, and resolves response', () async {
      final bridge = FilmWebBridgeService.instance;
      String? capturedScript;
      bridge.registerExecutor((script) async {
        capturedScript = script;
        final idMatch = RegExp(r'__aniFilmFetch\((\d+),').firstMatch(script);
        final reqId = int.parse(idMatch!.group(1)!);
        bridge.handleWebMessage({
          'source': 'ani-film-fetch',
          'reqId': reqId,
          'status': 200,
          'challenge': false,
          'body': '{"above":[],"below":[]}',
          'ua': 'Mozilla/5.0 TestEdge/135.0',
        });
      });
      bridge.handleWebMessage({
        'source': 'ani-film-fetch',
        'type': 'boot',
        'challenge': false,
        'ua': 'Mozilla/5.0 BootEdge/135.0',
      });

      final res = await bridge.fetch(
        'https://z4.idlixku.com/api/homepage',
        headers: {
          'accept': 'application/json',
          'Origin': 'https://evil.example',
          'sec-ch-ua-platform': 'Android',
        },
      );

      expect(res.statusCode, equals(200));
      expect(res.isChallenge, isFalse);
      expect(res.body, equals('{"above":[],"below":[]}'));
      expect(bridge.browserUserAgent, equals('Mozilla/5.0 TestEdge/135.0'));
      expect(capturedScript, contains('"accept":"application/json"'));
      expect(capturedScript, isNot(contains('evil.example')));
      expect(capturedScript, isNot(contains('sec-ch-ua-platform')));

      bridge.registerExecutor(null);
    });

    test('refreshDidCookie extracts httpOnly did cookie from Network.getCookies JSON', () async {
      final bridge = FilmWebBridgeService.instance;
      bridge.didCookie = null;
      bridge.registerCookieReader((url) async {
        expect(url, equals(FilmWebBridgeService.originUrl));
        return jsonEncode({
          'cookies': [
            {'name': 'cf_clearance', 'value': 'clr_1', 'httpOnly': true},
            {'name': 'did', 'value': 'device_id_xyz_789', 'httpOnly': true},
          ],
        });
      });

      final did = await bridge.refreshDidCookie();
      expect(did, equals('device_id_xyz_789'));
      expect(bridge.didCookie, equals('device_id_xyz_789'));

      bridge.registerCookieReader(null);
    });
  });

  group('HlsProxyServer & VortexBridge helpers', () {
    test('resolveUrlWithQuery resolves relative URL and inherits missing query params', () {
      final resolved = HlsProxyServer.resolveUrlWithQuery(
        'seg01.ts',
        'https://cdn.example.com/hls/720p/index.m3u8?t=tok123&exp=999',
      );
      expect(
        resolved,
        equals('https://cdn.example.com/hls/720p/seg01.ts?t=tok123&exp=999'),
      );

      final overridden = HlsProxyServer.resolveUrlWithQuery(
        'seg02.ts?t=newTok',
        'https://cdn.example.com/hls/720p/index.m3u8?t=oldTok&exp=999',
      );
      final parsed = Uri.parse(overridden);
      expect(parsed.path, equals('/hls/720p/seg02.ts'));
      expect(parsed.queryParameters['t'], equals('newTok'));
      expect(parsed.queryParameters['exp'], equals('999'));
    });

    test('buildVortexBridgeStreamUrl and buildVortexBridgeDownloadUrl encode expected payload', () {
      const sampleStream = FilmDetailStream(
        streamingLink: 'https://cdn.example.com/master.m3u8?t=abc',
        subtitleLink: 'https://cdn.example.com/sub.vtt',
        title: 'Inception (2010)',
        originalLanguage: 'en',
        country: 'US',
        releaseDate: '2010-07-16',
        backgroundImage: '',
        rating: '8.8',
        genres: ['Sci-Fi'],
        synopsis: 'Dreams',
        thumbnailUrl: '',
        season: '1',
        episode: '2',
        variants: [],
        claim: 'claim_xyz',
        redeemUrl: 'https://z4.idlixku.com/api/watch/session/redeem',
        renewalToken: 'ren_123',
        progressToken: 'prog_456',
        claimExpiresAt: 1700001000,
        expiresTokenAt: 1700000500,
        didCookie: 'did_cookie_val',
      );

      final streamUri = Uri.parse(buildVortexBridgeStreamUrl(sampleStream, '720p'));
      expect(streamUri.host, equals('vortexbridge.pirles.my.id'));
      expect(streamUri.path, equals('/api/proxy-playlist/stream.m3u8'));
      expect(streamUri.queryParameters['res'], equals('720p'));
      expect(streamUri.queryParameters['claim'], equals('claim_xyz'));
      expect(streamUri.queryParameters['renewalToken'], equals('ren_123'));
      expect(streamUri.queryParameters['progressToken'], equals('prog_456'));
      expect(streamUri.queryParameters['didCookie'], equals('did_cookie_val'));

      final dlUri = Uri.parse(buildVortexBridgeDownloadUrl(sampleStream));
      final hex = dlUri.queryParameters['data']!;
      final decodedBytes = <int>[
        for (int i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
      ];
      final decodedMap = jsonDecode(utf8.decode(decodedBytes)) as Map<String, dynamic>;
      expect(decodedMap['title'], equals('Inception (2010) Season 1 Episode 2'));
      expect(decodedMap['streamingLink'], equals('https://cdn.example.com/master.m3u8?t=abc'));
      expect(decodedMap['claim'], equals('claim_xyz'));
      expect(decodedMap['progressToken'], equals('prog_456'));
      expect(decodedMap['didCookie'], equals('did_cookie_val'));
    });

    test('FilmScraper playback protocol helpers match z4.idlixku.com v1.10.0', () {
      expect(FilmScraper.authClientVersion, equals('1.10.0'));
      expect(FilmScraper.proactiveRenewThresholdSec, equals(120));

      expect(
        FilmScraper.isExternalPentosRedeemUrl('https://em.kryptonitedot.com/api/play'),
        isTrue,
      );
      expect(
        FilmScraper.isExternalPentosRedeemUrl('https://edge.majorplay.net/api/play'),
        isTrue,
      );
      expect(
        FilmScraper.isExternalPentosRedeemUrl('https://z4.idlixku.com/api/watch/session/redeem'),
        isFalse,
      );

      expect(
        FilmScraper.resolveApiBaseOrigin('https://em.kryptonitedot.com/api/play'),
        equals(FilmScraper.filmBaseUrl),
      );
      expect(
        FilmScraper.normalizeRedeemUrl('/watch/session/redeem'),
        equals('${FilmScraper.filmBaseUrl}/api/watch/session/redeem'),
      );

      final syncedPentos = FilmScraper.syncPlaybackUrlToken(
        'https://g8.example.space/v/abc/files/seg-1.webp?t=old',
        'new_tok',
      );
      expect(syncedPentos.queryParameters['t'], equals('new_tok'));
      expect(syncedPentos.queryParameters['pm'], equals('browser'));

      final syncedOther = FilmScraper.syncPlaybackUrlToken(
        'https://cdn.example.com/hls/seg-1.ts?t=old',
        'new_tok',
      );
      expect(syncedOther.queryParameters['t'], equals('new_tok'));
      expect(syncedOther.queryParameters.containsKey('pm'), isFalse);

      expect(FilmScraper.isRecoverablePlaybackStatus(401, const {}), isTrue);
      expect(FilmScraper.isRecoverablePlaybackStatus(403, const {}), isTrue);
      expect(FilmScraper.isRecoverablePlaybackStatus(410, const {}), isTrue);
      expect(
        FilmScraper.isRecoverablePlaybackStatus(403, const {'x-auth-reason': 'bad-signature'}),
        isFalse,
      );
      expect(
        FilmScraper.isRecoverablePlaybackStatus(401, const {'X-Auth-Reason': 'wrong-prefix'}),
        isFalse,
      );
      expect(FilmScraper.isRecoverablePlaybackStatus(404, const {}), isFalse);
    });

    test('HlsProxyServer handles 410 claim expiration by refreshing claim with progressToken and retrying redeem', () async {
      final service = FilmWebBridgeService.instance;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final jwtHeader = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
      final jwtPayload = base64Url.encode(utf8.encode('{"sub":"u1","exp":${now + 900}}'));
      final validJwt = '$jwtHeader.$jwtPayload.sig';

      final observedUrls = <String>[];
      final refreshPayloads = <Map<String, dynamic>>[];

      service.registerCookieReader((url) async => jsonEncode({
            'cookies': [
              {'name': 'has_session', 'value': '1'},
              {'name': 'has_access', 'value': '1'},
              {'name': 'access_token', 'value': validJwt},
            ],
          }));
      service.registerExecutor((script) async {
        final callMatch = RegExp(
          r'__aniFilmFetch\((\d+),\s*"([^"]+)",\s*"([^"]+)",\s*(\{.*?\}),\s*(null|"(?:\\.|[^"\\])*")',
        ).firstMatch(script);
        if (callMatch == null) return;
        final reqId = int.parse(callMatch.group(1)!);
        final url = callMatch.group(2)!;
        final rawBodyLiteral = callMatch.group(5)!;
        observedUrls.add(url);
        Map<String, dynamic> reqBody = {};
        if (rawBodyLiteral != 'null') {
          final decodedStr = jsonDecode(rawBodyLiteral) as String;
          reqBody = jsonDecode(decodedStr) as Map<String, dynamic>;
        }

        if (url.endsWith('/api/watch/session/redeem')) {
          if (reqBody['claim'] == 'stale_claim') {
            service.handleWebMessage({
              'source': 'ani-film-fetch',
              'type': 'response',
              'reqId': reqId,
              'status': 410,
              'body': jsonEncode({'error': 'Claim expired'}),
              'isChallenge': false,
            });
          } else {
            service.handleWebMessage({
              'source': 'ani-film-fetch',
              'type': 'response',
              'reqId': reqId,
              'status': 200,
              'body': jsonEncode({
                'code': 'ok',
                'url': 'https://g8.example.space/v/v1/master.m3u8?t=tok_fresh_flutter',
                'expiresAt': now + 1800,
              }),
              'isChallenge': false,
            });
          }
          return;
        }

        if (url.endsWith('/api/watch/session/refresh-claim')) {
          refreshPayloads.add(reqBody);
          service.handleWebMessage({
            'source': 'ani-film-fetch',
            'type': 'response',
            'reqId': reqId,
            'status': 200,
            'body': jsonEncode({
              'claim': 'refreshed_claim',
              'claimExpiresAt': now + 3600,
              'renewalToken': 'ren_next',
              'progressToken': 'prog_next',
            }),
            'isChallenge': false,
          });
        }
      });
      service.markOriginReady(hasChallenge: false);

      try {
        final proxy = HlsProxyServer();
        proxy.updateStreamData(
          FilmDetailStream(
            streamingLink: 'https://g8.example.space/v/v1/master.m3u8?t=old_tok',
            title: 'Test',
            originalLanguage: 'en',
            country: 'US',
            releaseDate: '2026-01-01',
            backgroundImage: '',
            rating: '8',
            genres: const [],
            synopsis: '',
            thumbnailUrl: '',
            claim: 'stale_claim',
            redeemUrl: '${FilmScraper.filmBaseUrl}/api/watch/session/redeem',
            renewalToken: 'ren_1',
            progressToken: 'prog_1',
            claimExpiresAt: now + 3600,
            expiresTokenAt: now + 60, // within 120s proactive threshold
          ),
        );

        final rot = await proxy.checkAndRotateToken();
        expect(rot.rotated, isTrue);
        expect(rot.failed, isFalse);
        expect(proxy.activeToken, equals('tok_fresh_flutter'));
        expect(refreshPayloads.length, equals(1));
        expect(refreshPayloads.first['renewalToken'], equals('ren_1'));
        expect(refreshPayloads.first['progressToken'], equals('prog_1'));
        expect(
          observedUrls.where((u) => u.endsWith('/api/watch/session/redeem')).length,
          equals(2),
        );
      } finally {
        service.registerExecutor(null);
        service.registerCookieReader(null);
      }
    });

    test('resolveEffectiveFilmResolution picks first variant for Auto when available', () {
      const withVariants = FilmDetailStream(
        streamingLink: 'https://cdn.example.com/master.m3u8',
        subtitleLink: null,
        title: 'Test Movie',
        originalLanguage: 'en',
        country: 'US',
        releaseDate: '2025-01-01',
        backgroundImage: '',
        rating: '8.0',
        genres: ['Action'],
        synopsis: '',
        thumbnailUrl: '',
        season: '1',
        episode: null,
        variants: [
          HlsVariant(bw: 5000000, resolution: '1920x1080', name: '1080p', url: 'https://cdn.example.com/1080p.m3u8'),
          HlsVariant(bw: 2500000, resolution: '1280x720', name: '720p', url: 'https://cdn.example.com/720p.m3u8'),
        ],
        renewalToken: 'ren',
        claimExpiresAt: 0,
        expiresTokenAt: 0,
      );

      expect(resolveEffectiveFilmResolution(withVariants, 'Auto'), equals('1080p'));
      expect(resolveEffectiveFilmResolution(withVariants, '720p'), equals('720p'));

      final emptyVariants = FilmDetailStream(
        streamingLink: withVariants.streamingLink,
        subtitleLink: null,
        title: withVariants.title,
        originalLanguage: 'en',
        country: 'US',
        releaseDate: '2025-01-01',
        backgroundImage: '',
        rating: '8.0',
        genres: const ['Action'],
        synopsis: '',
        thumbnailUrl: '',
        season: '1',
        episode: null,
        variants: const [],
        renewalToken: 'ren',
        claimExpiresAt: 0,
        expiresTokenAt: 0,
      );
      expect(resolveEffectiveFilmResolution(emptyVariants, 'Auto'), equals('Auto'));
    });
  });

  group('detail_shared helpers', () {
    test('formatSecondsClock formats seconds into MM:SS and H:MM:SS', () {
      expect(formatSecondsClock(null), equals(''));
      expect(formatSecondsClock(0), equals(''));
      expect(formatSecondsClock(65), equals('01:05'));
      expect(formatSecondsClock(3661), equals('1:01:01'));
    });

    test('extractHostLabel extracts host from valid URLs', () {
      expect(extractHostLabel('https://otakudesu.blog/anime/test/'), equals('otakudesu.blog'));
      expect(extractHostLabel('invalid'), equals(''));
    });

    test('isHistoryEntryMatch matches by normalized URL or episode label', () {
      const history = HistoryItem(
        title: 'Test Anime',
        episode: 'Episode 5',
        link: 'https://otakudesu.blog/episode/test-ep-5/',
        thumbnailUrl: '',
        date: 1700000000000,
      );
      expect(
        isHistoryEntryMatch(
          history,
          itemUrl: 'https://otakudesu.blog/episode/test-ep-5',
          itemLabel: 'Episode 1',
        ),
        isTrue,
      );
      expect(
        isHistoryEntryMatch(
          history,
          itemUrl: 'https://other.example/ep5',
          itemLabel: 'episode 5',
        ),
        isTrue,
      );
      expect(
        isHistoryEntryMatch(
          history,
          itemUrl: 'https://otakudesu.blog/episode/test-ep-6/',
          itemLabel: 'Episode 6',
        ),
        isFalse,
      );
      expect(
        isHistoryEntryMatch(
          null,
          itemUrl: 'https://otakudesu.blog/episode/test-ep-5/',
          itemLabel: 'Episode 5',
        ),
        isFalse,
      );
    });
  });

  group('DownloadService helpers', () {
    test('formatBytes formats bytes, KB, MB, and GB cleanly', () {
      expect(DownloadService.formatBytes(0), equals('0 B'));
      expect(DownloadService.formatBytes(512), equals('512 B'));
      expect(DownloadService.formatBytes(1536), equals('1.5 KB'));
      expect(DownloadService.formatBytes(5 * 1024 * 1024), equals('5.00 MB'));
      expect(DownloadService.formatBytes(2 * 1024 * 1024 * 1024), equals('2.00 GB'));
    });

    test('formatSpeed formats bytes per second', () {
      expect(DownloadService.formatSpeed(0), equals('0 B/s'));
      expect(DownloadService.formatSpeed(2048), equals('2.0 KB/s'));
      expect(DownloadService.formatSpeed(3.5 * 1024 * 1024), equals('3.50 MB/s'));
    });

    test('formatEta formats remaining seconds concisely', () {
      expect(DownloadService.formatEta(null), equals(''));
      expect(DownloadService.formatEta(0), equals(''));
      expect(DownloadService.formatEta(45), equals('45d'));
      expect(DownloadService.formatEta(135), equals('2m 15d'));
      expect(DownloadService.formatEta(3720), equals('1j 2m'));
    });

    test('cancelDownload and removeTask delete the target file from disk', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tempDir = await Directory.systemTemp.createTemp('aniflix_dl_test_');
      try {
        final ds = DownloadService.instance;
        ds.tasks.clear();

        final fileA = File('${tempDir.path}${Platform.pathSeparator}video_a.mp4');
        await fileA.writeAsBytes([1, 2, 3, 4]);
        final taskA = DownloadTask(
          id: 'task_a',
          url: 'https://example.com/a.mp4',
          title: 'Video A',
          resolution: '720p',
          fileName: 'video_a.mp4',
          savePath: fileA.path,
          status: DownloadStatus.paused,
        );
        ds.tasks.add(taskA);

        await ds.cancelDownload('task_a');
        expect(await fileA.exists(), isFalse);
        expect(taskA.isCancelled, isTrue);

        final fileB = File('${tempDir.path}${Platform.pathSeparator}video_b.mp4');
        await fileB.writeAsBytes([5, 6, 7, 8]);
        final taskB = DownloadTask(
          id: 'task_b',
          url: 'https://example.com/b.mp4',
          title: 'Video B',
          resolution: '1080p',
          fileName: 'video_b.mp4',
          savePath: fileB.path,
          status: DownloadStatus.completed,
        );
        ds.tasks.add(taskB);

        await ds.removeTask('task_b');
        expect(await fileB.exists(), isFalse);
        expect(ds.tasks.any((t) => t.id == 'task_b'), isFalse);

        ds.tasks.clear();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('AnimeMovieScraper.extractStreamingTitle', () {
    test('extracts base title when i > a is at a shifted child index', () {
      const html = '''
      <html><body>
        <div class="entry-content">
          <p>Intro</p>
          <i><a href="https://v1.animesail.xyz/anime/kimetsu-movie/">Kimetsu no Yaiba Movie</a></i>
        </div>
      </body></html>
      ''';
      final doc = html_parser.parse(html);
      const nav = EpisodeNavigationData(animeDetail: 'https://v1.animesail.xyz/anime/kimetsu-movie/');
      expect(
        AnimeMovieScraper.extractStreamingTitle(doc, nav),
        equals('Kimetsu no Yaiba Movie'),
      );
    });

    test('composes multi-episode title from entry-content i a and h2', () {
      const html = '''
      <html><body>
        <div class="entry-content">
          <h2>Nonton Anime Contoh 05 Subtitle Indonesia</h2>
          <i><a href="https://v1.animesail.xyz/anime/contoh/">Anime Contoh</a></i>
        </div>
      </body></html>
      ''';
      final doc = html_parser.parse(html);
      const nav = EpisodeNavigationData(
        animeDetail: 'https://v1.animesail.xyz/anime/contoh/',
        next: 'https://v1.animesail.xyz/contoh-episode-6/',
      );
      expect(
        AnimeMovieScraper.extractStreamingTitle(doc, nav),
        equals('Anime Contoh Episode 05 Subtitle Indonesia'),
      );
    });

    test('falls back to header > h1.entry-title for single movie and strips Subtitle Indonesia', () {
      const html = '''
      <html><body>
        <header>
          <h1 class="entry-title">Suzume no Tojimari Subtitle Indonesia - AnimeSail</h1>
        </header>
        <div class="entry-content"></div>
      </body></html>
      ''';
      final doc = html_parser.parse(html);
      const nav = EpisodeNavigationData(animeDetail: '');
      expect(
        AnimeMovieScraper.extractStreamingTitle(doc, nav),
        equals('Suzume no Tojimari'),
      );
    });

    test('does not duplicate Episode when h1.entry-title already contains Episode', () {
      const html = '''
      <html><body>
        <header>
          <h1 class="entry-title">Frieren Episode 3 Subtitle Indonesia</h1>
        </header>
        <div class="entry-content"></div>
      </body></html>
      ''';
      final doc = html_parser.parse(html);
      const nav = EpisodeNavigationData(
        animeDetail: '',
        previous: 'https://v1.animesail.xyz/frieren-episode-2/',
      );
      expect(
        AnimeMovieScraper.extractStreamingTitle(doc, nav),
        equals('Frieren Episode 3 Subtitle Indonesia'),
      );
    });

    test('falls back to h2, og:title, and title tags stripping site suffix', () {
      const h2Html = '''
      <html><body>
        <div class="entry-content">
          <h2>Movie Judul A Subtitle Indonesia</h2>
        </div>
      </body></html>
      ''';
      expect(
        AnimeMovieScraper.extractStreamingTitle(
          html_parser.parse(h2Html),
          const EpisodeNavigationData(animeDetail: ''),
        ),
        equals('Movie Judul A'),
      );

      const ogHtml = '''
      <html><head>
        <meta property="og:title" content="Movie Judul B - AnimeSail">
      </head><body></body></html>
      ''';
      expect(
        AnimeMovieScraper.extractStreamingTitle(
          html_parser.parse(ogHtml),
          const EpisodeNavigationData(animeDetail: ''),
        ),
        equals('Movie Judul B'),
      );

      const titleHtml = '''
      <html><head>
        <title>Movie Judul C - AnimeSail</title>
      </head><body></body></html>
      ''';
      expect(
        AnimeMovieScraper.extractStreamingTitle(
          html_parser.parse(titleHtml),
          const EpisodeNavigationData(animeDetail: ''),
        ),
        equals('Movie Judul C'),
      );
    });

    test('returns base title without trailing Episode when multi-episode heading lacks episode number', () {
      const html = '''
      <html><body>
        <div class="entry-content">
          <h2>Special OVA</h2>
          <i><a href="https://v1.animesail.xyz/anime/ova/">Anime OVA</a></i>
        </div>
      </body></html>
      ''';
      final doc = html_parser.parse(html);
      const nav = EpisodeNavigationData(
        animeDetail: 'https://v1.animesail.xyz/anime/ova/',
        next: 'https://v1.animesail.xyz/ova-2/',
      );
      expect(
        AnimeMovieScraper.extractStreamingTitle(doc, nav),
        equals('Anime OVA'),
      );
    });

    test('falls back to readable URL slug when HTML has no title elements', () {
      final doc = html_parser.parse('<html><body></body></html>');
      const nav = EpisodeNavigationData(animeDetail: '');
      expect(
        AnimeMovieScraper.extractStreamingTitle(
          doc,
          nav,
          url: 'https://v1.animesail.xyz/kimetsu-no-yaiba-movie-mugen-ressha-hen/',
        ),
        equals('kimetsu no yaiba movie mugen ressha hen'),
      );
    });
  });

  group('VideoUpscaleService', () {
    final svc = VideoUpscaleService.instance;

    test('computeAnime4kTargetSize matches physical display pixels and exceeds 1.2x threshold', () {
      // 720p video inside a small windowed viewport (800x450 logical @ 1.0 DPR)
      // must still enforce >=1.5x (1920x1080) so Anime4K upscale shaders activate.
      final windowed720 = svc.computeAnime4kTargetSize(
        videoWidth: 1280,
        videoHeight: 720,
        viewportLogicalWidth: 800,
        viewportLogicalHeight: 450,
        devicePixelRatio: 1.0,
        preset: 'mode_a_fast',
      );
      expect(windowed720, equals((width: 1920, height: 1080)));
      expect(windowed720!.width / 1280, greaterThan(1.2));
      expect(windowed720.height / 720, greaterThan(1.2));

      // 720p video fullscreen on a 1440p monitor (1707x960 logical @ 1.5 DPR = 2560x1440)
      final fullscreen1440 = svc.computeAnime4kTargetSize(
        videoWidth: 1280,
        videoHeight: 720,
        viewportLogicalWidth: 1706.67,
        viewportLogicalHeight: 960,
        devicePixelRatio: 1.5,
        preset: 'mode_a_hq',
      );
      expect(fullscreen1440, equals((width: 2560, height: 1440)));

      // 1080p video on 1080p monitor: Mode A stays 1920x1080 (Restore CNN runs natively),
      // while Mode C scales to 2400x1350 (>1.2x) so Upscale_Denoise_CNN_x2 executes.
      final hd1080ModeA = svc.computeAnime4kTargetSize(
        videoWidth: 1920,
        videoHeight: 1080,
        viewportLogicalWidth: 1920,
        viewportLogicalHeight: 1080,
        devicePixelRatio: 1.0,
        preset: 'mode_a_fast',
      );
      expect(hd1080ModeA, equals((width: 1920, height: 1080)));

      final hd1080ModeC = svc.computeAnime4kTargetSize(
        videoWidth: 1920,
        videoHeight: 1080,
        viewportLogicalWidth: 1920,
        viewportLogicalHeight: 1080,
        devicePixelRatio: 1.0,
        preset: 'mode_c_fast',
      );
      expect(hd1080ModeC, equals((width: 2400, height: 1350)));
      expect(hd1080ModeC!.width / 1920, greaterThan(1.2));
      expect(hd1080ModeC.height / 1080, greaterThan(1.2));

      // Preserves ultrawide 2.40:1 aspect ratio and caps at 3840 width on 5K viewport.
      final ultrawide = svc.computeAnime4kTargetSize(
        videoWidth: 1920,
        videoHeight: 800,
        viewportLogicalWidth: 5120,
        viewportLogicalHeight: 2880,
        devicePixelRatio: 1.0,
        preset: 'mode_b_hq',
      );
      expect(ultrawide, equals((width: 3840, height: 1600)));
    });

    test('buildVsrFilter and upscalerStatusLabel handle RTX active vs pending restart', () {
      expect(
        svc.buildVsrFilter(scaleFactor: 'auto', videoHeight: 720),
        equals('d3d11vpp=scale=2:scaling-mode=nvidia'),
      );
      expect(
        svc.buildVsrFilter(scaleFactor: 'auto', videoHeight: 1080),
        equals('d3d11vpp=scale=1.5:scaling-mode=nvidia'),
      );
      expect(
        svc.buildVsrFilter(scaleFactor: 'auto', videoHeight: 2160),
        isEmpty,
      );

      const pendingRtx = GpuInfo(
        adapters: [],
        hasNvidiaRtx: true,
        rtxAdapterName: 'NVIDIA GeForce RTX 5060 Laptop GPU',
        primaryAdapterName: 'Intel(R) Graphics',
        isRunningOnRtx: false,
        isHybridGpu: true,
        gpuPreference: 'high_performance',
        exePath: 'aniflix.exe',
      );
      expect(
        svc.upscalerStatusLabel(
          mode: 'nvidia_vsr',
          vsrScaleFactor: 'auto',
          anime4kPreset: 'mode_a_fast',
          gpuInfo: pendingRtx,
          videoHeight: 720,
        ),
        equals('NVIDIA RTX VSR (Perlu Restart ke RTX)'),
      );

      const activeRtx = GpuInfo(
        adapters: [],
        hasNvidiaRtx: true,
        rtxAdapterName: 'NVIDIA GeForce RTX 5060 Laptop GPU',
        primaryAdapterName: 'NVIDIA GeForce RTX 5060 Laptop GPU',
        isRunningOnRtx: true,
        isHybridGpu: true,
        gpuPreference: 'high_performance',
        exePath: 'aniflix.exe',
      );
      expect(
        svc.upscalerStatusLabel(
          mode: 'nvidia_vsr',
          vsrScaleFactor: 'auto',
          anime4kPreset: 'mode_a_fast',
          gpuInfo: activeRtx,
          videoHeight: 720,
        ),
        equals('NVIDIA RTX VSR (Auto 2x)'),
      );
    });
  });
}
