import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/anime.dart';
import '../../models/film.dart';
import '../../models/history.dart';
import '../../models/watch_later.dart';
import '../../scrapers/anime_movie_scraper.dart';
import '../../scrapers/anime_series_scraper.dart';
import '../../scrapers/comics1_scraper.dart';
import '../../scrapers/comics2_scraper.dart';
import '../../scrapers/comics_v2_scraper.dart';
import '../../scrapers/film_scraper.dart';
import '../../scrapers/komiku_scraper.dart';
import '../../scrapers/novel_scraper.dart';
import '../../services/database_manager.dart';
import '../../services/domain_changer.dart';
import '../../services/history_control.dart';
import '../../services/watch_later_control.dart';
import '../../state/app_overlays.dart';
import '../detail/ani_detail_screen.dart';
import '../detail/comics_detail_screen.dart';
import '../detail/film_detail_screen.dart';
import '../detail/movie_detail_screen.dart';
import '../detail/novel_detail_screen.dart';
import '../watch_read/comics_reading_screen.dart';
import '../watch_read/novel_reading_screen.dart';
import '../watch_read/video_film_screen.dart';
import '../watch_read/video_screen.dart';

class FromUrlScreen extends StatefulWidget {
  final String link;
  final String title;
  final String? type; // 'comics' | 'anime' | 'movie' | 'film' | 'novel'
  final HistoryAdditionalData? historyData;
  final bool openedFromFilmDetail;

  const FromUrlScreen({
    super.key,
    required this.link,
    required this.title,
    this.type,
    this.historyData,
    this.openedFromFilmDetail = false,
  });

  @override
  State<FromUrlScreen> createState() => _FromUrlScreenState();
}

class _FromUrlScreenState extends State<FromUrlScreen> {
  bool _cancelled = false;
  int? _waitTime;
  int? _totalWaitTime;
  String _quoteText = '';
  String _tipText = '';

