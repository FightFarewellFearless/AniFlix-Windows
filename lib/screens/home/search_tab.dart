import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/anime.dart';
import '../../models/comics.dart';
import '../../models/film.dart';
import '../../models/movie.dart';
import '../../models/novel.dart';
import '../../scrapers/anime_movie_scraper.dart';
import '../../scrapers/anime_series_scraper.dart';
import '../../scrapers/comics_v2_scraper.dart';
import '../../scrapers/film_scraper.dart';
import '../../scrapers/komiku_scraper.dart';
import '../../scrapers/novel_scraper.dart';
import '../../services/database_manager.dart';
import '../../services/sync_service.dart';
import '../../state/app_overlays.dart';
import '../../widgets/network_image_box.dart';
import '../loading/from_url_screen.dart';

enum SearchCategory { anime, movie, film, comics, novel }

class SearchTab extends StatefulWidget {
  const SearchTab({super.key});

  @override
  State<SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<SearchTab> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _directoryFilterCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  SearchCategory _searchType = SearchCategory.anime;
  SearchCategory _searchedType = SearchCategory.anime;

  bool _showSearchHistory = false;
  bool _loading = false;
  int _searchGeneration = 0;

  bool _listAnimeLoading = false;
  bool _listAnimeError = false;
  List<ListAnimeTypeItem>? _listAnime;

  List<SearchAnimeList>? _animeResults;
  List<MovieSummary>? _movieResults;
  List<FilmSearchItem>? _filmResults;
  Map<String, List<ComicsSearchItem>>? _comicsGrouped;
  List<NovelSearchItem>? _novelResults;
  String _currentQuery = '';

  Map<String, List<String>> _proTips = {};

  @override
  void initState() {
    super.initState();
    _loadProTips();
    _searchFocus.addListener(() {
      if (_searchFocus.hasFocus && mounted && _searchHistory.isNotEmpty) {
        setState(() => _showSearchHistory = true);
      }
    });
    DatabaseManager.instance.addListener(_onDbChanged);
  }

