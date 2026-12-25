import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../services/sync_crypto.dart';
import '../services/sync_merge.dart';
import '../services/sync_service.dart';
import '../state/app_overlays.dart';

String _formatLastSync(int? timestamp) {
  if (timestamp == null) return 'Belum pernah disinkronkan';
  return DateFormat('dd MMMM yyyy, HH:mm')
      .format(DateTime.fromMillisecondsSinceEpoch(timestamp));
}

String _formatCountdown(int expiresAt, int nowMs) {
  final remainingSec = ((expiresAt - nowMs) / 1000).ceil().clamp(0, 9999);
  final min = remainingSec ~/ 60;
  final sec = remainingSec % 60;
  return '$min:${sec.toString().padLeft(2, '0')}';
}

Future<void> showSyncHostPairingDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _HostPairingDialog(),
  );
}

Future<void> showSyncJoinPairingDialog(BuildContext context) async {
  final preview = await showDialog<PairingConflictPreview?>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _JoinPairingDialog(),
  );
  if (preview == null || !context.mounted) return;
  await showSyncInitialConflictDialog(context, preview);
}

Future<void> showSyncInitialConflictDialog(
  BuildContext context,
  PairingConflictPreview preview,
) async {
  final theme = Theme.of(context);
  bool busy = false;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> pick(InitialSyncChoice choice) async {
          setState(() => busy = true);
          final result = await SyncService.instance.completePairingJoin(preview, choice);
          if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
          if (result.ok) {
            DialogManager.showToast(
              'Tertaut. ${result.historyCount} riwayat dan ${result.watchLaterCount} tonton nanti tersedia.',
            );
          } else {
            DialogManager.showToast(
              result.errorMessage ?? 'Gagal menyelesaikan sinkronisasi awal.',
            );
          }
        }

        return AlertDialog(
          title: const Text('Pilih Data Awal'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Kedua perangkat sudah menyimpan data. Pilih cara menggabungkannya:',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Perangkat ini: ${preview.localCounts.historyCount} riwayat, ${preview.localCounts.watchLaterCount} tonton nanti',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Ruang sync: ${preview.remoteCounts.historyCount} riwayat, ${preview.remoteCounts.watchLaterCount} tonton nanti',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: busy ? null : () => pick(InitialSyncChoice.merge),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  child: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Gabungkan Data (Disarankan)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: busy ? null : () => pick(InitialSyncChoice.useRemote),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  child: const Text('Gunakan Data Ruang Sync'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: busy ? null : () => pick(InitialSyncChoice.useLocal),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  child: const Text('Gunakan Data Perangkat Ini'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _HostPairingDialog extends StatefulWidget {
  const _HostPairingDialog();

  @override
  State<_HostPairingDialog> createState() => _HostPairingDialogState();
}

class _HostPairingDialogState extends State<_HostPairingDialog> {
  HostPairingSession? _session;
  bool _loading = true;
  String? _error;
  int _nowTick = DateTime.now().millisecondsSinceEpoch;
  Timer? _tickTimer;
  Timer? _pollTimer;
  bool _claimed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _createSession();
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _pollTimer?.cancel();
    final session = _session;
    if (session != null && !_claimed) {
      unawaited(SyncService.instance.cancelPairingSession(session.pairingId));
    }
    super.dispose();
  }

  Future<void> _createSession() async {
    _tickTimer?.cancel();
    _pollTimer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
      _session = null;
      _claimed = false;
    });
    try {
      final session = await SyncService.instance.createPairingSession();
      if (!mounted) {
        unawaited(SyncService.instance.cancelPairingSession(session.pairingId));
        return;
      }
      setState(() {
        _session = session;
        _loading = false;
        _nowTick = DateTime.now().millisecondsSinceEpoch;
      });
      _startTimers(session);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startTimers(HostPairingSession session) {
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _nowTick = DateTime.now().millisecondsSinceEpoch);
      }
    });
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) async {
      if (!mounted || _claimed) return;
      try {
        final state = await SyncService.instance.pollPairingStatus(session.pairingId);
        if (!mounted || _claimed) return;
        if (state == 'claimed') {
          _claimed = true;
          _tickTimer?.cancel();
          _pollTimer?.cancel();
          Navigator.of(context).pop();
          DialogManager.showToast('Perangkat berhasil tertaut. Menyinkronkan data...');
          unawaited(SyncService.instance.syncNow());
        } else if (state == 'expired') {
          _tickTimer?.cancel();
          _pollTimer?.cancel();
          setState(() => _error = 'Kode pairing kedaluwarsa. Buat kode baru untuk menautkan perangkat.');
        }
      } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session;
    final expired = session != null && _nowTick >= session.expiresAt;

    return AlertDialog(
      title: const Text('Kode Pairing Perangkat'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 14),
                    Text('Menyiapkan kode pairing...'),
                  ],
                ),
              )
            : _error != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline, size: 32, color: theme.colorScheme.error),
                      const SizedBox(height: 10),
                      Text(_error!, textAlign: TextAlign.center),
                    ],
                  )
                : session != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Masukkan kode ini di AniFlix HP atau TV.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: theme.colorScheme.outlineVariant),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SelectableText(
                                  session.formattedCode,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 28,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 2,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  tooltip: 'Salin kode pairing',
                                  icon: const Icon(Icons.copy_rounded, size: 20),
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: session.formattedCode),
                                    );
                                    DialogManager.showToast('Kode pairing disalin');
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            expired
                                ? 'Kode kedaluwarsa'
                                : 'Berlaku ${_formatCountdown(session.expiresAt, _nowTick)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: expired
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (!expired) ...[
                            const SizedBox(height: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Menunggu perangkat lain...',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      )
                    : const SizedBox.shrink(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
        if (_error != null || expired)
          FilledButton(
            onPressed: _createSession,
            child: const Text('Buat Kode Baru'),
          ),
      ],
    );
  }
}

