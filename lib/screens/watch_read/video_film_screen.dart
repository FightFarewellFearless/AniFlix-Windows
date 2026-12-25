import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../models/film.dart';
import '../../models/history.dart';
import '../../models/subtitle_settings.dart';
import '../../scrapers/film_scraper.dart';
import '../../services/film_web_bridge_service.dart';
import '../../services/history_control.dart';
import '../../services/sync_service.dart';
import '../../services/hls_proxy_server.dart';
import '../../services/subtitle_parser.dart';
import '../../services/translate_service.dart';
import '../../services/video_audio_service.dart';
import '../../state/app_overlays.dart';
import '../../widgets/network_image_box.dart';
import '../detail/detail_shared.dart';
import '../loading/from_url_screen.dart';
import 'subtitle_settings_dialog.dart';
import 'video_info_shared.dart';
import 'video_player_widget.dart';

enum FilmServerMode { server, local }

const String vortexBridgeBaseUrl = 'https://vortexbridge.pirles.my.id';

/// Resolves `'Auto'` to a concrete single variant name when available so mpv/FFmpeg
/// does not probe every variant playlist and its initial segments concurrently.
String resolveEffectiveFilmResolution(FilmDetailStream data, String selectedRes) {
  if (selectedRes == 'Auto' &&
      data.variants.isNotEmpty &&
      data.variants.first.name.isNotEmpty) {
    return data.variants.first.name;
  }
  return selectedRes;
}

String buildVortexBridgeStreamUrl(FilmDetailStream data, String resolution) {
  final qp = <String, String>{
    'url': data.streamingLink,
    'res': resolution,
    if (data.redeemUrl != null && data.redeemUrl!.isNotEmpty)
      'redeemUrl': data.redeemUrl!,
    if (data.claim != null && data.claim!.isNotEmpty) 'claim': data.claim!,
    if (data.renewalToken.isNotEmpty) 'renewalToken': data.renewalToken,
    if (data.progressToken != null && data.progressToken!.isNotEmpty)
      'progressToken': data.progressToken!,
    if (data.claimExpiresAt > 0) 'claimExpiresAt': data.claimExpiresAt.toString(),
    if (data.expiresTokenAt > 0) 'expiresTokenAt': data.expiresTokenAt.toString(),
    if (data.didCookie != null && data.didCookie!.isNotEmpty) 'didCookie': data.didCookie!,
    if (data.authCookie != null && data.authCookie!.isNotEmpty) 'authCookie': data.authCookie!,
  };
  return Uri.https('vortexbridge.pirles.my.id', '/api/proxy-playlist/stream.m3u8', qp)
      .toString();
}

String buildVortexBridgeDownloadUrl(FilmDetailStream data) {
  final fullTitle = data.episode != null
      ? '${data.title} Season ${data.season} Episode ${data.episode}'
      : data.title;
  final payload = <String, dynamic>{
    'title': fullTitle,
    'streamingLink': data.streamingLink,
    if (data.subtitleLink != null) 'subtitleLink': data.subtitleLink,
    if (data.claim != null) 'claim': data.claim,
    if (data.redeemUrl != null) 'redeemUrl': data.redeemUrl,
    'renewalToken': data.renewalToken,
    if (data.progressToken != null && data.progressToken!.isNotEmpty)
      'progressToken': data.progressToken,
    'claimExpiresAt': data.claimExpiresAt,
    'expiresTokenAt': data.expiresTokenAt,
    if (data.didCookie != null) 'didCookie': data.didCookie,
    if (data.authCookie != null && data.authCookie!.isNotEmpty) 'authCookie': data.authCookie,
  };
  final bytes = utf8.encode(jsonEncode(payload));
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '$vortexBridgeBaseUrl/?data=$hex';
}

class VideoFilmScreen extends StatefulWidget {
  final FilmDetailStream data;
  final String link;
  final HistoryAdditionalData? historyData;

  const VideoFilmScreen({
    super.key,
    required this.data,
    required this.link,
    this.historyData,
  });

