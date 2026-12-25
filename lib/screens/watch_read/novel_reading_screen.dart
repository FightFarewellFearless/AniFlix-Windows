import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../models/history.dart';
import '../../models/novel.dart';
import '../../services/device_user_agent.dart';
import '../../services/history_control.dart';
import '../../services/sync_service.dart';
import '../../services/window_fullscreen_helper.dart';
import '../loading/from_url_screen.dart';

enum _NovelPaperTheme { system, sepia, dark }

class NovelReadingScreen extends StatefulWidget {
  final NovelReading data;
  final String link;
  final HistoryAdditionalData? historyData;

  const NovelReadingScreen({
    super.key,
    required this.data,
    required this.link,
    this.historyData,
  });

  @override
  State<NovelReadingScreen> createState() => _NovelReadingScreenState();
}

class _NovelReadingScreenState extends State<NovelReadingScreen> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  double _fontSize = 18;
  final double _lineHeight = 1.65;
  _NovelPaperTheme _paperTheme = _NovelPaperTheme.system;
  bool _isFullscreen = false;
  double _progress = 0;

  Timer? _saveDebounceTimer;
  int? _lastSavedPercent;
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _lastSavedPercent = widget.historyData?.lastDuration?.round();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScroll());
  }

  @override
  void dispose() {
    _saveDebounceTimer?.cancel();
    _saveProgress();
    unawaited(SyncService.instance.onPlaybackExit());
    if (_isFullscreen) {
      WindowFullscreenHelper.setFullScreen(false);
    }
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    final p = max > 0 ? (_scrollController.offset / max).clamp(0.0, 1.0) : 0.0;
    if ((p - _progress).abs() >= 0.01 && mounted) {
      setState(() => _progress = p);
    }
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(const Duration(milliseconds: 1200), _saveProgress);
  }

  void _restoreScroll() {
    if (_restored) return;
    _restored = true;
    final last = widget.historyData?.lastDuration;
    if (last == null || last <= 0) return;

    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (!mounted || !_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      if (max <= 0) return;
      final target = (last / 100.0).clamp(0.0, 1.0) * max;
      _scrollController.jumpTo(target);
    });
  }

  void _saveProgress() {
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    final pct = (max > 0 ? (_scrollController.offset / max).clamp(0.0, 1.0) * 100.0 : 0.0).round();
    if (pct == _lastSavedPercent) return;
    _lastSavedPercent = pct;
    HistoryControl.setHistory(
      targetData: widget.data,
      link: widget.link,
      skipUpdateDate: true,
      isMovie: false,
      isComics: false,
      isNovel: true,
      additionalData: HistoryAdditionalData(lastDuration: pct.toDouble()),
    );
  }

  Future<void> _setFullscreen(bool val) async {
    setState(() => _isFullscreen = val);
    await WindowFullscreenHelper.setFullScreen(val);
  }

  void _openChapter(String url, String label) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => FromUrlScreen(
          link: url,
          title: '${widget.data.title} - $label',
          type: 'novel',
        ),
      ),
    );
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      _setFullscreen(!_isFullscreen);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _isFullscreen) {
      _setFullscreen(false);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown && _scrollController.hasClients) {
      _scrollController.animateTo(
        (_scrollController.offset + 180)
            .clamp(0.0, _scrollController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && _scrollController.hasClients) {
      _scrollController.animateTo(
        (_scrollController.offset - 180).clamp(0.0, double.infinity),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<Widget> _buildHtmlContent(Color textColor) {
    final frag = html_parser.parseFragment(widget.data.htmlReading);
    final widgets = <Widget>[];
    final baseStyle = TextStyle(
      color: textColor,
      fontSize: _fontSize,
      height: _lineHeight,
    );

    void collectInline(dom.Node node, TextStyle style, List<InlineSpan> out) {
      if (node is dom.Text) {
        final normalized = node.text.replaceAll(RegExp(r'\s+'), ' ');
        if (normalized.isNotEmpty) {
          out.add(TextSpan(text: normalized, style: style));
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'br') {
        out.add(const TextSpan(text: '\n'));
        return;
      }
      var nextStyle = style;
      if (tag == 'strong' || tag == 'b') {
        nextStyle = style.copyWith(fontWeight: FontWeight.bold);
      } else if (tag == 'em' || tag == 'i') {
        nextStyle = style.copyWith(fontStyle: FontStyle.italic);
      } else if (tag == 'u') {
        nextStyle = style.copyWith(decoration: TextDecoration.underline);
      }
      for (final child in node.nodes) {
        collectInline(child, nextStyle, out);
      }
    }

    void visitBlock(dom.Node node) {
      if (node is dom.Text) {
        final t = node.text.trim();
        if (t.isNotEmpty) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SelectableText(t, style: baseStyle),
            ),
          );
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'script' || tag == 'style') return;

      if (tag == 'img') {
        final src = node.attributes['src'] ?? node.attributes['data-src'] ?? '';
        if (src.isNotEmpty) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Image.network(
                  src,
                  headers: {'User-Agent': deviceUserAgent},
                ),
              ),
            ),
          );
        }
        return;
      }

      if (tag == 'hr') {
        widgets.add(const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider()));
        return;
      }

      if (tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4') {
        final scale = switch (tag) {
          'h1' => 1.5,
          'h2' => 1.35,
          'h3' => 1.2,
          _ => 1.1,
        };
        final t = node.text.trim();
        if (t.isNotEmpty) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 12),
              child: SelectableText(
                t,
                style: baseStyle.copyWith(
                  fontSize: _fontSize * scale,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
        }
        return;
      }

      if (tag == 'blockquote') {
        final t = node.text.trim();
        if (t.isNotEmpty) {
          widgets.add(
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: textColor.withValues(alpha: 0.4), width: 3),
                ),
              ),
              child: SelectableText(
                t,
                style: baseStyle.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
          );
        }
        return;
      }

      if (tag == 'p' || tag == 'li') {
        // Also emit any nested images cleanly.
        for (final img in node.querySelectorAll('img')) {
          visitBlock(img);
        }
        final spans = <InlineSpan>[];
        if (tag == 'li') {
          spans.add(TextSpan(text: '• ', style: baseStyle));
        }
        collectInline(node, baseStyle, spans);
        if (spans.isNotEmpty) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SelectableText.rich(TextSpan(children: spans)),
            ),
          );
        }
        return;
      }

      for (final child in node.nodes) {
        visitBlock(child);
      }
    }

    for (final child in frag.nodes) {
      visitBlock(child);
    }

    if (widgets.isEmpty && widget.data.htmlReading.trim().isNotEmpty) {
      widgets.add(SelectableText(frag.text?.trim() ?? '', style: baseStyle));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bgColor, fgColor) = switch (_paperTheme) {
      _NovelPaperTheme.sepia => (const Color(0xFFF4ECD8), const Color(0xFF3E3325)),
      _NovelPaperTheme.dark => (const Color(0xFF141414), const Color(0xFFE0E0E0)),
      _NovelPaperTheme.system => (
          theme.colorScheme.surface,
          theme.colorScheme.onSurface,
        ),
    };

    final contentBlocks = _buildHtmlContent(fgColor);

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: AppBar(
          title: Text(
            '${widget.data.title} - ${widget.data.chapter}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            Center(
              child: Text(
                '${(_progress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Perkecil Huruf',
              icon: const Icon(Icons.text_decrease),
              onPressed: () {
                if (_fontSize > 12) setState(() => _fontSize -= 1);
              },
            ),
            IconButton(
              tooltip: 'Perbesar Huruf',
              icon: const Icon(Icons.text_increase),
              onPressed: () {
                if (_fontSize < 30) setState(() => _fontSize += 1);
              },
            ),
            PopupMenuButton<_NovelPaperTheme>(
              tooltip: 'Tema Kertas',
              icon: const Icon(Icons.palette_outlined),
              initialValue: _paperTheme,
              onSelected: (v) => setState(() => _paperTheme = v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: _NovelPaperTheme.system, child: Text('Ikuti Tema Aplikasi')),
                PopupMenuItem(value: _NovelPaperTheme.sepia, child: Text('Kertas Sepia')),
                PopupMenuItem(value: _NovelPaperTheme.dark, child: Text('Gelap Fokus')),
              ],
            ),
            IconButton(
              tooltip: _isFullscreen ? 'Keluar Fullscreen (F)' : 'Fullscreen (F)',
              icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: () => _setFullscreen(!_isFullscreen),
            ),
          ],
        ),
        body: Scrollbar(
          controller: _scrollController,
          thumbVisibility: true,
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.data.title,
                        style: TextStyle(
                          color: fgColor,
                          fontSize: _fontSize + 6,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.data.chapter,
                        style: TextStyle(
                          color: fgColor.withValues(alpha: 0.72),
                          fontSize: _fontSize - 1,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Divider(),
                      ),
                      ...contentBlocks,
                      const SizedBox(height: 24),
                      const Divider(),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: widget.data.prev != null
                                ? () => _openChapter(widget.data.prev!, 'Chapter Sebelumnya')
                                : null,
                            icon: const Icon(Icons.skip_previous),
                            label: const Text('Chapter Sebelumnya'),
                          ),
                          FilledButton.icon(
                            onPressed: widget.data.next != null
                                ? () => _openChapter(widget.data.next!, 'Chapter Selanjutnya')
                                : null,
                            icon: const Icon(Icons.skip_next),
                            label: const Text('Chapter Selanjutnya'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 36),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
