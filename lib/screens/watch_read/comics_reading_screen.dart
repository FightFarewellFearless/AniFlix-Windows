import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../models/comics.dart';
import '../../models/history.dart';
import '../../scrapers/comics1_scraper.dart';
import '../../scrapers/comics2_scraper.dart';
import '../../scrapers/komiku_scraper.dart';
import '../../services/device_user_agent.dart';
import '../../services/download_service.dart';
import '../../services/history_control.dart';
import '../../services/window_fullscreen_helper.dart';
import '../../state/app_overlays.dart';
import '../loading/from_url_screen.dart';
import 'cbz_reader_screen.dart';

class ComicsReadingScreen extends StatefulWidget {
  final ComicsReading data;
  final String link;
  final HistoryAdditionalData? historyData;

  const ComicsReadingScreen({
    super.key,
    required this.data,
    required this.link,
    this.historyData,
  });

  @override
  State<ComicsReadingScreen> createState() => _ComicsReadingScreenState();
}

class _ComicsReadingScreenState extends State<ComicsReadingScreen> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  final Map<int, int> _retryTokens = {};

  bool _showOverlay = true;
  bool _isFullscreen = false;
  bool _fitFullWidth = false;
  bool _autoScrolling = false;
  double _autoScrollSpeed = 1.5;
  double _scrollProgress = 0.0;
  bool _savingCbz = false;

  Timer? _autoScrollTimer;
  Timer? _saveDebounceTimer;
  int? _lastSavedPage;
  bool _restored = false;

  Map<String, String> get _headers {
    if (widget.link.contains(Comics1Scraper.alias)) {
      return {'User-Agent': deviceUserAgent, 'Referer': '${Comics1Scraper.baseUrl}/'};
    }
    if (widget.link.contains(Comics2Scraper.alias)) {
      return {'User-Agent': deviceUserAgent, 'Referer': '${Comics2Scraper.baseUrl}/'};
    }
    if (widget.link.contains(KomikuScraper.alias)) {
      return {'User-Agent': deviceUserAgent, 'Referer': '${KomikuScraper.baseUrl}/'};
    }
    return {'User-Agent': deviceUserAgent};
  }

  @override
  void initState() {
    super.initState();
    _lastSavedPage = widget.historyData?.lastDuration?.round();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScroll();
    });
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _saveDebounceTimer?.cancel();
    _saveProgress();
    if (_isFullscreen) {
      WindowFullscreenHelper.setFullScreen(false);
    }
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final pct = maxExtent > 0 ? (_scrollController.offset / maxExtent).clamp(0.0, 1.0) : 0.0;
    if ((pct - _scrollProgress).abs() >= 0.01 && mounted) {
      setState(() => _scrollProgress = pct);
    }
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(const Duration(milliseconds: 1200), _saveProgress);
  }

  void _restoreScroll() {
    if (_restored) return;
    _restored = true;
    final last = widget.historyData?.lastDuration;
    if (last == null || last <= 0 || widget.data.comicImages.isEmpty) return;

    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (!mounted || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 0) return;
      final maxIdx = (widget.data.comicImages.length - 1).clamp(1, 10000);
      final target = (last / maxIdx).clamp(0.0, 1.0) * maxExtent;
      _scrollController.jumpTo(target);
    });
  }

  void _saveProgress() {
    if (!_scrollController.hasClients || widget.data.comicImages.isEmpty) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final fraction = maxExtent > 0 ? (_scrollController.offset / maxExtent).clamp(0.0, 1.0) : 0.0;
    final pageIndex = (fraction * (widget.data.comicImages.length - 1)).round();
    if (pageIndex == _lastSavedPage) return;
    _lastSavedPage = pageIndex;
    HistoryControl.setHistory(
      targetData: widget.data,
      link: widget.link,
      skipUpdateDate: true,
      isMovie: false,
      isComics: true,
      additionalData: HistoryAdditionalData(lastDuration: pageIndex.toDouble()),
    );
  }

  void _toggleAutoScroll() {
    _autoScrollTimer?.cancel();
    if (_autoScrolling) {
      setState(() => _autoScrolling = false);
      return;
    }
    setState(() => _autoScrolling = true);
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 30), (_) {
      if (!_scrollController.hasClients || !mounted) return;
      final next = _scrollController.offset + (1.8 * _autoScrollSpeed);
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (next >= maxExtent) {
        _scrollController.jumpTo(maxExtent);
        _autoScrollTimer?.cancel();
        setState(() => _autoScrolling = false);
      } else {
        _scrollController.jumpTo(next);
      }
    });
  }

  Future<void> _setFullscreen(bool value) async {
    setState(() => _isFullscreen = value);
    await WindowFullscreenHelper.setFullScreen(value);
  }

  Future<void> _saveChapterAsCbz() async {
    if (_savingCbz || widget.data.comicImages.isEmpty) return;
    setState(() => _savingCbz = true);
    DialogManager.showToast('Mengunduh halaman untuk file CBZ...');

    try {
      final archive = Archive();
      final images = widget.data.comicImages;
      for (int i = 0; i < images.length; i++) {
        final url = images[i];
        final res = await http.get(Uri.parse(url), headers: _headers).timeout(
              const Duration(seconds: 30),
            );
        if (res.statusCode == 200) {
          final ext = _guessExt(url, res.headers['content-type']);
          final name = '${(i + 1).toString().padLeft(4, '0')}$ext';
          archive.addFile(ArchiveFile(name, res.bodyBytes.length, res.bodyBytes));
        }
      }

      if (archive.isEmpty) {
        throw Exception('Tidak ada gambar yang berhasil diunduh.');
      }

      final zipBytes = ZipEncoder().encode(archive);
      final downloadsDir = await DownloadService.instance.getDownloadsFolder();
      final rawName = '${widget.data.title} - ${widget.data.chapter}'
          .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
          .trim();
      var outPath = p.join(downloadsDir.path, '$rawName.cbz');
      int counter = 1;
      while (await File(outPath).exists()) {
        outPath = p.join(downloadsDir.path, '$rawName ($counter).cbz');
        counter++;
      }

      await File(outPath).writeAsBytes(zipBytes, flush: true);
      if (!mounted) return;
      await DialogManager.alert(
        'CBZ Tersimpan',
        'Disimpan ke:\n$outPath',
        [
          const AppDialogButton(text: 'Tutup'),
          AppDialogButton(
            text: 'Buka Sekarang',
            onPress: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CbzReaderScreen(filePath: outPath),
                ),
              );
            },
          ),
        ],
      );
    } catch (e) {
      DialogManager.showToast('Gagal menyimpan CBZ: $e');
    } finally {
      if (mounted) setState(() => _savingCbz = false);
    }
  }

  String _guessExt(String url, String? contentType) {
    final lower = url.toLowerCase();
    if (lower.contains('.png') || (contentType?.contains('png') ?? false)) return '.png';
    if (lower.contains('.webp') || (contentType?.contains('webp') ?? false)) return '.webp';
    return '.jpg';
  }

  void _openChapter(String url, String label) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: '${widget.data.title} - $label',
          type: 'comics',
        ),
      ),
    );
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _toggleAutoScroll();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _setFullscreen(!_isFullscreen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      _setFullscreen(false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && _scrollController.hasClients) {
      _scrollController.animateTo(
        (_scrollController.offset + 220)
            .clamp(0.0, _scrollController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _scrollController.hasClients) {
      _scrollController.animateTo(
        (_scrollController.offset - 220).clamp(0.0, double.infinity),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final currentPageEst = d.comicImages.isEmpty
        ? 0
        : (_scrollProgress * (d.comicImages.length - 1)).round() + 1;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: _showOverlay
            ? AppBar(
                title: Text(
                  '${d.title} - ${d.chapter}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  IconButton(
                    tooltip: _fitFullWidth ? 'Lebar Nyaman (860px)' : 'Penuhi Lebar Layar',
                    icon: Icon(_fitFullWidth ? Icons.fit_screen : Icons.width_full_outlined),
                    onPressed: () => setState(() => _fitFullWidth = !_fitFullWidth),
                  ),
                  IconButton(
                    tooltip: 'Simpan sebagai .CBZ',
                    icon: _savingCbz
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded),
                    onPressed: _savingCbz ? null : _saveChapterAsCbz,
                  ),
                  IconButton(
                    tooltip: _isFullscreen ? 'Keluar Fullscreen (F)' : 'Fullscreen (F)',
                    icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
                    onPressed: () => _setFullscreen(!_isFullscreen),
                  ),
                ],
              )
            : null,
        body: Stack(
          children: [
            GestureDetector(
              onTap: () {
                _focusNode.requestFocus();
                setState(() => _showOverlay = !_showOverlay);
              },
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                child: ListView.builder(
                  controller: _scrollController,
                  itemCount: d.comicImages.length + 1,
                  itemBuilder: (context, index) {
                    if (index == d.comicImages.length) {
                      return Container(
                        color: Theme.of(context).colorScheme.surface,
                        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
                        child: Center(
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: d.prevChapter != null
                                    ? () => _openChapter(d.prevChapter!, 'Chapter Sebelumnya')
                                    : null,
                                icon: const Icon(Icons.skip_previous),
                                label: const Text('Chapter Sebelumnya'),
                              ),
                              FilledButton.icon(
                                onPressed: d.nextChapter != null
                                    ? () => _openChapter(d.nextChapter!, 'Chapter Selanjutnya')
                                    : null,
                                icon: const Icon(Icons.skip_next),
                                label: const Text('Chapter Selanjutnya'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final imgUrl = d.comicImages[index];
                    final retryToken = _retryTokens[index] ?? 0;

                    return Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: _fitFullWidth ? double.infinity : 860,
                        ),
                        child: Image.network(
                          retryToken == 0 ? imgUrl : '$imgUrl${imgUrl.contains('?') ? '&' : '?'}r=$retryToken',
                          key: ValueKey('comic_img_${index}_$retryToken'),
                          fit: BoxFit.fitWidth,
                          width: double.infinity,
                          headers: _headers,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return SizedBox(
                              height: 360,
                              child: Center(
                                child: CircularProgressIndicator(
                                  value: progress.expectedTotalBytes != null
                                      ? progress.cumulativeBytesLoaded /
                                          progress.expectedTotalBytes!
                                      : null,
                                ),
                              ),
                            );
                          },
                          errorBuilder: (context, _, _) {
                            return Container(
                              height: 220,
                              color: Colors.grey.shade900,
                              alignment: Alignment.center,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'Gagal memuat halaman ini',
                                    style: TextStyle(color: Colors.white70),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    onPressed: () {
                                      setState(() {
                                        _retryTokens[index] = retryToken + 1;
                                      });
                                    },
                                    icon: const Icon(Icons.refresh),
                                    label: const Text('Muat Ulang'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (_showOverlay)
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Card(
                      elevation: 6,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Chapter Sebelumnya',
                              onPressed: d.prevChapter != null
                                  ? () => _openChapter(d.prevChapter!, 'Chapter Sebelumnya')
                                  : null,
                              icon: const Icon(Icons.skip_previous),
                            ),
                            IconButton(
                              tooltip: _autoScrolling ? 'Hentikan Auto Scroll (Space)' : 'Auto Scroll (Space)',
                              onPressed: _toggleAutoScroll,
                              icon: Icon(_autoScrolling ? Icons.pause_circle : Icons.play_circle),
                            ),
                            DropdownButton<double>(
                              value: _autoScrollSpeed,
                              underline: const SizedBox.shrink(),
                              items: const [0.5, 1.0, 1.5, 2.0, 3.0, 5.0, 8.0]
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text('${s}x', style: const TextStyle(fontSize: 12)),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _autoScrollSpeed = v);
                              },
                            ),
                            Expanded(
                              child: Slider(
                                value: _scrollProgress.clamp(0.0, 1.0),
                                onChanged: (val) {
                                  if (!_scrollController.hasClients) return;
                                  final target =
                                      val * _scrollController.position.maxScrollExtent;
                                  _scrollController.jumpTo(target);
                                },
                              ),
                            ),
                            Text(
                              'Hal ~$currentPageEst/${d.comicImages.length}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            IconButton(
                              tooltip: 'Chapter Selanjutnya',
                              onPressed: d.nextChapter != null
                                  ? () => _openChapter(d.nextChapter!, 'Chapter Selanjutnya')
                                  : null,
                              icon: const Icon(Icons.skip_next),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
