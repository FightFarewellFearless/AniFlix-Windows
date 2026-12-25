import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../models/anime.dart';
import '../../models/history.dart';
import '../../models/movie.dart';
import '../../scrapers/anime_movie_scraper.dart';
import '../../scrapers/anime_series_scraper.dart';
import '../../services/download_service.dart';
import '../../services/history_control.dart';
import '../../services/sync_service.dart';
import '../../state/app_overlays.dart';
import '../../widgets/download_manager_sheet.dart';
import '../../widgets/network_image_box.dart';
import '../detail/detail_shared.dart';
import '../loading/from_url_screen.dart';
import 'video_info_shared.dart';
import 'video_player_widget.dart';

class VideoScreen extends StatefulWidget {
  final Object data; // AniStreaming or MovieStreamingDetail
  final String link;
  final HistoryAdditionalData? historyData;
  final bool isMovie;

  const VideoScreen({
    super.key,
    required this.data,
    required this.link,
    this.historyData,
    this.isMovie = false,
  });

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  final GlobalKey _playerKey = GlobalKey();
  late String _streamingLink;
  late String _streamingType; // 'raw' | 'embed'
  String? _resolution;
  bool _loadingResolution = false;
  bool _isFullscreen = false;
  bool _isMiniPlayer = false;
  VideoPlaybackInfo? _playbackInfo;
  AniDetail? _animeDetail;
  bool _loadingDetail = false;

  final WebviewController _webviewController = WebviewController();
  bool _webviewReady = false;
  bool _webviewInitializing = false;

  String get _title {
    final d = widget.data;
    if (d is AniStreaming) return d.title;
    if (d is MovieStreamingDetail) return d.title;
    return '';
  }

  List<ResolutionRaw> get _resolutionRaw {
    final d = widget.data;
    if (d is AniStreaming) return d.resolutionRaw;
    if (d is MovieStreamingDetail) return d.resolutionRaw;
    return const [];
  }

  EpisodeNavigationData? get _episodeData {
    final d = widget.data;
    if (d is AniStreaming) return d.episodeData;
    if (d is MovieStreamingDetail) return d.episodeData;
    return null;
  }

  String get _downloadLink {
    final d = widget.data;
    if (d is AniStreaming) return d.downloadLink;
    return '';
  }