  @override
  State<VideoFilmScreen> createState() => _VideoFilmScreenState();
}

class _VideoFilmScreenState extends State<VideoFilmScreen> {
  final GlobalKey _playerKey = GlobalKey();
  final HlsProxyServer _proxy = HlsProxyServer();
  FilmServerMode? _serverMode;
  bool _proxyReady = false;
  String _selectedRes = 'Auto';
  bool _isFullscreen = false;
  bool _isMiniPlayer = false;
  VideoPlaybackInfo? _playbackInfo;

  List<SubtitleItem> _subtitles = [];
  List<SubtitleItem>? _translatedSubtitles;
  List<SubtitleItem>? _localSubtitles;
  String? _localSubName;
  final Map<String, List<SubtitleItem>> _serverSubCache = {};
  String? _activeTrackId;
  String? _lastServerTrackId;
  bool _showSubtitles = true;
  bool _useTranslatedSub = false;
  bool _translating = false;
  bool _needsIndonesianTranslation = false;
  SubtitleSettings _subtitleSettings = SubtitleSettings.loadSync();

  String get _effectiveRes => resolveEffectiveFilmResolution(widget.data, _selectedRes);

  String get _localProxyUrl {
    return 'http://127.0.0.1:${HlsProxyServer.port}/manifest'
        '?url=${Uri.encodeComponent(widget.data.streamingLink)}'
        '&res=${Uri.encodeComponent(_effectiveRes)}';
  }

  String get _activeStreamUrl {
    if (_serverMode == FilmServerMode.server) {
      return buildVortexBridgeStreamUrl(widget.data, _effectiveRes);
    }
    return _localProxyUrl;
  }

  @override
  void initState() {
    super.initState();
    final savedRes = widget.historyData?.resolution;
    if (savedRes != null &&
        (savedRes == 'Auto' || widget.data.variants.any((v) => v.name == savedRes))) {
      _selectedRes = savedRes;
    }
    _probeServerMode();
    _loadSubtitles();
  }

  Future<void> _probeServerMode() async {
    bool serverHealthy = false;
    try {
      final res = await http
          .get(Uri.parse('$vortexBridgeBaseUrl/health'))
          .timeout(const Duration(seconds: 6));
      serverHealthy = res.statusCode == 200;
    } catch (_) {
      serverHealthy = false;
    }

    if (!mounted) return;
    if (serverHealthy) {
      setState(() => _serverMode = FilmServerMode.server);
    } else {
      setState(() => _serverMode = FilmServerMode.local);
      await _ensureLocalProxyStarted();
    }
  }

  Future<void> _ensureLocalProxyStarted() async {
    _proxy.updateStreamData(widget.data);
    await _proxy.start();
    if (mounted) {
      setState(() => _proxyReady = true);
    }
  }

  Future<void> _switchServerMode(FilmServerMode mode) async {
    if (_serverMode == mode) return;
    setState(() => _serverMode = mode);
    if (mode == FilmServerMode.local) {
      await _ensureLocalProxyStarted();
      DialogManager.showToast('Sumber streaming diubah ke Local Host');
    } else {
      DialogManager.showToast('Sumber streaming diubah ke Server (VortexBridge)');
    }
  }

  Future<void> _loadSubtitles() async {
    final tracks = widget.data.subtitleTracks;
    String? initialUrl = widget.data.subtitleLink;
    String? initialTrackId;

    if (tracks.isNotEmpty) {
      final idIdx = tracks.indexWhere((t) => t.lang.toLowerCase() == 'id');
      final idx = idIdx >= 0 ? idIdx : 0;
      initialUrl = tracks[idx].path;
      initialTrackId = 'server:$idx';
    } else if (initialUrl != null && initialUrl.isNotEmpty) {
      initialTrackId = 'server:default';
    }

    if (initialUrl == null || initialUrl.isEmpty || initialTrackId == null) return;
    await _fetchAndSetServerSubtitle(initialTrackId, initialUrl);
  }

