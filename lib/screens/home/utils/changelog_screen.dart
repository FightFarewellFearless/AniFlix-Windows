import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../../constants/app_info.dart';

class ChangelogScreen extends StatefulWidget {
  const ChangelogScreen({super.key});

  @override
  State<ChangelogScreen> createState() => _ChangelogScreenState();
}

class _ChangelogScreenState extends State<ChangelogScreen> {
  String _markdown = '';
  bool _loading = true;
  bool _fromOnline = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    for (final branch in const ['main', 'master']) {
      try {
        final res = await http
            .get(
              Uri.parse(
                'https://raw.githubusercontent.com/${AppInfo.githubOwner}/${AppInfo.githubRepo}/refs/heads/$branch/CHANGELOG.md',
              ),
            )
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200 && res.body.trim().isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _markdown = res.body;
            _fromOnline = true;
            _loading = false;
          });
          return;
        }
      } catch (_) {}
    }

    final local = await rootBundle.loadString('assets/CHANGELOG.md');
    if (!mounted) return;
    setState(() {
      _markdown = local;
      _fromOnline = false;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Changelog'),
        actions: [
          if (!_loading)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Chip(
                  label: Text(_fromOnline ? 'Online' : 'Lokal'),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Markdown(
                  data: _markdown,
                  selectable: true,
                  padding: const EdgeInsets.all(24),
                  onTapLink: (_, href, _) {
                    if (href != null) {
                      launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
                    }
                  },
                ),
              ),
            ),
    );
  }
}
