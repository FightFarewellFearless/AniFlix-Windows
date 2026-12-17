import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../../state/app_overlays.dart';
import '../../../widgets/network_image_box.dart';

class SearchByImageScreen extends StatefulWidget {
  const SearchByImageScreen({super.key});

  @override
  State<SearchByImageScreen> createState() => _SearchByImageScreenState();
}

class _SearchByImageScreenState extends State<SearchByImageScreen> {
  String? _selectedPath;
  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _results = [];

  Future<void> _pickAndSearch() async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Pilih screenshot anime',
        type: FileType.image,
      );
      final path = picked?.path;
      if (path == null) return;

      setState(() {
        _selectedPath = path;
        _loading = true;
        _error = null;
        _results = [];
      });

      final req = http.MultipartRequest(
        'POST',
        Uri.parse('https://api.trace.moe/search?anilistInfo'),
      );
      req.files.add(await http.MultipartFile.fromPath('image', path));

      final streamed = await req.send().timeout(const Duration(seconds: 30));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode != 200) {
        throw Exception('HTTP ${streamed.statusCode}: $body');
      }

      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final err = decoded['error'] as String?;
      if (err != null && err.isNotEmpty) {
        throw Exception(err);
      }

      final rawResults = (decoded['result'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      if (!mounted) return;
      setState(() {
        _results = rawResults;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _formatSeconds(num? seconds) {
    if (seconds == null) return '00:00';
    final s = seconds.floor();
    final mins = (s ~/ 60).toString().padLeft(2, '0');
    final rem = (s % 60).toString().padLeft(2, '0');
    return '$mins:$rem';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cari Anime Dari Gambar'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        if (_selectedPath != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(_selectedPath!),
                              width: 140,
                              height: 88,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 16),
                        ] else ...[
                          Container(
                            width: 140,
                            height: 88,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.image_outlined, size: 40),
                          ),
                          const SizedBox(width: 16),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Didukung oleh Trace.moe',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _selectedPath ?? 'Pilih tangkapan layar adegan anime (PNG/JPG/WEBP).',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                onPressed: _loading ? null : _pickAndSearch,
                                icon: const Icon(Icons.upload_file),
                                label: Text(_selectedPath == null ? 'Pilih Gambar' : 'Pilih Gambar Lain'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_loading)
                  const Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('Mencocokkan adegan anime...'),
                        ],
                      ),
                    ),
                  )
                else if (_error != null)
                  Expanded(
                    child: Center(
                      child: Text(
                        'Gagal mencari: $_error',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  )
                else if (_results.isEmpty)
                  Expanded(
                    child: Center(
                      child: Text(
                        _selectedPath == null
                            ? 'Belum ada gambar dipilih.'
                            : 'Tidak ditemukan hasil yang cocok.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = _results[index];
                        final anilist = item['anilist'] as Map<String, dynamic>?;
                        final titleMap = anilist?['title'] as Map<String, dynamic>?;
                        final title = titleMap?['english']?.toString().trim().isNotEmpty == true
                            ? titleMap!['english'].toString()
                            : (titleMap?['romaji']?.toString() ??
                                item['filename']?.toString() ??
                                'Tidak diketahui');
                        final nativeTitle = titleMap?['native']?.toString();
                        final similarity =
                            (((item['similarity'] as num?) ?? 0) * 100).toStringAsFixed(1);
                        final episode = item['episode'];
                        final from = _formatSeconds(item['from'] as num?);
                        final to = _formatSeconds(item['to'] as num?);
                        final imagePreview = item['image']?.toString() ?? '';
                        final videoPreview = item['video']?.toString();
                        final isAdult = anilist?['isAdult'] == true;

                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 170,
                                    height: 98,
                                    child: NetworkImageBox(
                                      url: imagePreview,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              title,
                                              style: theme.textTheme.titleMedium?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          if (isAdult)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: theme.colorScheme.errorContainer,
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '18+',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: theme.colorScheme.onErrorContainer,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (nativeTitle != null && nativeTitle.isNotEmpty)
                                        Text(
                                          nativeTitle,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 12,
                                        runSpacing: 4,
                                        children: [
                                          Text('Kemiripan: $similarity%'),
                                          if (episode != null) Text('Episode: $episode'),
                                          Text('Waktu: $from - $to'),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        children: [
                                          OutlinedButton.icon(
                                            onPressed: () {
                                              Clipboard.setData(ClipboardData(text: title));
                                              DialogManager.showToast('Judul disalin ke clipboard');
                                            },
                                            icon: const Icon(Icons.copy, size: 16),
                                            label: const Text('Salin Judul'),
                                          ),
                                          if (videoPreview != null && videoPreview.isNotEmpty)
                                            FilledButton.tonalIcon(
                                              onPressed: () => launchUrl(
                                                Uri.parse(videoPreview),
                                                mode: LaunchMode.externalApplication,
                                              ),
                                              icon: const Icon(Icons.play_arrow, size: 16),
                                              label: const Text('Lihat Cuplikan'),
                                            ),
                                        ],
                                      ),
                                    ],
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
          ),
        ),
      ),
    );
  }
}
