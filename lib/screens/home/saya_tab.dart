import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/history.dart';
import '../../models/watch_later.dart';
import '../../services/database_manager.dart';
import '../../services/sync_merge.dart';
import '../../services/sync_service.dart';
import '../../services/watch_later_control.dart';
import '../../state/app_overlays.dart';
import '../../widgets/network_image_box.dart';
import '../loading/from_url_screen.dart';
import 'utils/setting_screen.dart';

class SayaTab extends StatefulWidget {
  const SayaTab({super.key});

  @override
  State<SayaTab> createState() => _SayaTabState();
}

class _SayaTabState extends State<SayaTab> {
  int _selectedSubTab = 0; // 0 = Riwayat, 1 = Tonton Nanti

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Row(
            children: [
              Text(
                _selectedSubTab == 0 ? 'Riwayat Tonton & Baca' : 'Daftar Simpanan',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              AnimatedBuilder(
                animation: SyncService.instance,
                builder: (context, _) {
                  final sync = SyncService.instance;
                  final syncing = sync.status == SyncStatus.syncing;
                  if (syncing) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    );
                  }
                  return IconButton(
                    tooltip: !sync.isLinked
                        ? 'Atur sinkronisasi perangkat'
                        : sync.status == SyncStatus.error
                            ? 'Sinkronisasi tertunda (klik untuk coba lagi)'
                            : 'Sinkronkan data sekarang',
                    icon: Icon(
                      !sync.isLinked
                          ? Icons.sync_disabled
                          : sync.status == SyncStatus.error
                              ? Icons.sync_problem
                              : Icons.sync,
                    ),
                    onPressed: () async {
                      if (!sync.isLinked) {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingScreen(),
                          ),
                        );
                        return;
                      }
                      final result = await sync.syncNow();
                      if (result.ok) {
                        DialogManager.showToast(
                          result.upToDate
                              ? 'Data sudah sinkron.'
                              : 'Sinkron selesai: ${result.historyCount} riwayat, ${result.watchLaterCount} tonton nanti.',
                        );
                      } else if (result.errorMessage != null) {
                        DialogManager.showToast(result.errorMessage!);
                      }
                    },
                  );
                },
              ),
              const SizedBox(width: 8),
              SegmentedButton<int>(
                selected: {_selectedSubTab},
                onSelectionChanged: (sel) => setState(() => _selectedSubTab = sel.first),
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text('Riwayat'),
                    icon: Icon(Icons.history),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('Tonton Nanti'),
                    icon: Icon(Icons.bookmark_border),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _selectedSubTab == 0
              ? const _HistoryView()
              : const _WatchLaterView(),
        ),
      ],
    );
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView();

  @override
  State<_HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<_HistoryView> {
  final TextEditingController _filterCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  bool _showScrollTop = false;

  @override
  void initState() {
    super.initState();
    DatabaseManager.instance.addListener(_onDbChanged);
    _scrollCtrl.addListener(() {
      final shouldShow = _scrollCtrl.hasClients && _scrollCtrl.offset > 200;
      if (shouldShow != _showScrollTop && mounted) {
        setState(() => _showScrollTop = shouldShow);
      }
    });
  }

  @override
  void dispose() {
    DatabaseManager.instance.removeListener(_onDbChanged);
    _filterCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onDbChanged() {
    if (mounted) setState(() {});
  }

  String _extractTitleFromKey(String key) {
    final parts = key.split(':');
    if (parts.isNotEmpty) parts.removeAt(0);
    while (parts.isNotEmpty && (parts.last == 'true' || parts.last == 'false')) {
      parts.removeLast();
    }
    return parts.join(':');
  }

  Future<void> _deleteHistory(String key) async {
    await DatabaseManager.instance.delete(key);
    final canonicalKey = SyncMerge.canonicalKeyFromHistoryStorageKey(key);
    if (canonicalKey != null) {
      SyncService.instance.recordHistoryDeletion(canonicalKey);
    }
  }

  String _formatDuration(double seconds) {
    final dur = Duration(seconds: seconds.floor());
    final h = dur.inHours.toString().padLeft(2, '0');
    final m = (dur.inMinutes % 60).toString().padLeft(2, '0');
    final s = (dur.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _formatRelativeDate(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(dt);
    String ago;
    if (diff.inDays > 0) {
      ago = '${diff.inDays}h lalu';
    } else if (diff.inHours > 0) {
      ago = '${diff.inHours}j lalu';
    } else if (diff.inMinutes > 0) {
      ago = '${diff.inMinutes}m lalu';
    } else {
      ago = 'Baru saja';
    }
    final formatted = DateFormat('dd/MM/yyyy HH:mm').format(dt);
    return '$ago • $formatted';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final db = DatabaseManager.instance;
    final keys = db.historyKeys;
    final kw = _filterCtrl.text.trim().toLowerCase();
    final filteredKeys = kw.isEmpty
        ? keys
        : keys.where((k) => _extractTitleFromKey(k).toLowerCase().contains(kw)).toList();

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Row(
                children: [
                  Text(
                    'Total Riwayat: ${keys.length}${kw.isNotEmpty ? ' (Filter: ${filteredKeys.length})' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: 300,
                    child: TextField(
                      controller: _filterCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Filter riwayat...',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: _filterCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  _filterCtrl.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filteredKeys.isEmpty
                  ? const Center(child: Text('Belum ada riwayat tontonan/bacaan.'))
                  : GridView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 500,
                        mainAxisExtent: 146,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: filteredKeys.length,
                      itemBuilder: (context, idx) {
                        final key = filteredKeys[idx];
                        final rawItem = db.getSync(key);
                        if (rawItem == null) return const SizedBox.shrink();
                        final item =
                            HistoryItem.fromJson(jsonDecode(rawItem) as Map<String, dynamic>);
                        final host = Uri.tryParse(item.link)?.host ?? '';
                        final type = host.contains('idlix')
                            ? 'film'
                            : (item.isMovie == true)
                                ? 'movie'
                                : (item.isComics == true)
                                    ? 'comics'
                                    : (item.isNovel == true)
                                        ? 'novel'
                                        : 'anime';

                        return Card(
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => FromUrlScreen(
                                    link: item.link,
                                    title: item.title,
                                    type: type,
                                    historyData: HistoryAdditionalData(
                                      resolution: item.resolution,
                                      lastDuration: item.lastDuration,
                                    ),
                                  ),
                                ),
                              );
                            },
                            child: Row(
                              children: [
                                NetworkImageBox(
                                  url: item.thumbnailUrl,
                                  width: 100,
                                  height: 146,
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.all(11),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _formatRelativeDate(item.date),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: theme.colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: 'Hapus dari riwayat',
                                              visualDensity: VisualDensity.compact,
                                              iconSize: 18,
                                              color: theme.colorScheme.error,
                                              icon: const Icon(Icons.delete_outline),
                                              onPressed: () {
                                                DialogManager.alert(
                                                  'Hapus Riwayat?',
                                                  'Hapus "${item.title.trim()}" dari riwayat?',
                                                  [
                                                    const AppDialogButton(text: 'Batal'),
                                                    AppDialogButton(
                                                      text: 'Hapus',
                                                      onPress: () => _deleteHistory(key),
                                                    ),
                                                  ],
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                        Text(
                                          item.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        const Spacer(),
                                        Row(
                                          children: [
                                            if (item.isComics == true)
                                              const _Badge(label: 'Komik', color: Color(0xFF00586E)),
                                            if (item.isNovel == true)
                                              const _Badge(label: 'Novel', color: Color(0xFFA000A0)),
                                            if (item.isMovie == true)
                                              const _Badge(label: 'Movie', color: Color(0xFFFF7300)),
                                            Expanded(
                                              child: Text(
                                                item.episode ?? '',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: theme.colorScheme.primary,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            if (item.lastDuration != null)
                                              Text(
                                                item.isNovel == true
                                                    ? '${item.lastDuration!.round()}%'
                                                    : item.isComics == true
                                                        ? 'Hal ${item.lastDuration!.round() + 1}'
                                                        : _formatDuration(item.lastDuration!),
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: theme.colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
        if (_showScrollTop)
          Positioned(
            right: 20,
            bottom: 20,
            child: FloatingActionButton.small(
              tooltip: 'Kembali ke atas',
              onPressed: () {
                _scrollCtrl.animateTo(
                  0,
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOut,
                );
              },
              child: const Icon(Icons.arrow_upward),
            ),
          ),
      ],
    );
  }
}

class _WatchLaterView extends StatefulWidget {
  const _WatchLaterView();

  @override
  State<_WatchLaterView> createState() => _WatchLaterViewState();
}

class _WatchLaterViewState extends State<_WatchLaterView> {
  final TextEditingController _filterCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    DatabaseManager.instance.addListener(_onDbChanged);
  }

  @override
  void dispose() {
    DatabaseManager.instance.removeListener(_onDbChanged);
    _filterCtrl.dispose();
    super.dispose();
  }

  void _onDbChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raw = DatabaseManager.instance.getSync('watchLater') ?? '[]';
    final list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    if (list.isEmpty) {
      return const Center(child: Text('Belum ada daftar Tonton/Baca Nanti.'));
    }

    final kw = _filterCtrl.text.trim().toLowerCase();
    final indexed = <(int, WatchLaterItem)>[
      for (int i = 0; i < list.length; i++)
        if (kw.isEmpty || list[i].title.toLowerCase().contains(kw)) (i, list[i]),
    ];

    final oldestDate = DateFormat('dd MMM yyyy')
        .format(DateTime.fromMillisecondsSinceEpoch(list.last.date));

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Text(
                'Tersimpan: ${list.length} judul • Sejak $oldestDate',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _filterCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Filter simpanan...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 500,
              mainAxisExtent: 150,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: indexed.length,
            itemBuilder: (context, gridIdx) {
              final (itemIdx, item) = indexed[gridIdx];
              final host = Uri.tryParse(item.link)?.host ?? '';
              final type = host.contains('idlix')
                  ? 'film'
                  : (item.isMovie == true)
                      ? 'movie'
                      : (item.isComics == true)
                          ? 'comics'
                          : (item.isNovel == true)
                              ? 'novel'
                              : 'anime';

              final ratingColor = item.rating == 'Film'
                  ? const Color(0xFFFF5252)
                  : (item.isComics == true)
                      ? const Color(0xFF3E8BFF)
                      : (item.isNovel == true)
                          ? const Color(0xFFA000A0)
                          : Colors.orange;

              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FromUrlScreen(
                          link: item.link,
                          title: item.title,
                          type: type,
                        ),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      NetworkImageBox(
                        url: item.thumbnailUrl,
                        width: 102,
                        height: 150,
                        overlay: Align(
                          alignment: Alignment.topLeft,
                          child: Container(
                            margin: const EdgeInsets.all(5),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: ratingColor,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              item.rating,
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(11),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      DateFormat('dd/MM/yyyy HH:mm').format(
                                        DateTime.fromMillisecondsSinceEpoch(item.date),
                                      ),
                                      style: TextStyle(
                                        color: theme.colorScheme.onSurfaceVariant,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Hapus simpanan',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    color: theme.colorScheme.error,
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () {
                                      DialogManager.alert(
                                        'Hapus Simpanan?',
                                        'Hapus "${item.title}" dari Tonton/Baca Nanti?',
                                        [
                                          const AppDialogButton(text: 'Batal'),
                                          AppDialogButton(
                                            text: 'Hapus',
                                            onPress: () => WatchLaterControl.deleteAt(itemIdx),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                item.genre.join(', '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w600,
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
            },
          ),
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;

  const _Badge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: 10.5,
        ),
      ),
    );
  }
}