  Future<void> _fetchAndSetServerSubtitle(String trackId, String subUrl) async {
    try {
      List<SubtitleItem> parsed;
      if (_serverSubCache.containsKey(trackId)) {
        parsed = _serverSubCache[trackId]!;
      } else {
        final res = await http.get(
          Uri.parse(subUrl),
          headers: {
            'User-Agent': FilmWebBridgeService.instance.browserUserAgent,
            'Referer': '${FilmScraper.filmBaseUrl}/',
          },
        ).timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) return;

        final text = SubtitleParser.decodeSubtitleBuffer(Uint8List.fromList(res.bodyBytes));
        parsed = SubtitleParser.parseSubtitles(text);
        _serverSubCache[trackId] = parsed;
      }
      if (!mounted) return;
      setState(() {
        _subtitles = parsed;
        _activeTrackId = trackId;
        _lastServerTrackId = trackId;
        _useTranslatedSub = false;
        _translatedSubtitles = null;
        _needsIndonesianTranslation = false;
      });

      if (parsed.isNotEmpty) {
        final sample = parsed.take(15).map((e) => e.text).join('\n');
        final detect = await TranslateService.translate(sample, to: 'id');
        if (!mounted) return;
        if (detect.src != 'id' && detect.src != 'ms') {
          setState(() => _needsIndonesianTranslation = true);
        }
      }
    } catch (_) {}
  }

  Future<void> _pickLocalSubtitle() async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Pilih File Subtitle (.srt, .vtt, .ass)',
        type: FileType.custom,
        allowedExtensions: ['srt', 'vtt', 'ass', 'ssa'],
      );
      final path = picked?.path;
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      final text = SubtitleParser.decodeSubtitleBuffer(bytes);
      final parsed = SubtitleParser.parseSubtitles(text);
      if (!mounted) return;
      if (parsed.isEmpty) {
        DialogManager.showToast('File subtitle kosong atau format tidak dikenali.');
        return;
      }
      final name = picked!.name;
      setState(() {
        _localSubtitles = parsed;
        _localSubName = name;
        _activeTrackId = 'local';
        _useTranslatedSub = false;
        _showSubtitles = true;
      });
      DialogManager.showToast('Subtitle lokal dimuat: $name (${parsed.length} baris)');
    } catch (e) {
      if (mounted) {
        DialogManager.showToast('Gagal memuat subtitle lokal: $e');
      }
    }
  }

  List<SubtitleTrackOption> _buildSubtitleTrackOptions() {
    final opts = <SubtitleTrackOption>[];
    final tracks = widget.data.subtitleTracks;
    if (tracks.isNotEmpty) {
      for (int i = 0; i < tracks.length; i++) {
        opts.add(SubtitleTrackOption(id: 'server:$i', label: 'Server: ${tracks[i].label}'));
      }
    } else if (_subtitles.isNotEmpty) {
      opts.add(const SubtitleTrackOption(id: 'server:default', label: 'Server: Default'));
    }
    if (_translatedSubtitles != null) {
      opts.add(const SubtitleTrackOption(id: 'translated', label: 'Terjemahan Indonesia'));
    }
    if (_localSubtitles != null) {
      opts.add(
        SubtitleTrackOption(
          id: 'local',
          label: 'Lokal: ${_localSubName ?? 'File'}',
        ),
      );
    }
    return opts;
  }

  void _handleTrackChanged(String trackId) {
    if (trackId == 'local' && _localSubtitles != null) {
      setState(() {
        _activeTrackId = 'local';
        _useTranslatedSub = false;
        _showSubtitles = true;
      });
      return;
    }
    if (trackId == 'translated' && _translatedSubtitles != null) {
      setState(() {
        _activeTrackId = 'translated';
        _useTranslatedSub = true;
        _showSubtitles = true;
      });
      return;
    }
    if (trackId.startsWith('server:')) {
      final idxStr = trackId.substring('server:'.length);
      final idx = int.tryParse(idxStr);
      if (idx != null && idx >= 0 && idx < widget.data.subtitleTracks.length) {
        _fetchAndSetServerSubtitle(trackId, widget.data.subtitleTracks[idx].path);
      } else {
        setState(() {
          _activeTrackId = trackId;
          _useTranslatedSub = false;
          _showSubtitles = true;
        });
      }
    }
  }

  Future<void> _translateAllSubtitles() async {
    if (_subtitles.isEmpty || _translating) return;
    if (_translatedSubtitles != null) {
      setState(() {
        _useTranslatedSub = true;
        _activeTrackId = 'translated';
      });
      return;
    }
    setState(() => _translating = true);
    try {
      const separator = '\n|||||\n';
      final List<SubtitleItem> out = [];
      const batchSize = 35;

      for (int i = 0; i < _subtitles.length; i += batchSize) {
        final end = (i + batchSize < _subtitles.length) ? i + batchSize : _subtitles.length;
        final chunk = _subtitles.sublist(i, end);
        final joined = chunk.map((e) => e.text).join(separator);
        final res = await TranslateService.translate(joined, to: 'id');
        final parts = res.text.split(RegExp(r'\s*\|\|\|\|\|\s*'));
        for (int j = 0; j < chunk.length; j++) {
          final translatedText = j < parts.length && parts[j].trim().isNotEmpty
              ? parts[j].trim()
              : chunk[j].text;
          out.add(
            SubtitleItem(
              startTime: chunk[j].startTime,
              endTime: chunk[j].endTime,
              text: translatedText,
            ),
          );
        }
      }

      if (!mounted) return;
      setState(() {
        _translatedSubtitles = out;
        _useTranslatedSub = true;
        _activeTrackId = 'translated';
        _translating = false;
      });
      DialogManager.showToast('Subtitle berhasil diterjemahkan ke Bahasa Indonesia');
    } catch (e) {
      if (!mounted) return;
      setState(() => _translating = false);
      DialogManager.showToast('Gagal menerjemahkan subtitle: $e');
    }
  }

  Future<void> _downloadFilm() async {
    final url = buildVortexBridgeDownloadUrl(widget.data);
    try {
      final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok) {
        DialogManager.alert('Error', 'Tidak dapat membuka tautan download di browser.');
      }
    } catch (e) {
      DialogManager.alert('Error', 'Gagal membuka halaman download:\n$e');
    }
  }

  @override
  void dispose() {
    _proxy.stop();
    unawaited(SyncService.instance.onPlaybackExit());
    super.dispose();
  }

  void _saveProgress(double seconds) {
    HistoryControl.setHistory(
      targetData: widget.data,
      link: widget.link,
      skipUpdateDate: true,
      isMovie: true,
      additionalData: HistoryAdditionalData(
        lastDuration: seconds,
        resolution: _selectedRes,
      ),
    );
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _formatBitrate(int bw) {
    if (bw <= 0) return '';
    if (bw >= 1000000) {
      return '${(bw / 1000000).toStringAsFixed(2)} Mbps';
    }
    return '${(bw / 1000).round()} kbps';
  }

  void _openEpisode(String url, String title) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: title,
          type: 'film',
          openedFromFilmDetail: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final theme = Theme.of(context);
    final resolutionOptions = ['Auto', ...d.variants.map((v) => v.name)];
    final List<SubtitleItem> activeSubs;
    if (_activeTrackId == 'local' && _localSubtitles != null) {
      activeSubs = _localSubtitles!;
    } else if (_useTranslatedSub && _translatedSubtitles != null) {
      activeSubs = _translatedSubtitles!;
    } else {
      activeSubs = _subtitles;
    }
    final trackOptions = _buildSubtitleTrackOptions();
    final streamReady =
        _serverMode == FilmServerMode.server ||
        (_serverMode == FilmServerMode.local && _proxyReady);
    final streamModeLabel = _serverMode == FilmServerMode.server
        ? 'VortexBridge'
        : (_serverMode == FilmServerMode.local ? 'Local Host' : null);

    final playerWidget = streamReady
        ? VideoPlayerWidget(
            key: _playerKey,
            url: _activeStreamUrl,
            headers: {
              'Origin': FilmScraper.filmBaseUrl,
              'Referer': '${FilmScraper.filmBaseUrl}/',
              'Accept': '*/*',
            },
            title: d.episode != null
                ? '${d.title} (S${d.season} E${d.episode})'
                : d.title,
            qualityLabel: _effectiveRes,
            streamModeLabel: streamModeLabel,
            initialPositionSeconds: widget.historyData?.lastDuration,
            subtitles: activeSubs,
            showSubtitles: _showSubtitles,
            onShowSubtitlesChanged: (v) => setState(() => _showSubtitles = v),
            subtitleSettings: _subtitleSettings,
            onSubtitleSettingsChanged: (s) => setState(() => _subtitleSettings = s),
            subtitleTracks: trackOptions,
            activeSubtitleTrackId: _activeTrackId,
            onSubtitleTrackChanged: _handleTrackChanged,
            onPickLocalSubtitle: _pickLocalSubtitle,
            onProgressSeconds: _saveProgress,
            onPlaybackInfoChanged: (pb) {
              if (mounted) setState(() => _playbackInfo = pb);
            },
            onFullscreenChanged: (fs) => setState(() => _isFullscreen = fs),
            onMiniPlayerChanged: (mp) => setState(() => _isMiniPlayer = mp),
            onNextEpisode: d.next != null
                ? () => _openEpisode(d.next!, 'Episode Selanjutnya')
                : null,
            onPreviousEpisode: d.prev != null
                ? () => _openEpisode(d.prev!, 'Episode Sebelumnya')
                : null,
            audioProfilePrefKey: 'filmAudioPreset',
            defaultAudioMode: AudioEnhancementMode.filmDialogue,
          )
        : Container(
            color: Colors.black,
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 12),
                  Text(
                    'Menyiapkan server streaming...',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          );

    if (_isFullscreen || _isMiniPlayer) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(child: playerWidget),
      );
    }

    final playerArea = AspectRatio(
      aspectRatio: 16 / 9,
      child: playerWidget,
    );

    final info = _playbackInfo;
    final matchedVariant = d.variants.cast<HlsVariant?>().firstWhere(
          (v) => v?.name == _effectiveRes,
          orElse: () => null,
        );
    final resDetails = [
      _effectiveRes,
      if (matchedVariant != null &&
          matchedVariant.resolution.isNotEmpty &&
          matchedVariant.resolution != 'Unknown')
        matchedVariant.resolution,
      if (matchedVariant != null && matchedVariant.bw > 0)
        _formatBitrate(matchedVariant.bw),
    ].join(' • ');
    final subStatus = activeSubs.isEmpty
        ? 'Tidak tersedia'
        : '${activeSubs.length} baris (${_showSubtitles ? 'ON' : 'OFF'}${_activeTrackId == 'local' ? ', Lokal: ${_localSubName ?? 'File'}' : (_useTranslatedSub ? ', Terjemahan ID' : ', Asli')}${_subtitleSettings.delaySeconds != 0 ? ', delay ${_subtitleSettings.delaySeconds > 0 ? '+' : ''}${_subtitleSettings.delaySeconds.toStringAsFixed(1)}d' : ''})';

    return Scaffold(
      appBar: AppBar(
        title: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Download Video / Subtitle via VortexBridge',
            icon: const Icon(Icons.download_rounded),
            onPressed: _downloadFilm,
          ),
          DetailCopyLinkButton(url: widget.link),
          DetailOpenInBrowserButton(url: widget.link),
        ],
      ),
      body: ListView(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: Colors.black,
                    constraints: BoxConstraints(
                      maxHeight: (MediaQuery.sizeOf(context).height - 210).clamp(300.0, 680.0),
                    ),
                    child: Center(child: playerArea),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.episode != null
                              ? '${d.title} - Season ${d.season} Episode ${d.episode}'
                              : d.title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'Resolusi:',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            DropdownButton<String>(
                              value: _selectedRes,
                              items: resolutionOptions
                                  .toSet()
                                  .map(
                                    (r) => DropdownMenuItem(
                                      value: r,
                                      child: Text(r),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val == null) return;
                                setState(() => _selectedRes = val);
                                HistoryControl.setHistory(
                                  targetData: widget.data,
                                  link: widget.link,
                                  skipUpdateDate: true,
                                  isMovie: true,
                                  additionalData: HistoryAdditionalData(resolution: val),
                                );
                                DialogManager.showToast('Resolusi diubah ke $val');
                              },
                            ),
                            if (activeSubs.isNotEmpty) ...[
                              FilterChip(
                                label: Text(_showSubtitles ? 'Subtitle ON' : 'Subtitle OFF'),
                                selected: _showSubtitles,
                                onSelected: (v) => setState(() => _showSubtitles = v),
                              ),
                              if (trackOptions.length > 1)
                                DropdownButton<String>(
                                  value: trackOptions.any((t) => t.id == _activeTrackId)
                                      ? _activeTrackId
                                      : trackOptions.first.id,
                                  items: trackOptions
                                      .map(
                                        (t) => DropdownMenuItem(
                                          value: t.id,
                                          child: Text(t.label),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (val) {
                                    if (val != null) _handleTrackChanged(val);
                                  },
                                ),
                              if (_needsIndonesianTranslation && _activeTrackId != 'local')
                                FilledButton.tonalIcon(
                                  onPressed: _translating
                                      ? null
                                      : () {
                                          if (_useTranslatedSub) {
                                            setState(() {
                                              _useTranslatedSub = false;
                                              _activeTrackId = _lastServerTrackId ?? 'server:default';
                                            });
                                          } else {
                                            _translateAllSubtitles();
                                          }
                                        },
                                  icon: _translating
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Icon(Icons.translate),
                                  label: Text(
                                    _useTranslatedSub
                                        ? 'Gunakan Subtitle Asli'
                                        : 'Terjemahkan ke ID',
                                  ),
                                ),
                            ],
                            OutlinedButton.icon(
                              onPressed: _pickLocalSubtitle,
                              icon: const Icon(Icons.folder_open_outlined, size: 18),
                              label: const Text('Muat Subtitle Lokal'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                showSubtitleSettingsDialog(
                                  context,
                                  showSubtitles: _showSubtitles,
                                  onShowSubtitlesChanged: (v) =>
                                      setState(() => _showSubtitles = v),
                                  initialSettings: _subtitleSettings,
                                  onSettingsChanged: (s) =>
                                      setState(() => _subtitleSettings = s),
                                  tracks: trackOptions,
                                  activeTrackId: _activeTrackId,
                                  onTrackChanged: _handleTrackChanged,
                                  onPickLocalSubtitle: _pickLocalSubtitle,
                                );
                              },
                              icon: const Icon(Icons.tune, size: 18),
                              label: const Text('Atur Subtitle'),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: _downloadFilm,
                              icon: const Icon(Icons.open_in_new, size: 18),
                              label: const Text('Download Video / Subtitle'),
                            ),
                          ],
                        ),
                        if (_serverMode != null) ...[
                          const SizedBox(height: 16),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 10,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'Sumber Server Streaming:',
                                        style: theme.textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      SegmentedButton<FilmServerMode>(
                                        selected: {_serverMode!},
                                        onSelectionChanged: (sel) => _switchServerMode(sel.first),
                                        segments: const [
                                          ButtonSegment(
                                            value: FilmServerMode.server,
                                            label: Text('Server (VortexBridge)'),
                                            icon: Icon(Icons.cloud_outlined, size: 17),
                                          ),
                                          ButtonSegment(
                                            value: FilmServerMode.local,
                                            label: Text('Local Host'),
                                            icon: Icon(Icons.computer_outlined, size: 17),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '• Server: Memproxy permintaan ke VortexBridge (lebih stabil dengan auto-renew token).\n'
                                    '• Local Host: Memproxy langsung di perangkat ini (gunakan bila server sedang penuh/down).',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (d.prev != null || d.next != null) ...[
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              OutlinedButton.icon(
                                onPressed: d.prev != null
                                    ? () => _openEpisode(d.prev!, 'Episode Sebelumnya')
                                    : null,
                                icon: const Icon(Icons.skip_previous),
                                label: const Text('Episode Sebelumnya'),
                              ),
                              FilledButton.icon(
                                onPressed: d.next != null
                                    ? () => _openEpisode(d.next!, 'Episode Selanjutnya')
                                    : null,
                                icon: const Icon(Icons.skip_next),
                                label: const Text('Episode Selanjutnya'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (d.thumbnailUrl.trim().isNotEmpty) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: SizedBox(
                                      width: 84,
                                      height: 122,
                                      child: NetworkImageBox(
                                        url: d.thumbnailUrl,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Informasi Film / Episode',
                                        style: theme.textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          if (d.rating.trim().isNotEmpty)
                                            VideoInfoBadge(
                                              icon: Icons.star_rounded,
                                              text: 'Rating: ${d.rating}',
                                            ),
                                          if (d.quality != null && d.quality!.trim().isNotEmpty)
                                            VideoInfoBadge(
                                              icon: Icons.hd_outlined,
                                              text: d.quality!,
                                            ),
                                          if (d.season != null && d.episode != null)
                                            VideoInfoBadge(
                                              icon: Icons.tv_rounded,
                                              text: 'Season ${d.season} • Ep ${d.episode}',
                                            ),
                                          if (d.releaseDate.trim().isNotEmpty)
                                            VideoInfoBadge(
                                              icon: Icons.event,
                                              text: d.releaseDate,
                                            ),
                                          if (d.country.trim().isNotEmpty)
                                            VideoInfoBadge(
                                              icon: Icons.public,
                                              text: d.country,
                                            ),
                                          if (d.originalLanguage.trim().isNotEmpty)
                                            VideoInfoBadge(
                                              icon: Icons.translate,
                                              text: d.originalLanguage.toUpperCase(),
                                            ),
                                        ],
                                      ),
                                      if (d.director != null && d.director!.trim().isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          'Sutradara: ${d.director}',
                                          style: theme.textTheme.bodyMedium,
                                        ),
                                      ],
                                      if (d.genres.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: d.genres
                                              .map(
                                                (g) => Chip(
                                                  label: Text(g, style: const TextStyle(fontSize: 12)),
                                                  visualDensity: VisualDensity.compact,
                                                  materialTapTargetSize:
                                                      MaterialTapTargetSize.shrinkWrap,
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        VideoStreamInfoCard(
                          sourceUrl: widget.link,
                          items: [
                            ('Resolusi Aktif', resDetails),
                            if (info != null && info.resolutionLabel.isNotEmpty)
                              ('Dimensi Video', info.resolutionLabel),
                            if (info != null && info.duration > Duration.zero)
                              ('Durasi Video', _formatDuration(info.duration)),
                            if (info != null && info.buffer > Duration.zero)
                              ('Buffer', _formatDuration(info.buffer)),
                            if (info != null) ('Upscaler', info.upscalerLabel),
                            if (info != null)
                              ('Audio', '${info.audioLabel} (${info.volume.round()}%)'),
                            (
                              'Server Streaming',
                              _serverMode == FilmServerMode.server
                                  ? 'VortexBridge'
                                  : (_serverMode == FilmServerMode.local
                                      ? 'Local Host'
                                      : 'Menyiapkan...')
                            ),
                            (
                              'Varian HLS',
                              d.variants.isNotEmpty
                                  ? '${d.variants.length} varian'
                                  : 'Standar'
                            ),
                            ('Subtitle', subStatus),
                            if (widget.historyData?.lastDuration != null &&
                                widget.historyData!.lastDuration! > 0)
                              (
                                'Resume Terakhir',
                                formatSecondsClock(widget.historyData!.lastDuration)
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        DetailSynopsisCard(synopsis: d.synopsis),
                        const SizedBox(height: 12),
                        const VideoShortcutsCard(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