class _JoinPairingDialog extends StatefulWidget {
  const _JoinPairingDialog();

  @override
  State<_JoinPairingDialog> createState() => _JoinPairingDialogState();
}

class _JoinPairingDialogState extends State<_JoinPairingDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final cleaned = _controller.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.length != kSyncPairingCodeLength) {
      setState(() => _error = 'Masukkan 8 karakter kode pairing.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final outcome = await SyncService.instance.previewPairingJoin(cleaned);
      if (!mounted) return;
      if (outcome.autoCompleted) {
        Navigator.of(context).pop(null);
        final res = outcome.result;
        if (res != null && res.ok) {
          DialogManager.showToast(
            'Tertaut. ${res.historyCount} riwayat dan ${res.watchLaterCount} tonton nanti disinkronkan.',
          );
        } else {
          DialogManager.showToast(res?.errorMessage ?? 'Sinkronisasi awal gagal.');
        }
      } else {
        Navigator.of(context).pop(outcome.preview);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Masukkan Kode Pairing'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Buka Pengaturan Sinkronisasi di HP atau TV, lalu ketik 8 karakter kode yang tampil.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autofocus: true,
              enabled: !_loading,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                TextInputFormatter.withFunction((_, newVal) {
                  final formatted = SyncCrypto.formatPairingCode(newVal.text);
                  return TextEditingValue(
                    text: formatted,
                    selection: TextSelection.collapsed(offset: formatted.length),
                  );
                }),
              ],
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
              ),
              decoration: InputDecoration(
                labelText: 'Kode Pairing',
                hintText: 'XXXX-XXXX',
                errorText: _error,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(null),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Tautkan Perangkat'),
        ),
      ],
    );
  }
}

class SyncSettingsSection extends StatelessWidget {
  const SyncSettingsSection({super.key});

  Future<void> _confirmUnlink(BuildContext context) async {
    await DialogManager.alert(
      'Putuskan tautan perangkat ini?',
      'Riwayat dan daftar tonton nanti di PC ini tetap tersimpan. Perangkat ini tidak akan menyinkronkan perubahan lagi sampai ditautkan kembali.',
      [
        const AppDialogButton(text: 'Batal'),
        AppDialogButton(
          text: 'Putuskan Tautan',
          onPress: () async {
            await SyncService.instance.unlink();
            DialogManager.showToast('Tautan sinkronisasi diputuskan.');
          },
        ),
      ],
    );
  }

