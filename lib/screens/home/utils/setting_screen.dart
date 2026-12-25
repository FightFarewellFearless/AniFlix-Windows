import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../services/database_manager.dart';
import '../../../services/download_service.dart';
import '../../../services/sync_service.dart';
import '../../../services/video_upscale_service.dart';
import '../../../state/app_overlays.dart';
import '../../../state/theme_state.dart';
import '../../../widgets/sync_settings_section.dart';

class SettingScreen extends StatefulWidget {
  const SettingScreen({super.key});

  @override
  State<SettingScreen> createState() => _SettingScreenState();
}

class _SettingScreenState extends State<SettingScreen> {
  String _audioMixingMode = 'auto';
  bool _enableBatteryTimeInfo = false;
  bool _enableNowPlaying = false;
  String _videoUpscalerMode = 'off';
  String _vsrScaleFactor = 'auto';
  bool _vsrAutoSwitchGpu = true;
  String _anime4kPreset = 'mode_a_fast';
  GpuInfo? _gpuInfo;
  bool _loadingGpu = true;
  bool _busy = false;
  String _downloadDirPath = '';
  int _maxConcurrentDownloads = 3;

  @override
  void initState() {
    super.initState();
    _loadValues();
    _loadGpuInfo();
    _loadDownloadFolder();
  }

  Future<void> _loadDownloadFolder() async {
    final dir = await DownloadService.instance.getDownloadsFolder();
    if (!mounted) return;
    setState(() => _downloadDirPath = dir.path);
  }