  @override
  void dispose() {
    DatabaseManager.instance.removeListener(_onDbChanged);
    _searchController.dispose();
    _directoryFilterCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onDbChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadProTips() async {
    try {
      final raw = await rootBundle.loadString('assets/proTips.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _proTips = decoded.map(
        (k, v) => MapEntry(k, (v as List<dynamic>).map((e) => e.toString()).toList()),
      );
    } catch (_) {}
  }

  List<String> get _searchHistory {
    final raw = DatabaseManager.instance.getSync('searchHistory') ?? '[]';
    try {
      return (jsonDecode(raw) as List<dynamic>).map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveSearchHistory(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final list = _searchHistory;
    list.remove(trimmed);
    list.insert(0, trimmed);
    await DatabaseManager.instance.set('searchHistory', jsonEncode(list));
    SyncService.instance.recordSearchUpsert(trimmed);
  }

  Future<void> _deleteHistoryAt(int index) async {
    final list = _searchHistory;
    if (index >= 0 && index < list.length) {
      final removed = list.removeAt(index);
      await DatabaseManager.instance.set('searchHistory', jsonEncode(list));
      SyncService.instance.recordSearchDeletion(removed);
    }
  }

  Future<void> _loadAnimeList() async {
    setState(() {
      _listAnimeLoading = true;
      _listAnimeError = false;
      _listAnime = [];
    });
    try {
      final full = await AnimeAPI.listAnime(
        streamingCallback: (partial) {
          if (mounted) setState(() => _listAnime = partial);
        },
      );
      if (mounted) setState(() => _listAnime = full);
    } catch (_) {
      if (mounted) {
        setState(() {
          _listAnime = null;
          _listAnimeError = true;
        });
        DialogManager.showToast('Gagal memuat daftar anime');
      }
    } finally {
      if (mounted) setState(() => _listAnimeLoading = false);
    }
  }

  Future<void> _submit() async {
    final query = _searchController.text.trim();
    if (query.isEmpty) return;

    final gen = ++_searchGeneration;
    _searchFocus.unfocus();
    setState(() {
      _showSearchHistory = false;
      _loading = true;
    });

    try {
      switch (_searchType) {
        case SearchCategory.anime:
          final res = await AnimeAPI.search(query);
          if (!mounted || gen != _searchGeneration) return;
          setState(() {
            _currentQuery = query;
            _movieResults = null;
            _filmResults = null;
            _comicsGrouped = null;
            _novelResults = null;
            _animeResults = res;
          });
          break;
        case SearchCategory.movie:
          final res = await AnimeMovieScraper.searchMovie(query);
          if (!mounted || gen != _searchGeneration) return;
          setState(() {
            _currentQuery = query;
            _animeResults = null;
            _filmResults = null;
            _comicsGrouped = null;
            _novelResults = null;
            _movieResults = res;
          });
          break;
        case SearchCategory.film:
          final res = await FilmScraper.searchFilm(query);
          if (!mounted || gen != _searchGeneration) return;
          setState(() {
            _currentQuery = query;
            _animeResults = null;
            _movieResults = null;
            _comicsGrouped = null;
            _novelResults = null;
            _filmResults = res;
          });
          break;
        case SearchCategory.comics:
          final results = await Future.wait([
            ComicsV2Scraper.comicsSearch(query).catchError((_) => <ComicsSearchItem>[]),
            KomikuScraper.search(query).catchError((_) => <ComicsSearchItem>[]),
          ]);
          if (!mounted || gen != _searchGeneration) return;
          final all = [...results[0], ...results[1]];
          final grouped = <String, List<ComicsSearchItem>>{};
          for (final item in all) {
            final src = item.source.isEmpty ? 'Lainnya' : item.source;
            grouped.putIfAbsent(src, () => []).add(item);
          }
          setState(() {
            _currentQuery = query;
            _animeResults = null;
            _movieResults = null;
            _filmResults = null;
            _novelResults = null;
            _comicsGrouped = grouped;
          });
          break;
        case SearchCategory.novel:
          final res = await NovelScraper.search(query);
          if (!mounted || gen != _searchGeneration) return;
          setState(() {
            _currentQuery = query;
            _animeResults = null;
            _movieResults = null;
            _filmResults = null;
            _comicsGrouped = null;
            _novelResults = res;
          });
          break;
      }

      if (mounted && gen == _searchGeneration) {
        setState(() => _searchedType = _searchType);
        await _saveSearchHistory(query);
      }
    } catch (e) {
      if (!mounted || gen != _searchGeneration) return;
      final msg = e.toString();
      if (msg.contains('Silahkan selesaikan captcha')) {
        DialogManager.showToast('Silahkan selesaikan verifikasi browser');
      } else {
        DialogManager.alert('Error Pencarian', msg);
      }
    } finally {
      if (mounted && gen == _searchGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  void _clearResults() {
    setState(() {
      _animeResults = null;
      _movieResults = null;
      _comicsGrouped = null;
      _filmResults = null;
      _novelResults = null;
    });
  }

  bool get _hasResults =>
      (_animeResults?.isNotEmpty ?? false) ||
      (_movieResults?.isNotEmpty ?? false) ||
      (_comicsGrouped?.isNotEmpty ?? false) ||
      (_filmResults?.isNotEmpty ?? false) ||
      (_novelResults?.isNotEmpty ?? false);

  bool get _hasAnyResultObj =>
      _animeResults != null ||
      _movieResults != null ||
      _comicsGrouped != null ||
      _filmResults != null ||
      _novelResults != null;

  bool get _isSearchEmpty => !_hasResults && _hasAnyResultObj;

  Widget _buildTypeSelectors() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        ChoiceChip(
          avatar: const Icon(Icons.tv, size: 17),
          label: const Text('Anime Series'),
          selected: _searchType == SearchCategory.anime,
          onSelected: (_) => setState(() => _searchType = SearchCategory.anime),
        ),
        ChoiceChip(
          avatar: const Icon(Icons.local_movies_outlined, size: 17),
          label: const Text('Anime Movie'),
          selected: _searchType == SearchCategory.movie,
          onSelected: (_) => setState(() => _searchType = SearchCategory.movie),
        ),
        ChoiceChip(
          avatar: const Icon(Icons.movie_outlined, size: 17),
          label: const Text('Film & Series'),
          selected: _searchType == SearchCategory.film,
          onSelected: (_) => setState(() => _searchType = SearchCategory.film),
        ),
        ChoiceChip(
          avatar: const Icon(Icons.auto_stories_outlined, size: 17),
          label: const Text('Komik'),
          selected: _searchType == SearchCategory.comics,
          onSelected: (_) => setState(() => _searchType = SearchCategory.comics),
        ),
        ChoiceChip(
          avatar: const Icon(Icons.menu_book_outlined, size: 17),
          label: const Text('Novel'),
          selected: _searchType == SearchCategory.novel,
          onSelected: (_) => setState(() => _searchType = SearchCategory.novel),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = _searchHistory;

    final showDefaultList =
        !_hasResults && !_isSearchEmpty && _listAnime != null && _listAnime!.isNotEmpty;
    final showManualLoad =
        !_hasResults &&
        !_listAnimeLoading &&
        (_listAnime == null || _listAnime!.isEmpty) &&
        !_hasAnyResultObj;

    return Stack(
      children: [
        Column(
          children: [
            // Centered Windows Desktop Search Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          if (_showSearchHistory)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: IconButton.outlined(
                                tooltip: 'Tutup riwayat pencarian',
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  _searchFocus.unfocus();
                                  setState(() => _showSearchHistory = false);
                                },
                              ),
                            ),
                          Expanded(
                            child: SearchBar(
                              controller: _searchController,
                              focusNode: _searchFocus,
                              elevation: const WidgetStatePropertyAll(0),
                              side: WidgetStatePropertyAll(
                                BorderSide(
                                  color: theme.colorScheme.outlineVariant,
                                ),
                              ),
                              hintText: 'Ketik judul lalu tekan Enter...',
                              onSubmitted: (_) => _submit(),
                              leading: const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: Icon(Icons.search),
                              ),
                              trailing: [
                                if (_searchController.text.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Bersihkan teks',
                                    icon: const Icon(Icons.clear),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                  ),
                                FilledButton(
                                  onPressed: _loading ? null : _submit,
                                  child: const Text('Cari'),
                                ),
                                const SizedBox(width: 4),
                              ],
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          if (_hasAnyResultObj && !_loading) ...[
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: _clearResults,
                              icon: const Icon(Icons.clear_all, size: 18),
                              label: const Text('Reset'),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildTypeSelectors(),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),

            if (_listAnimeLoading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text('Mengambil direktori anime...'),
                  ],
                ),
              ),

            if (showManualLoad)
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _listAnimeError ? Icons.warning_amber_rounded : Icons.travel_explore,
                              size: 54,
                              color: _listAnimeError
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              _listAnimeError ? 'Gagal Memuat Direktori' : 'Pencarian Multi-Sumber',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _listAnimeError
                                  ? 'Terjadi gangguan jaringan saat mengambil daftar anime.'
                                  : 'Cari Anime, Movie, Film/Series, Komik, atau Novel lewat kotak di atas - atau muat seluruh direktori A-Z Anime Series di bawah.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 20),
                            FilledButton.tonalIcon(
                              onPressed: _loadAnimeList,
                              icon: Icon(_listAnimeError ? Icons.refresh : Icons.list_alt),
                              label: Text(
                                _listAnimeError
                                    ? 'Coba Muat Lagi'
                                    : 'Tampilkan Direktori A-Z Anime',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            if (showDefaultList)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final kw = _directoryFilterCtrl.text.trim().toLowerCase();
                    final filtered = kw.isEmpty
                        ? _listAnime!
                        : _listAnime!
                            .where((a) => a.title.toLowerCase().contains(kw))
                            .toList();

                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                          child: Row(
                            children: [
                              Text(
                                'Direktori A-Z Anime (${filtered.length} / ${_listAnime!.length})',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              const Spacer(),
                              SizedBox(
                                width: 260,
                                child: TextField(
                                  controller: _directoryFilterCtrl,
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                    hintText: 'Filter cepat direktori...',
                                    prefixIcon: Icon(Icons.filter_list, size: 18),
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: GridView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 380,
                              mainAxisExtent: 54,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 8,
                            ),
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              return Card(
                                child: ListTile(
                                  dense: true,
                                  leading: Text(
                                    '${idx + 1}.',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                  title: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  trailing: const Icon(Icons.chevron_right, size: 18),
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => FromUrlScreen(
                                          link: item.streamingLink,
                                          title: item.title,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),

            if (_hasResults || _isSearchEmpty)
              Expanded(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Row(
                        children: [
                          Text(
                            _isSearchEmpty
                                ? 'Tidak ditemukan hasil untuk "$_currentQuery"'
                                : 'Hasil pencarian untuk "$_currentQuery"',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_isSearchEmpty)
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.search_off, size: 56, color: theme.colorScheme.outline),
                                const SizedBox(height: 12),
                                Text(
                                  'Hasil tidak ditemukan',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Coba periksa ejaan kata kunci atau gunakan judul bahasa Jepang/Inggris.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 14),
                                for (final tip in (_proTips[
                                        _searchedType == SearchCategory.novel
                                            ? 'comics'
                                            : _searchedType == SearchCategory.movie
                                                ? 'anime'
                                                : _searchedType.name] ??
                                    const <String>[]))
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.lightbulb_outline,
                                          size: 16,
                                          color: theme.colorScheme.primary,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            tip,
                                            style: const TextStyle(fontStyle: FontStyle.italic),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      Expanded(child: _buildSearchResultsGrid()),
                  ],
                ),
              ),
          ],
        ),

        // Centered Desktop Search History Panel
        if (_showSearchHistory && history.isNotEmpty)
          Positioned.fill(
            top: 84,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _searchFocus.unfocus();
                setState(() => _showSearchHistory = false);
              },
              child: Container(
                color: Colors.black.withValues(alpha: 0.25),
                alignment: Alignment.topCenter,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: GestureDetector(
                  onTap: () {},
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 820, maxHeight: 420),
                    child: Card(
                      elevation: 8,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                            child: Row(
                              children: [
                                const Icon(Icons.history, size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  'Riwayat Pencarian (${history.length})',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const Spacer(),
                                TextButton(
                                  onPressed: () async {
                                    await DatabaseManager.instance.set('searchHistory', '[]');
                                    SyncService.instance.recordSearchClearAll();
                                    setState(() => _showSearchHistory = false);
                                  },
                                  child: const Text('Hapus Semua'),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: history.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (_, idx) {
                                final q = history[idx];
                                return ListTile(
                                  dense: true,
                                  leading: const Icon(Icons.north_west, size: 16),
                                  title: Text(q),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () => _deleteHistoryAt(idx),
                                  ),
                                  onTap: () {
                                    _searchController.text = q;
                                    setState(() => _showSearchHistory = false);
                                    _submit();
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Loading bar at bottom
        if (_loading)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Center(
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(10),
                color: theme.colorScheme.inverseSurface,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.colorScheme.onInverseSurface,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Mencari...',
                        style: TextStyle(color: theme.colorScheme.onInverseSurface),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: () {
                          _searchGeneration++;
                          setState(() => _loading = false);
                        },
                        child: Text(
                          'Batal',
                          style: TextStyle(color: theme.colorScheme.inversePrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSearchResultsGrid() {
    const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 500,
      mainAxisExtent: 154,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
    );

    if (_comicsGrouped != null) {
      return CustomScrollView(
        slivers: [
          for (final entry in _comicsGrouped!.entries) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                child: _SectionHeader(title: '${entry.key} (${entry.value.length})'),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverGrid(
                gridDelegate: gridDelegate,
                delegate: SliverChildBuilderDelegate(
                  (_, idx) => _SearchResultCard(item: entry.value[idx]),
                  childCount: entry.value.length,
                ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      );
    }

    final flatItems = <Object>[
      ...?_movieResults,
      ...?_animeResults,
      ...?_filmResults,
      ...?_novelResults,
    ];

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      gridDelegate: gridDelegate,
      itemCount: flatItems.length,
      itemBuilder: (_, idx) => _SearchResultCard(item: flatItems[idx]),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(Icons.public, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title.toUpperCase(),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13.5,
            color: theme.colorScheme.primary,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(child: Divider()),
      ],
    );
  }
}

class _SearchResultCard extends StatelessWidget {
  final Object item;
  const _SearchResultCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    String title = '';
    String thumb = '';
    String link = '';
    String type = 'anime';
    String badge = '';
    Color badgeColor = const Color(0xFF006600);
    String? rating;
    String? latestChapter;
    String? subtitleLine;
    String? extraTag;

    final it = item;
    if (it is SearchAnimeList) {
      title = it.title;
      thumb = it.thumbnailUrl;
      link = it.animeUrl;
      type = 'anime';
      badge = it.status;
      badgeColor = it.status == 'Ongoing' ? const Color(0xFF920000) : const Color(0xFF006600);
      rating = it.rating;
      subtitleLine = it.genres.join(', ');
    } else if (it is MovieSummary) {
      title = it.title;
      thumb = it.thumbnailUrl;
      link = it.url;
      type = 'movie';
      badge = 'Movie';
      badgeColor = const Color(0xFFA06800);
    } else if (it is FilmSearchItem) {
      title = '${it.title}${it.year != 'Unknown' ? ' (${it.year})' : ''}';
      thumb = it.thumbnailUrl;
      link = it.url;
      type = 'film';
      badge = it.type;
      rating = it.rating != 'Unknown' ? it.rating : null;
      subtitleLine = it.synopsis;
      extraTag = it.quality ?? (it.numberOfSeasons != null ? 'S${it.numberOfSeasons}' : null);
    } else if (it is ComicsSearchItem) {
      title = it.title;
      thumb = it.thumbnailUrl;
      link = it.detailUrl;
      type = 'comics';
      badge = it.type;
      latestChapter = it.latestChapter;
      subtitleLine = it.concept ?? it.status ?? '';
      extraTag = it.source.toUpperCase();
    } else if (it is NovelSearchItem) {
      title = it.title;
      thumb = it.thumbnailUrl;
      link = it.detailUrl;
      type = 'novel';
      badge = 'Novel';
      badgeColor = const Color(0xFFA000A0);
      latestChapter = it.latestChapter;
      subtitleLine = '${it.genres.join(', ')} • ${it.authors}';
      extraTag = it.status;
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => FromUrlScreen(
                link: link,
                title: title,
                type: type,
              ),
            ),
          );
        },
        child: Row(
          children: [
            NetworkImageBox(
              url: thumb,
              width: 106,
              height: 154,
              overlay: latestChapter != null && latestChapter.isNotEmpty
                  ? Align(
                      alignment: Alignment.topRight,
                      child: Container(
                        margin: const EdgeInsets.all(5),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          latestChapter,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (rating != null && rating.isNotEmpty) ...[
                          const Icon(Icons.star_rounded, size: 15, color: Colors.amber),
                          const SizedBox(width: 3),
                          Text(
                            rating,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                          ),
                        ],
                        const Spacer(),
                        if (extraTag != null && extraTag.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              extraTag,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: badgeColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    if (subtitleLine != null && subtitleLine.isNotEmpty)
                      Text(
                        subtitleLine,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