  String get _thumbnailUrl {
    final d = widget.data;
    if (d is AniStreaming) return d.thumbnailUrl;
    if (d is MovieStreamingDetail) return d.thumbnailUrl;
    return '';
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

  @override
  void initState() {
    super.initState();
    final d = widget.data;
    if (d is AniStreaming) {
      _streamingLink = d.streamingLink;
      _streamingType = d.streamingType;
      _resolution = d.resolution;
    } else if (d is MovieStreamingDetail) {
      _streamingLink = d.streamingLink;
      _streamingType = d.streamingType;
      _resolution = d.resolution;
    } else {
      _streamingLink = '';
      _streamingType = 'raw';
    }

    if (_streamingType == 'embed' && _streamingLink.isNotEmpty) {
      _loadEmbed(_streamingLink);
    }
    if (d is AniStreaming && d.episodeData.animeDetail.isNotEmpty) {
      _loadAnimeDetail(d.episodeData.animeDetail);
    }
  }

  Future<void> _loadAnimeDetail(String detailUrl) async {
    setState(() => _loadingDetail = true);
    try {
      final res = await AnimeSeriesScraper.fromUrl(detailUrl, detailOnly: true);
      if (!mounted) return;
      setState(() {
        if (res is AniDetail) _animeDetail = res;
        _loadingDetail = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  @override
  void dispose() {
    unawaited(SyncService.instance.onPlaybackExit());
    if (_webviewReady) {
      _webviewController.dispose();
    }
    super.dispose();
  }

  Future<void> _loadEmbed(String url) async {
    if (_webviewInitializing) return;
    _webviewInitializing = true;
    try {
      if (!_webviewReady) {
        await _webviewController.initialize();
        await _webviewController.setCacheDisabled(true);
        await _webviewController.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
        _webviewReady = true;
      }
      await _webviewController.loadUrl(url);
      if (mounted) setState(() {});
    } catch (e) {
      DialogManager.showToast('WebView embed error: $e');
    } finally {
      _webviewInitializing = false;
    }
  }

  Future<void> _changeResolution(ResolutionRaw item) async {
    if (_loadingResolution) return;
    setState(() => _loadingResolution = true);
    try {
      final d = widget.data;
      if (d is AniStreaming) {
        final nextUrl = await AnimeAPI.reqResolution(
          item.dataContent,
          d.reqNonceAction,
          d.reqResolutionWithNonceAction,
        );
        if (nextUrl == null || nextUrl.isEmpty) {
          throw Exception('Sumber resolusi ${item.resolution} tidak tersedia');
        }
        final isDirect = nextUrl.contains('.mp4') ||
            nextUrl.contains('.m3u8') ||
            nextUrl.contains('blogger.com') ||
            nextUrl.contains('googlevideo.com');

        _streamingLink = nextUrl;
        _streamingType = isDirect ? 'raw' : 'embed';
        _resolution = item.resolution;
        await HistoryControl.setHistory(
          targetData: d.copyWith(
            streamingLink: nextUrl,
            streamingType: _streamingType,
            resolution: item.resolution,
          ),
          link: widget.link,
          skipUpdateDate: true,
          additionalData: HistoryAdditionalData(resolution: item.resolution),
        );
      } else if (d is MovieStreamingDetail) {
        final rawUrl = await AnimeMovieScraper.getRawDataIfAvailable(
          item.resolution,
          item.dataContent,
        );
        if (rawUrl != null && rawUrl.isNotEmpty) {
          _streamingLink = rawUrl;
          _streamingType = 'raw';
        } else {
          final decoded = utf8.decode(base64.decode(item.dataContent));
          final iframe =
              html_parser.parse(decoded).querySelector('iframe')?.attributes['src'] ?? '';
          _streamingLink = iframe;
          _streamingType = 'embed';
        }
        _resolution = item.resolution;
        await HistoryControl.setHistory(
          targetData: d.copyWith(
            streamingLink: _streamingLink,
            streamingType: _streamingType,
            resolution: item.resolution,
          ),
          link: widget.link,
          skipUpdateDate: true,
          additionalData: HistoryAdditionalData(resolution: item.resolution),
          isMovie: true,
        );
      }

      if (_streamingType == 'embed' && _streamingLink.isNotEmpty) {
        await _loadEmbed(_streamingLink);
      } else if (_streamingType == 'raw' && _webviewReady) {
        // Unload any previous embed iframe so it stops buffering or running scripts in the background.
        await _webviewController.loadUrl('about:blank');
      }
      if (mounted) setState(() => _loadingResolution = false);
    } catch (e) {
      if (mounted) setState(() => _loadingResolution = false);
      DialogManager.showToast('Gagal mengganti resolusi: $e');
    }
  }

  void _saveProgress(double seconds) {
    HistoryControl.setHistory(
      targetData: widget.data,
      link: widget.link,
      skipUpdateDate: true,
      additionalData: HistoryAdditionalData(
        lastDuration: seconds,
        resolution: _resolution,
      ),
      isMovie: widget.isMovie ? true : null,
    );
  }

  void _openEpisodeUrl(String url, String label) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: label,
          type: widget.isMovie ? 'movie' : 'anime',
        ),
      ),
    );
  }

  Future<void> _downloadVideo() async {
    if (_streamingType == 'raw' && _streamingLink.isNotEmpty) {
      await showStartDownloadDialog(
        context,
        url: _streamingLink,
        title: _title,
        resolution: _resolution ?? '',
        fallbackDownloadPageUrl: _downloadLink.isNotEmpty ? _downloadLink : null,
      );
      return;
    }
    if (_downloadLink.isNotEmpty) {
      await launchUrl(Uri.parse(_downloadLink), mode: LaunchMode.externalApplication);
      return;
    }
    DialogManager.showToast('Gunakan mode stream MP4 (raw) untuk mengunduh langsung.');
  }

  @override
  Widget build(BuildContext context) {
    final epNav = _episodeData;
    final resList = _resolutionRaw;
    final theme = Theme.of(context);
    final info = _playbackInfo;
    final streamModeLabel = _streamingType == 'raw' ? 'Direct' : 'Embed';

    final playerWidget = _streamingType == 'raw'
        ? VideoPlayerWidget(
            key: _playerKey,
            url: _streamingLink,
            title: _title,
            qualityLabel: _resolution,
            streamModeLabel: streamModeLabel,
            initialPositionSeconds: widget.historyData?.lastDuration,
            onProgressSeconds: _saveProgress,
            onPlaybackInfoChanged: (pb) {
              if (mounted) setState(() => _playbackInfo = pb);
            },
            onFullscreenChanged: (fs) => setState(() => _isFullscreen = fs),
            onMiniPlayerChanged: (mp) => setState(() => _isMiniPlayer = mp),
            onNextEpisode: (epNav?.next != null)
                ? () => _openEpisodeUrl(epNav!.next!, 'Episode Selanjutnya')
                : null,
            onPreviousEpisode: (epNav?.previous != null)
                ? () => _openEpisodeUrl(epNav!.previous!, 'Episode Sebelumnya')
                : null,
          )
        : (_webviewReady
            ? Webview(_webviewController)
            : Container(
                color: Colors.black,
                child: const Center(child: CircularProgressIndicator()),
              ));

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

    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_streamingLink.isNotEmpty)
            IconButton(
              tooltip: 'Unduh Video',
              icon: const Icon(Icons.download_rounded),
              onPressed: _downloadVideo,
            ),
          AnimatedBuilder(
            animation: DownloadService.instance,
            builder: (context, _) {
              final active = DownloadService.instance.activeCount;
              return IconButton(
                tooltip: 'Manajer Unduhan',
                icon: Badge(
                  isLabelVisible: active > 0,
                  label: Text('$active'),
                  child: const Icon(Icons.download_for_offline_outlined),
                ),
                onPressed: () => showDownloadManagerDialog(context),
              );
            },
          ),
          DetailCopyLinkButton(url: widget.link),
          DetailOpenInBrowserButton(url: widget.link),
          if (epNav != null && epNav.animeDetail.isNotEmpty)
            TextButton.icon(
              onPressed: () => _openEpisodeUrl(epNav.animeDetail, _title),
              icon: const Icon(Icons.list_alt),
              label: const Text('Detail'),
            ),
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
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_thumbnailUrl.isNotEmpty) ...[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                  width: 72,
                                  height: 102,
                                  child: NetworkImageBox(
                                    url: _thumbnailUrl,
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
                                    _title,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      VideoInfoBadge(
                                        icon: widget.isMovie
                                            ? Icons.movie_outlined
                                            : Icons.tv_rounded,
                                        text: widget.isMovie ? 'Anime Movie' : 'Anime Series',
                                      ),
                                      if (_resolution != null && _resolution!.isNotEmpty)
                                        VideoInfoBadge(
                                          icon: Icons.hd_outlined,
                                          text: _resolution!,
                                        ),
                                      VideoInfoBadge(
                                        icon: _streamingType == 'raw'
                                            ? Icons.play_circle_outline
                                            : Icons.web_outlined,
                                        text: _streamingType == 'raw'
                                            ? 'Direct Stream'
                                            : 'WebView Embed',
                                      ),
                                      if (resList.isNotEmpty)
                                        VideoInfoBadge(
                                          icon: Icons.dns_outlined,
                                          text: '${resList.length} Server',
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (resList.isNotEmpty) ...[
                              const Text(
                                'Resolusi / Server:',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              DropdownButton<ResolutionRaw>(
                                value: resList.firstWhere(
                                  (r) => r.resolution == _resolution,
                                  orElse: () => resList.first,
                                ),
                                items: resList
                                    .map(
                                      (r) => DropdownMenuItem(
                                        value: r,
                                        child: Text(r.resolution),
                                      ),
                                    )
                                    .toList(),
                                onChanged: _loadingResolution
                                    ? null
                                    : (val) {
                                        if (val != null) _changeResolution(val);
                                      },
                              ),
                            ],
                            if (_loadingResolution)
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            Chip(
                              label: Text(
                                _streamingType == 'raw' ? 'Direct Stream' : 'WebView Embed',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (epNav != null) ...[
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              OutlinedButton.icon(
                                onPressed: epNav.previous != null
                                    ? () => _openEpisodeUrl(epNav.previous!, 'Episode Sebelumnya')
                                    : null,
                                icon: const Icon(Icons.skip_previous),
                                label: const Text('Episode Sebelumnya'),
                              ),
                              FilledButton.icon(
                                onPressed: epNav.next != null
                                    ? () => _openEpisodeUrl(epNav.next!, 'Episode Selanjutnya')
                                    : null,
                                icon: const Icon(Icons.skip_next),
                                label: const Text('Episode Selanjutnya'),
                              ),
                              if (_downloadLink.isNotEmpty)
                                OutlinedButton.icon(
                                  onPressed: () => launchUrl(
                                    Uri.parse(_downloadLink),
                                    mode: LaunchMode.externalApplication,
                                  ),
                                  icon: const Icon(Icons.open_in_browser),
                                  label: const Text('Halaman Download'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_streamingType == 'raw' && _streamingLink.isNotEmpty)
                          AnimatedBuilder(
                            animation: DownloadService.instance,
                            builder: (context, _) {
                              final currentTask =
                                  DownloadService.instance.findTaskByUrl(_streamingLink);
                              if (currentTask == null) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: DownloadTaskCard(task: currentTask),
                              );
                            },
                          ),
                        VideoStreamInfoCard(
                          sourceUrl: widget.link,
                          items: [
                            ('Resolusi Aktif', _resolution ?? '-'),
                            if (info != null && info.resolutionLabel.isNotEmpty)
                              ('Dimensi Video', info.resolutionLabel),
                            if (info != null && info.duration > Duration.zero)
                              ('Durasi Video', _formatDuration(info.duration)),
                            if (info != null && info.buffer > Duration.zero)
                              ('Buffer', _formatDuration(info.buffer)),
                            if (info != null) ('Upscaler', info.upscalerLabel),
                            (
                              'Mode Pemutar',
                              _streamingType == 'raw'
                                  ? 'Direct Stream (Native)'
                                  : 'WebView Embed'
                            ),
                            ('Host Stream', extractHostLabel(_streamingLink)),
                            ('Sumber Halaman', extractHostLabel(widget.link)),
                            if (widget.historyData?.lastDuration != null &&
                                widget.historyData!.lastDuration! > 0)
                              (
                                'Resume Terakhir',
                                formatSecondsClock(widget.historyData!.lastDuration)
                              ),
                          ],
                        ),
                        if (_loadingDetail) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                        ] else if (_animeDetail != null) ...[
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.info_outline,
                                        size: 18,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Informasi Anime',
                                          style: theme.textTheme.titleSmall?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      if (epNav != null && epNav.animeDetail.isNotEmpty)
                                        TextButton(
                                          onPressed: () =>
                                              _openEpisodeUrl(epNav.animeDetail, _animeDetail!.title),
                                          child: const Text('Lihat Semua Episode'),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _animeDetail!.title,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (_animeDetail!.alternativeTitle.trim().isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      _animeDetail!.alternativeTitle,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 16,
                                    runSpacing: 6,
                                    children: [
                                      ('Skor', _animeDetail!.rating),
                                      ('Status', _animeDetail!.status),
                                      ('Tipe', _animeDetail!.animeType),
                                      ('Total Episode', _animeDetail!.epsTotal),
                                      ('Durasi', _animeDetail!.minutesPerEp),
                                      ('Studio', _animeDetail!.studio),
                                      ('Produser', _animeDetail!.producer),
                                      ('Tahun Rilis', _animeDetail!.releaseYear),
                                    ]
                                        .where((m) => m.$2.trim().isNotEmpty)
                                        .map(
                                          (m) => RichText(
                                            text: TextSpan(
                                              style: theme.textTheme.bodyMedium,
                                              children: [
                                                TextSpan(
                                                  text: '${m.$1}: ',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    color: theme.colorScheme.onSurfaceVariant,
                                                  ),
                                                ),
                                                TextSpan(text: m.$2),
                                              ],
                                            ),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                  if (_animeDetail!.genres.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: _animeDetail!.genres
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
                                  if (_animeDetail!.synopsis.trim().isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    SelectableText(
                                      _animeDetail!.synopsis.trim(),
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (_streamingType == 'raw') ...[
                          const SizedBox(height: 12),
                          const VideoShortcutsCard(),
                        ],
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
