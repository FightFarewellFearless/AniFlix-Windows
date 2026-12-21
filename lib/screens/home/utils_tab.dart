import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/download_service.dart';
import '../../state/app_overlays.dart';
import '../../widgets/download_manager_sheet.dart';
import '../watch_read/cbz_reader_screen.dart';
import 'utils/about_screen.dart';
import 'utils/changelog_screen.dart';
import 'utils/search_by_image_screen.dart';
import 'utils/setting_screen.dart';

class UtilsTab extends StatefulWidget {
  const UtilsTab({super.key});

  @override
  State<UtilsTab> createState() => _UtilsTabState();
}

class _UtilsTabState extends State<UtilsTab> {
  Future<void> _openLocalCbz() async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Pilih file .cbz untuk dibaca',
        type: FileType.custom,
        allowedExtensions: ['cbz', 'zip'],
      );
      final path = picked?.path;
      if (path == null || !mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CbzReaderScreen(filePath: path),
        ),
      );
    } catch (e) {
      DialogManager.showToast('Gagal membuka file: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = <_UtilEntry>[
      _UtilEntry(
        title: 'Manajer Unduhan',
        subtitle: 'Pantau, jeda, lanjutkan, atau buka file hasil unduhan',
        icon: Icons.download_for_offline_rounded,
        onTap: () => showDownloadManagerDialog(context),
      ),
      _UtilEntry(
        title: 'Cari Anime Dari Gambar',
        subtitle: 'Identifikasi judul dan episode anime lewat screenshot (Trace.moe)',
        icon: Icons.image_search_rounded,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SearchByImageScreen()),
        ),
      ),
      _UtilEntry(
        title: 'Baca File CBZ Lokal',
        subtitle: 'Buka arsip komik .cbz langsung dari penyimpanan Windows',
        icon: Icons.menu_book_rounded,
        onTap: _openLocalCbz,
      ),
      _UtilEntry(
        title: 'Catatan Perubahan (Changelog)',
        subtitle: 'Lihat pembaruan terbaru dan perbaikan bug AniFlix',
        icon: Icons.history_edu_rounded,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ChangelogScreen()),
        ),
      ),
      _UtilEntry(
        title: 'Pengaturan & Cadangan',
        subtitle: 'Tema tampilan, pemutar, serta backup & restore (.aniflix.txt)',
        icon: Icons.settings_rounded,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SettingScreen()),
        ),
      ),
      _UtilEntry(
        title: 'Tentang Aplikasi',
        subtitle: 'Informasi versi, pengembang, sosial media, dan pustaka',
        icon: Icons.info_outline_rounded,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
        ),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Utilitas'),
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...items.map(
                    (item) => Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        leading: CircleAvatar(
                          backgroundColor: theme.colorScheme.primaryContainer,
                          foregroundColor: theme.colorScheme.onPrimaryContainer,
                          child: Icon(item.icon),
                        ),
                        title: Text(
                          item.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(item.subtitle),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: item.onTap,
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: DownloadService.instance,
                    builder: (context, _) {
                      final ds = DownloadService.instance;
                      final tasks = ds.tasks;
                      if (tasks.isEmpty) return const SizedBox.shrink();
                      final hasFinished =
                          tasks.any((t) => !t.isActive && !t.isPaused && !t.isQueued);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Unduhan Sesi Ini (${tasks.length})',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: ds.openDownloadsFolder,
                                icon: const Icon(Icons.folder_open_rounded, size: 17),
                                label: const Text('Buka Folder'),
                              ),
                              if (hasFinished)
                                TextButton.icon(
                                  onPressed: ds.clearFinished,
                                  icon: const Icon(Icons.cleaning_services_outlined, size: 17),
                                  label: const Text('Bersihkan'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ...tasks.map((t) => DownloadTaskCard(task: t)),
                        ],
                      );
                    },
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

class _UtilEntry {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const _UtilEntry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });
}