  Future<void> _syncNow() async {
    final result = await SyncService.instance.syncNow();
    if (result.ok) {
      if (result.reseeded) {
        DialogManager.showToast('Ruang sinkronisasi dibuat ulang dan data diunggah.');
      } else if (result.upToDate) {
        DialogManager.showToast('Data sudah sinkron.');
      } else {
        DialogManager.showToast(
          'Sinkron selesai: ${result.historyCount} riwayat, ${result.watchLaterCount} tonton nanti.',
        );
      }
    } else if (result.errorMessage != null) {
      DialogManager.showToast(result.errorMessage!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sync = SyncService.instance;

    return AnimatedBuilder(
      animation: sync,
      builder: (context, _) {
        final linked = sync.isLinked;
        final isSyncing = sync.status == SyncStatus.syncing;
        final hasError = sync.status == SyncStatus.error;
        final scopes = sync.scopes;

        final statusTitle = !linked
            ? 'Belum tertaut'
            : isSyncing
                ? 'Menyinkronkan data...'
                : hasError
                    ? 'Sinkronisasi tertunda'
                    : sync.dirty
                        ? 'Ada perubahan belum diunggah'
                        : 'Tautan aktif';

        final IconData statusIcon = !linked
            ? Icons.link_off
            : hasError
                ? Icons.error_outline
                : sync.dirty
                    ? Icons.cloud_upload_outlined
                    : Icons.check_circle_outline;

        final Color statusColor = !linked
            ? theme.colorScheme.onSurfaceVariant
            : hasError
                ? theme.colorScheme.error
                : theme.colorScheme.primary;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Sinkronisasi Perangkat',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isSyncing)
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2.2),
                                ),
                              )
                            else
                              Icon(statusIcon, color: statusColor, size: 22),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    statusTitle,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    linked
                                        ? 'Terakhir sinkron: ${_formatLastSync(sync.lastSyncAt)}'
                                        : 'Tautkan AniFlix Windows dengan HP atau TV memakai kode 8 karakter tanpa membuat akun.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (hasError && sync.errorMessage != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  size: 18,
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    sync.errorMessage!,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: theme.colorScheme.onErrorContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: !linked
                              ? [
                                  FilledButton.icon(
                                    onPressed: () => showSyncHostPairingDialog(context),
                                    icon: const Icon(Icons.qr_code_2),
                                    label: const Text('Tampilkan Kode Pairing'),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => showSyncJoinPairingDialog(context),
                                    icon: const Icon(Icons.add_link),
                                    label: const Text('Masukkan Kode Pairing'),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                    ),
                                  ),
                                ]
                              : [
                                  FilledButton.icon(
                                    onPressed: isSyncing ? null : _syncNow,
                                    icon: Icon(hasError ? Icons.refresh : Icons.sync),
                                    label: Text(
                                      hasError ? 'Coba Lagi' : 'Sinkronkan Sekarang',
                                    ),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: isSyncing
                                        ? null
                                        : () => showSyncHostPairingDialog(context),
                                    icon: const Icon(Icons.add_link),
                                    label: const Text('Tautkan Perangkat Baru'),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed:
                                        isSyncing ? null : () => _confirmUnlink(context),
                                    icon: Icon(Icons.link_off, color: theme.colorScheme.error),
                                    label: Text(
                                      'Putuskan Tautan',
                                      style: TextStyle(color: theme.colorScheme.error),
                                    ),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                    ),
                                  ),
                                ],
                        ),
                      ],
                    ),
                  ),
                  if (linked) ...[
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.autorenew),
                      title: const Text('Sinkronisasi Otomatis'),
                      subtitle: const Text(
                        'Cek perubahan saat aplikasi dibuka, selesai menonton atau membaca, dan beberapa detik setelah daftar diubah',
                      ),
                      value: sync.autoSync,
                      onChanged: (val) => sync.updateAutoSync(val),
                    ),
                  ],
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      'Kategori data yang disinkronkan',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: const Text('Riwayat tonton dan baca'),
                    subtitle: const Text(
                      'Episode atau chapter terakhir, resolusi, dan posisi durasi atau halaman',
                    ),
                    value: scopes.history,
                    onChanged: linked
                        ? (val) => sync.updateScopes(scopes.copyWith(history: val))
                        : null,
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Tonton nanti'),
                    subtitle: const Text(
                      'Daftar judul yang disimpan untuk ditonton atau dibaca nanti',
                    ),
                    value: scopes.watchLater,
                    onChanged: linked
                        ? (val) => sync.updateScopes(scopes.copyWith(watchLater: val))
                        : null,
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Riwayat pencarian'),
                    subtitle: const Text('Kata kunci pencarian yang pernah dikirim'),
                    value: scopes.searchHistory,
                    onChanged: linked
                        ? (val) => sync.updateScopes(scopes.copyWith(searchHistory: val))
                        : null,
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Pengaturan umum'),
                    subtitle: const Text(
                      'Tema, mode pencampuran audio, jam dan baterai, serta info media (upscaler GPU & folder unduhan tetap lokal)',
                    ),
                    value: scopes.settings,
                    onChanged: linked
                        ? (val) => sync.updateScopes(scopes.copyWith(settings: val))
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 16,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            linked
                                ? 'Data dienkripsi di perangkat sebelum dikirim ke VortexBridge. Kode pairing berlaku 5 menit untuk satu kali pakai.'
                                : 'Pengaturan kategori dapat diubah setelah perangkat tertaut. Ruang yang tidak aktif lebih dari 30 hari dibersihkan server dan dibuat ulang otomatis.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