  @override
  void initState() {
    super.initState();
    _loadTextsAndRun();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _loadTextsAndRun() async {
    await _loadTipsAndQuotes();
    if (!mounted) return;
    await _resolveAndNavigate();
  }

  Future<void> _loadTipsAndQuotes() async {
    final rng = Random();
    try {
      final tipsRaw = await rootBundle.loadString('assets/loadingTips.json');
      final tips = jsonDecode(tipsRaw) as List<dynamic>;
      if (tips.isNotEmpty) {
        final chosen = tips[rng.nextInt(tips.length)];
        _tipText = chosen.toString();
      }
    } catch (_) {}

    try {
      final quotesRaw = await rootBundle.loadString('assets/runningText.json');
      final quotes = jsonDecode(quotesRaw) as List<dynamic>;
      if (quotes.isNotEmpty) {
        final chosen = quotes[rng.nextInt(quotes.length)];
        if (chosen is Map) {
          final q = chosen['quote'] ?? chosen['text'] ?? '';
          final by = chosen['by'] ?? chosen['author'] ?? '';
          _quoteText = by.toString().isNotEmpty ? '"$q" — $by' : q.toString();
        } else {
          _quoteText = chosen.toString();
        }
      }
    } catch (_) {}

    if (mounted) setState(() {});
  }

  Future<void> _removeWatchLaterIfMatch(
    String cleanTitle, {
    bool? isComics,
    bool? isMovie,
    bool? isNovel,
  }) async {
    try {
      final raw = (await DatabaseManager.instance.get('watchLater')) ?? '[]';
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final idx = list.indexWhere((w) {
        final sameTitle = w.title.trim().toLowerCase() == cleanTitle.trim().toLowerCase();
        if (!sameTitle) return false;
        if (isComics == true) return w.isComics == true;
        if (isNovel == true) return w.isNovel == true;
        if (isMovie == true) return w.isMovie == true;
        return w.isComics != true && w.isMovie != true && w.isNovel != true;
      });
      if (idx >= 0) {
        await WatchLaterControl.deleteAt(idx);
      }
    } catch (_) {}
  }

  String? _inferType(String url) {
    if (widget.type != null && widget.type!.isNotEmpty) return widget.type;
    final detected = DomainChanger.determineType(url);
    return switch (detected) {
      MediaSiteType.komiku || MediaSiteType.comics1 || MediaSiteType.comics2 => 'comics',
      MediaSiteType.anime => 'anime',
      MediaSiteType.movie => 'movie',
      MediaSiteType.film => 'film',
      MediaSiteType.novel => 'novel',
      null => null,
    };
  }

  String _cleanTitleForHistory(String raw, String keyword) {
    final idx = raw.toLowerCase().lastIndexOf(keyword);
    return (idx >= 0 ? raw.substring(0, idx) : raw).trim();
  }

  Future<void> _resolveAndNavigate() async {
    String url = widget.link.trim();
    if (url.contains('nanimex') || url.contains('tv12.idlix')) {
      await DialogManager.alert(
        'Domain Tidak Didukung',
        'Sumber URL lama ini sudah tidak didukung lagi.',
      );
      if (mounted) Navigator.of(context).pop();
      return;
    }

    try {
      url = DomainChanger.generateUrlWithLatestDomain(url);
    } catch (_) {}

    final type = _inferType(url);
    try {
      if (type == 'comics') {
        await _handleComics(url);
      } else if (type == 'movie') {
        await _handleMovie(url);
      } else if (type == 'film') {
        await _handleFilm(url);
      } else if (type == 'novel') {
        await _handleNovel(url);
      } else {
        await _handleAnime(url);
      }
    } catch (e) {
      if (_cancelled || !mounted) return;
      await DialogManager.alert(
        'Gagal Memuat',
        'Tidak dapat membuka "${widget.title}":\n$e',
      );
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _handleAnime(String url) async {
    final result = await AnimeAPI.fromUrl(url);
    if (_cancelled || !mounted) return;
    if (result == null) {
      throw Exception('Data anime tidak ditemukan.');
    }
    if (result is AniDetail) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => AniDetailScreen(data: result, link: url),
        ),
      );
    } else if (result is AniStreaming) {
      await _removeWatchLaterIfMatch(_cleanTitleForHistory(result.title, 'episode'));
      await HistoryControl.setHistory(
        targetData: result,
        link: url,
        additionalData: widget.historyData,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => VideoScreen(
            data: result,
            link: url,
            historyData: widget.historyData,
            isMovie: false,
          ),
        ),
      );
    }
  }

  Future<void> _handleMovie(String url) async {
    final isDetail = url.contains('/anime/');
    if (isDetail) {
      final detail = await AnimeMovieScraper.getMovieDetail(url);
      if (_cancelled || !mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => MovieDetailScreen(data: detail, link: url),
        ),
      );
    } else {
      final stream = await AnimeMovieScraper.getStreamingDetail(url);
      if (_cancelled || !mounted) return;
      await _removeWatchLaterIfMatch(
        _cleanTitleForHistory(stream.title, 'episode'),
        isMovie: true,
      );
      await HistoryControl.setHistory(
        targetData: stream,
        link: url,
        additionalData: widget.historyData,
        isMovie: true,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => VideoScreen(
            data: stream,
            link: url,
            historyData: widget.historyData,
            isMovie: true,
          ),
        ),
      );
    }
  }

  Future<void> _handleFilm(String url) async {
    final details = await FilmScraper.getFilmDetails(
      url,
      onWaitTime: (wait, total) {
        if (!mounted) return;
        setState(() {
          _waitTime = wait;
          _totalWaitTime = total;
        });
      },
      isCancelled: () => _cancelled,
    );
    if (_cancelled || !mounted) return;

    if (details is FilmDetailsDetail) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => FilmDetailScreen(data: details, link: url),
        ),
      );
    } else if (details is FilmDetailStream) {
      if (widget.historyData != null || widget.openedFromFilmDetail) {
        await HistoryControl.setFilmStreamHistory(
          url,
          details,
          historyData: widget.historyData,
        );
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => VideoFilmScreen(
              data: details,
              link: url,
              historyData: widget.historyData,
            ),
          ),
        );
      } else {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => FilmDetailScreen(data: details, link: url),
          ),
        );
      }
    }
  }

  Future<void> _handleComics(String url) async {
    final uri = Uri.parse(url);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    final bool isReading;
    if (url.contains(Comics1Scraper.alias)) {
      isReading = segments.length > 1;
    } else if (url.contains(Comics2Scraper.alias)) {
      isReading = !url.contains('/komik/');
    } else {
      isReading = !url.contains('/manga/');
    }

    if (isReading) {
      final reading = url.contains(KomikuScraper.alias)
          ? await KomikuScraper.getReading(url)
          : await ComicsV2Scraper.getComicsReading(url);
      if (_cancelled || !mounted) return;

      final cleanTitle = reading.releaseDate == null && url.contains(Comics1Scraper.alias)
          ? reading.title
          : _cleanTitleForHistory(reading.title, 'chapter');
      await _removeWatchLaterIfMatch(cleanTitle, isComics: true);
      await HistoryControl.setHistory(
        targetData: reading,
        link: url,
        additionalData: widget.historyData,
        isComics: true,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ComicsReadingScreen(
            data: reading,
            link: url,
            historyData: widget.historyData,
          ),
        ),
      );
    } else {
      final detail = url.contains(KomikuScraper.alias)
          ? await KomikuScraper.getDetailFromUrl(url)
          : await ComicsV2Scraper.getComicsDetailFromUrl(url);
      if (_cancelled || !mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ComicsDetailScreen(data: detail, link: url),
        ),
      );
    }
  }

  Future<void> _handleNovel(String url) async {
    final uri = Uri.parse(url);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final isReading = segments.length > 2 ||
        url.toLowerCase().contains('chapter-') ||
        url.toLowerCase().contains('volume-');

    if (isReading) {
      final reading = await NovelScraper.getReading(url);
      if (_cancelled || !mounted) return;
      await _removeWatchLaterIfMatch(reading.title, isNovel: true);
      await HistoryControl.setHistory(
        targetData: reading,
        link: url,
        additionalData: widget.historyData,
        isNovel: true,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => NovelReadingScreen(
            data: reading,
            link: url,
            historyData: widget.historyData,
          ),
        ),
      );
    } else {
      final detail = await NovelScraper.getDetail(url);
      if (_cancelled || !mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => NovelDetailScreen(data: detail, link: url),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waitingProtection = _waitTime != null && _totalWaitTime != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        leading: IconButton(
          tooltip: 'Batal & Kembali',
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            _cancelled = true;
            Navigator.of(context).pop();
          },
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 48,
                        height: 48,
                        child: CircularProgressIndicator(),
                      ),
                      const SizedBox(height: 20),
                      if (waitingProtection) ...[
                        Text(
                          _waitTime! < _totalWaitTime!
                              ? 'Menunggu Proteksi...'
                              : 'Selesai! Mohon tunggu...',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '$_waitTime / $_totalWaitTime detik',
                          style: theme.textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: _totalWaitTime! > 0
                              ? (_waitTime! / _totalWaitTime!).clamp(0.0, 1.0)
                              : null,
                        ),
                      ] else ...[
                        Text(
                          'Memuat ${widget.title}...',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_quoteText.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            _quoteText,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (_tipText.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _tipText,
                        style: theme.textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