  Future<void> _pickDownloadFolder() async {
    try {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: 'Pilih Folder Tujuan Unduhan Default',
        initialDirectory: _downloadDirPath.isNotEmpty ? _downloadDirPath : null,
      );
      final selected = pickedUri?.toFilePath(windows: Platform.isWindows);
      if (selected != null && selected.trim().isNotEmpty) {
        await DownloadService.instance.setCustomDownloadsFolder(selected);
        await _loadDownloadFolder();
        DialogManager.showToast('Folder unduhan default diperbarui');
      }
    } catch (e) {
      DialogManager.showToast('Gagal memilih folder: $e');
    }
  }

  void _loadValues() {
    final db = DatabaseManager.instance;
    _audioMixingMode =
        DatabaseManager.normalizeAudioMixingMode(db.getSync('audioMixingMode'));
    _enableBatteryTimeInfo = db.getSync('enableBatteryTimeInfo') == 'true';
    _enableNowPlaying = db.getSync('enableNowPlayingNotification') == 'true';
    _videoUpscalerMode = db.getSync('videoUpscalerMode') ?? 'off';
    _vsrScaleFactor = db.getSync('vsrScaleFactor') ?? 'auto';
    _vsrAutoSwitchGpu = db.getSync('vsrAutoSwitchGpu') != 'false';
    _anime4kPreset = db.getSync('anime4kPreset') ?? 'mode_a_fast';
    _maxConcurrentDownloads = DownloadService.instance.maxConcurrentDownloads;
  }

  Future<void> _loadGpuInfo() async {
    final info = await VideoUpscaleService.instance.getGpuInfo(forceRefresh: true);
    if (!mounted) return;
    if (_videoUpscalerMode == 'nvidia_vsr' && !info.hasNvidiaRtx) {
      _videoUpscalerMode = 'off';
      await DatabaseManager.instance.set('videoUpscalerMode', 'off');
    }
    if (!mounted) return;
    setState(() {
      _gpuInfo = info;
      _loadingGpu = false;
    });
  }

  Future<void> _onUpscalerModeChanged(String mode) async {
    if (mode == 'nvidia_vsr' && !(_gpuInfo?.hasNvidiaRtx ?? false)) {
      return;
    }
    setState(() => _videoUpscalerMode = mode);
    await DatabaseManager.instance.set('videoUpscalerMode', mode);
    await VideoUpscaleService.instance.syncWindowsGpuPreference(
      mode: mode,
      autoSwitchGpu: _vsrAutoSwitchGpu,
    );
    final refreshed =
        await VideoUpscaleService.instance.getGpuInfo(forceRefresh: true);
    if (!mounted) return;
    setState(() => _gpuInfo = refreshed);
  }

  Future<void> _backupData() async {
    setState(() => _busy = true);
    try {
      final encoded = await DatabaseManager.instance.exportBackupBase64();

      final now = DateTime.now();
      final stamp =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';
      final defaultFileName = 'AniFlix_backup_$stamp.aniflix.txt';

      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Simpan Backup AniFlix',
        fileName: defaultFileName,
        bytes: Uint8List.fromList(utf8.encode(encoded)),
        mimeType: 'text/plain',
      );

      if (savedUri == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      DialogManager.showToast('Backup berhasil disimpan ke ${p.basename(savedUri.path)}');
    } catch (e) {
      DialogManager.alert('Gagal Backup', 'Terjadi kesalahan saat membuat backup:\n$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreData() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Pilih file backup (.aniflix.txt)',
        type: FileType.custom,
        allowedExtensions: ['txt', 'aniflix'],
      );
      final filePath = picked?.path;
      if (filePath == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      final raw = await File(filePath).readAsString();
      final backup = DatabaseManager.decodeBackupContent(raw);
      await DatabaseManager.instance.restoreFromBackupMap(backup);
      SyncService.instance.onExternalDataImported();

      if (mounted) {
        context.read<ThemeState>().loadFromDatabase();
        setState(_loadValues);
      }
      DialogManager.showToast('Data backup berhasil dipulihkan!');
    } catch (e) {
      DialogManager.alert(
        'Gagal Restore',
        'File backup tidak valid atau rusak:\n$e',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportQuickToDownloads() async {
    setState(() => _busy = true);
    try {
      final encoded = await DatabaseManager.instance.exportBackupBase64();
      final dir = (await getDownloadsDirectory()) ?? await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, 'aniflix_backup.aniflix.txt'));
      await file.writeAsString(encoded, flush: true);
      DialogManager.showToast('Disimpan ke ${file.path}');
    } catch (e) {
      DialogManager.showToast('Gagal menyimpan backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmClearHistory() async {
    await DialogManager.alert(
      'Hapus Semua Riwayat?',
      'Semua riwayat tontonan dan bacaan akan dihapus permanen.',
      [
        const AppDialogButton(text: 'Batal'),
        AppDialogButton(
          text: 'Hapus',
          onPress: () async {
            await DatabaseManager.instance.clearAllHistory();
            SyncService.instance.recordHistoryClearAll();
            DialogManager.showToast('Riwayat dihapus');
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.watch<ThemeState>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pengaturan'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Tampilan',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const Icon(Icons.palette_outlined),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Tema Aplikasi',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  'Pilih mode terang, gelap, atau ikuti sistem Windows',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'auto', label: Text('Sistem')),
                              ButtonSegment(value: 'light', label: Text('Terang')),
                              ButtonSegment(value: 'dark', label: Text('Gelap')),
                            ],
                            selected: {themeState.colorSchemeKey},
                            onSelectionChanged: (sel) {
                              themeState.setFromString(sel.first);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Pemutar Video & Pembaca',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(Icons.battery_std),
                          title: const Text('Tampilkan Jam & Baterai saat Fullscreen'),
                          subtitle: const Text('Menampilkan overlay waktu dan daya di pemutar video'),
                          value: _enableBatteryTimeInfo,
                          onChanged: (val) async {
                            setState(() => _enableBatteryTimeInfo = val);
                            await DatabaseManager.instance.set(
                              'enableBatteryTimeInfo',
                              val.toString(),
                            );
                            SyncService.instance.recordSettingChange(
                              'enableBatteryTimeInfo',
                              val.toString(),
                            );
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.notifications_outlined),
                          title: const Text('Info Media Sedang Diputar'),
                          subtitle: const Text(
                            'Tampilkan kontrol media (Play/Pause/Next) di Windows SMTC & tombol media keyboard',
                          ),
                          value: _enableNowPlaying,
                          onChanged: (val) async {
                            setState(() => _enableNowPlaying = val);
                            await DatabaseManager.instance.set(
                              'enableNowPlayingNotification',
                              val.toString(),
                            );
                            SyncService.instance.recordSettingChange(
                              'enableNowPlayingNotification',
                              val.toString(),
                            );
                          },
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.volume_up_outlined),
                          title: const Text('Mode Pencampuran Audio'),
                          subtitle: const Text(
                            'Mute Lain menggunakan mode eksklusif WASAPI; opsi lain menggunakan mode berbagi (shared)',
                          ),
                          trailing: DropdownButton<String>(
                            value: _audioMixingMode,
                            underline: const SizedBox.shrink(),
                            items: const [
                              DropdownMenuItem(value: 'auto', child: Text('Otomatis')),
                              DropdownMenuItem(value: 'doNotMix', child: Text('Mute Lain')),
                              DropdownMenuItem(
                                value: 'mixWithOthers',
                                child: Text('Campur (Mix with others)'),
                              ),
                              DropdownMenuItem(
                                value: 'duckOthers',
                                child: Text('Kecilkan Lain (Duck others)'),
                              ),
                            ],
                            onChanged: (val) async {
                              if (val == null) return;
                              setState(() => _audioMixingMode = val);
                              await DatabaseManager.instance.set('audioMixingMode', val);
                              SyncService.instance.recordSettingChange('audioMixingMode', val);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Upscaling Video (GPU)',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          leading: Icon(
                            Icons.memory,
                            color: (_gpuInfo?.hasNvidiaRtx ?? false)
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          title: const Text('Status GPU'),
                          subtitle: _loadingGpu
                              ? const Text('Mendeteksi GPU...')
                              : Text(
                                  'GPU Aktif: ${(_gpuInfo?.primaryAdapterName ?? '').isEmpty ? 'Tidak diketahui' : _gpuInfo!.primaryAdapterName}\n'
                                  '${(_gpuInfo?.hasNvidiaRtx ?? false) ? 'NVIDIA RTX Terdeteksi: ${_gpuInfo!.rtxAdapterName}' : 'GPU NVIDIA RTX tidak terdeteksi - VSR dinonaktifkan'}',
                                ),
                          isThreeLine: !_loadingGpu,
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Mode Upscaling Video',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'NVIDIA RTX VSR hanya tersedia pada GPU RTX; Anime4K dapat digunakan di semua GPU.',
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              SegmentedButton<String>(
                                segments: [
                                  const ButtonSegment(
                                    value: 'off',
                                    label: Text('Nonaktif'),
                                  ),
                                  ButtonSegment(
                                    value: 'nvidia_vsr',
                                    label: const Text('NVIDIA RTX VSR'),
                                    enabled: _gpuInfo?.hasNvidiaRtx ?? false,
                                  ),
                                  const ButtonSegment(
                                    value: 'anime4k',
                                    label: Text('Anime4K'),
                                  ),
                                ],
                                selected: {_videoUpscalerMode},
                                onSelectionChanged: (sel) {
                                  _onUpscalerModeChanged(sel.first);
                                },
                              ),
                            ],
                          ),
                        ),
                        if (_videoUpscalerMode == 'nvidia_vsr') ...[
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.aspect_ratio),
                            title: const Text('Faktor Skala VSR'),
                            subtitle: Text(
                              VideoUpscaleService.instance.vsrScaleLabel(_vsrScaleFactor),
                            ),
                            trailing: DropdownButton<String>(
                              value: _vsrScaleFactor,
                              underline: const SizedBox.shrink(),
                              items: const [
                                DropdownMenuItem(value: 'auto', child: Text('Otomatis')),
                                DropdownMenuItem(value: '1.5', child: Text('1.5x')),
                                DropdownMenuItem(value: '2.0', child: Text('2.0x')),
                              ],
                              onChanged: (val) async {
                                if (val == null) return;
                                setState(() => _vsrScaleFactor = val);
                                await DatabaseManager.instance.set('vsrScaleFactor', val);
                              },
                            ),
                          ),
                          const Divider(height: 1),
                          SwitchListTile(
                            secondary: const Icon(Icons.swap_horiz),
                            title: const Text('Auto-Switch ke GPU Dedicated RTX'),
                            subtitle: const Text(
                              'Otomatis atur preferensi GPU Windows ke High Performance untuk AniFlix',
                            ),
                            value: _vsrAutoSwitchGpu,
                            onChanged: (val) async {
                              setState(() => _vsrAutoSwitchGpu = val);
                              await DatabaseManager.instance.set(
                                'vsrAutoSwitchGpu',
                                val.toString(),
                              );
                              await VideoUpscaleService.instance.setHighPerformanceGpu(val);
                              final refreshed = await VideoUpscaleService.instance
                                  .getGpuInfo(forceRefresh: true);
                              if (!mounted) return;
                              setState(() => _gpuInfo = refreshed);
                            },
                          ),
                          if ((_gpuInfo?.hasNvidiaRtx ?? false) &&
                              !(_gpuInfo?.isRunningOnRtx ?? false))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: Colors.amber.withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'AniFlix saat ini berjalan di ${_gpuInfo!.primaryAdapterName}. '
                                      'Preferensi GPU Windows telah disetel ke High Performance (${_gpuInfo!.rtxAdapterName}). '
                                      'Restart aplikasi agar pemrosesan berpindah ke GPU RTX.',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 10),
                                    FilledButton.tonalIcon(
                                      onPressed: () async {
                                        await VideoUpscaleService.instance.restartApp();
                                      },
                                      icon: const Icon(Icons.restart_alt),
                                      label: const Text('Restart Aplikasi'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                            child: Text(
                              'Pastikan RTX Video Super Resolution sudah diaktifkan di NVIDIA Control Panel / NVIDIA App.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                        if (_videoUpscalerMode == 'anime4k') ...[
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.auto_awesome),
                            title: const Text('Preset Anime4K'),
                            subtitle: Text(
                              VideoUpscaleService.instance.anime4kPresetLabel(_anime4kPreset),
                            ),
                            trailing: DropdownButton<String>(
                              value: _anime4kPreset,
                              underline: const SizedBox.shrink(),
                              items: const [
                                DropdownMenuItem(
                                  value: 'mode_a_fast',
                                  child: Text('Mode A (Fast)'),
                                ),
                                DropdownMenuItem(
                                  value: 'mode_b_fast',
                                  child: Text('Mode B (Fast)'),
                                ),
                                DropdownMenuItem(
                                  value: 'mode_c_fast',
                                  child: Text('Mode C (Fast)'),
                                ),
                                DropdownMenuItem(
                                  value: 'mode_a_hq',
                                  child: Text('Mode A (HQ)'),
                                ),
                                DropdownMenuItem(
                                  value: 'mode_b_hq',
                                  child: Text('Mode B (HQ)'),
                                ),
                                DropdownMenuItem(
                                  value: 'mode_c_hq',
                                  child: Text('Mode C (HQ)'),
                                ),
                              ],
                              onChanged: (val) async {
                                if (val == null) return;
                                setState(() => _anime4kPreset = val);
                                await DatabaseManager.instance.set('anime4kPreset', val);
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Unduhan',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: const Text('Folder Unduhan Default'),
                          subtitle: Text(
                            _downloadDirPath.isEmpty ? 'Memuat...' : _downloadDirPath,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            children: [
                              OutlinedButton(
                                onPressed: _pickDownloadFolder,
                                child: const Text('Ubah'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  await DownloadService.instance.setCustomDownloadsFolder(null);
                                  await _loadDownloadFolder();
                                  DialogManager.showToast('Folder unduhan direset ke default');
                                },
                                child: const Text('Reset'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.queue_outlined),
                          title: const Text('Batas Unduhan Bersamaan'),
                          subtitle: const Text('Jumlah maksimum unduhan aktif dalam antrean'),
                          trailing: DropdownButton<int>(
                            value: _maxConcurrentDownloads.clamp(1, 5),
                            underline: const SizedBox.shrink(),
                            items: const [
                              DropdownMenuItem(value: 1, child: Text('1 tugas')),
                              DropdownMenuItem(value: 2, child: Text('2 tugas')),
                              DropdownMenuItem(value: 3, child: Text('3 tugas')),
                              DropdownMenuItem(value: 4, child: Text('4 tugas')),
                              DropdownMenuItem(value: 5, child: Text('5 tugas')),
                            ],
                            onChanged: (val) async {
                              if (val == null) return;
                              setState(() => _maxConcurrentDownloads = val);
                              await DownloadService.instance.setMaxConcurrentDownloads(val);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  const SyncSettingsSection(),
                  const SizedBox(height: 18),
                  Text(
                    'Cadangan & Pemulihan (.aniflix.txt)',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'File backup kompatibel penuh dengan AniFlix Mobile (Riwayat, Tonton Nanti, Riwayat Pencarian, & Pengaturan).',
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: _busy ? null : _backupData,
                                icon: const Icon(Icons.save_alt),
                                label: const Text('Ekspor Backup...'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _exportQuickToDownloads,
                                icon: const Icon(Icons.download),
                                label: const Text('Simpan Cepat ke Downloads'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: _busy ? null : _restoreData,
                                icon: const Icon(Icons.restore),
                                label: const Text('Pulihkan dari Backup...'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Pemeliharaan Data',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.search_off),
                          title: const Text('Hapus Riwayat Pencarian'),
                          onTap: () async {
                            await DatabaseManager.instance.set('searchHistory', '[]');
                            SyncService.instance.recordSearchClearAll();
                            DialogManager.showToast('Riwayat pencarian dihapus');
                          },
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.delete_forever, color: theme.colorScheme.error),
                          title: Text(
                            'Hapus Semua Riwayat Tonton & Baca',
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                          onTap: _confirmClearHistory,
                        ),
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
