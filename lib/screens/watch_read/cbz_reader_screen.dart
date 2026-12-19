import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../services/cbz_service.dart';
import '../../services/window_fullscreen_helper.dart';

class CbzReaderScreen extends StatefulWidget {
  final String filePath;

  const CbzReaderScreen({
    super.key,
    required this.filePath,
  });

  @override
  State<CbzReaderScreen> createState() => _CbzReaderScreenState();
}

class _CbzReaderScreenState extends State<CbzReaderScreen> {
  final ScrollController _scrollController = ScrollController();
  final PageController _pageController = PageController();
  final FocusNode _focusNode = FocusNode();

  late String _currentPath;
  List<CbzMemoryPage> _pages = [];
  bool _loading = true;
  String? _error;

  bool _pageMode = false;
  int _currentPage = 0;
  bool _fitFullWidth = false;
  bool _isFullscreen = false;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _extract(_currentPath);
  }

  @override
  void dispose() {
    if (_isFullscreen) {
      WindowFullscreenHelper.setFullScreen(false);
    }
    _scrollController.dispose();
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _extract(String path) async {
    setState(() {
      _loading = true;
      _error = null;
      _pages = [];
      _currentPage = 0;
    });
    try {
      final list = await CbzService.readCbzInMemory(path);
      if (!mounted) return;
      setState(() {
        _pages = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _pickAnother() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Pilih file .cbz',
      type: FileType.custom,
      allowedExtensions: ['cbz', 'zip'],
    );
    final nextPath = picked?.path;
    if (nextPath != null && mounted) {
      _currentPath = nextPath;
      _extract(nextPath);
    }
  }

  Future<void> _setFullscreen(bool val) async {
    setState(() => _isFullscreen = val);
    await WindowFullscreenHelper.setFullScreen(val);
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyF) {
      _setFullscreen(!_isFullscreen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      _setFullscreen(false);
      return KeyEventResult.handled;
    }
    if (_pageMode) {
      if (key == LogicalKeyboardKey.arrowRight && _currentPage < _pages.length - 1) {
        _pageController.nextPage(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft && _currentPage > 0) {
        _pageController.previousPage(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
    } else if (_scrollController.hasClients) {
      if (key == LogicalKeyboardKey.arrowDown) {
        _scrollController.animateTo(
          (_scrollController.offset + 240)
              .clamp(0.0, _scrollController.position.maxScrollExtent),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _scrollController.animateTo(
          (_scrollController.offset - 240).clamp(0.0, double.infinity),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(p.basename(_currentPath)),
          actions: [
            IconButton(
              tooltip: 'Buka file CBZ lain',
              icon: const Icon(Icons.folder_open),
              onPressed: _pickAnother,
            ),
            IconButton(
              tooltip: _pageMode ? 'Mode Gulir Vertikal' : 'Mode Halaman (Kiri/Kanan)',
              icon: Icon(_pageMode ? Icons.view_day : Icons.menu_book),
              onPressed: () => setState(() => _pageMode = !_pageMode),
            ),
            if (!_pageMode)
              IconButton(
                tooltip: _fitFullWidth ? 'Lebar Nyaman' : 'Penuhi Lebar Layar',
                icon: Icon(_fitFullWidth ? Icons.fit_screen : Icons.width_full_outlined),
                onPressed: () => setState(() => _fitFullWidth = !_fitFullWidth),
              ),
            IconButton(
              tooltip: _isFullscreen ? 'Keluar Fullscreen (F)' : 'Fullscreen (F)',
              icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: () => _setFullscreen(!_isFullscreen),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Text(
                      'Gagal membaca CBZ: $_error',
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  )
                : _pages.isEmpty
                    ? const Center(
                        child: Text(
                          'Arsip CBZ tidak berisi gambar yang didukung.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    : _pageMode
                        ? Column(
                            children: [
                              Expanded(
                                child: PageView.builder(
                                  controller: _pageController,
                                  itemCount: _pages.length,
                                  onPageChanged: (i) => setState(() => _currentPage = i),
                                  itemBuilder: (_, idx) => InteractiveViewer(
                                    child: Center(
                                      child: Image.memory(
                                        _pages[idx].bytes,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                color: Colors.black87,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      onPressed: _currentPage > 0
                                          ? () => _pageController.previousPage(
                                                duration: const Duration(milliseconds: 200),
                                                curve: Curves.easeOut,
                                              )
                                          : null,
                                      icon: const Icon(Icons.chevron_left, color: Colors.white),
                                    ),
                                    Text(
                                      'Halaman ${_currentPage + 1} / ${_pages.length}',
                                      style: const TextStyle(color: Colors.white),
                                    ),
                                    IconButton(
                                      onPressed: _currentPage < _pages.length - 1
                                          ? () => _pageController.nextPage(
                                                duration: const Duration(milliseconds: 200),
                                                curve: Curves.easeOut,
                                              )
                                          : null,
                                      icon: const Icon(Icons.chevron_right, color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : Scrollbar(
                            controller: _scrollController,
                            thumbVisibility: true,
                            child: ListView.builder(
                              controller: _scrollController,
                              itemCount: _pages.length,
                              itemBuilder: (_, idx) => Center(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: _fitFullWidth ? double.infinity : 860,
                                  ),
                                  child: Image.memory(
                                    _pages[idx].bytes,
                                    fit: BoxFit.fitWidth,
                                    width: double.infinity,
                                    gaplessPlayback: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
      ),
    );
  }
}
