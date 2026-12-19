import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class CbzMemoryPage {
  final String name;
  final Uint8List bytes;

  const CbzMemoryPage({
    required this.name,
    required this.bytes,
  });
}

class CbzService {
  static bool _isSupportedImageName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp');
  }

  static Future<Directory> getCbzDir() async {
    final temp = await getTemporaryDirectory();
    return Directory(p.join(temp.path, 'aniflix_cbz'));
  }

  static Future<void> cleanCbzDir() async {
    final dir = await getCbzDir();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Decodes a `.cbz` archive directly into memory without extracting image files
  /// to `%TEMP%\aniflix_cbz`, avoiding unnecessary SSD writes.
  static Future<List<CbzMemoryPage>> readCbzInMemory(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final pages = <CbzMemoryPage>[];
    for (final file in archive) {
      if (!file.isFile || !_isSupportedImageName(file.name)) continue;
      final safeRel = file.name
          .replaceAll('\\', '/')
          .split('/')
          .where((s) => s != '..')
          .join('_');
      pages.add(
        CbzMemoryPage(
          name: safeRel,
          bytes: file.content,
        ),
      );
    }

    pages.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return pages;
  }

  /// Legacy disk-based extractor preserved for external callers if needed.
  static Future<List<String>> extractCbz(String filePath) async {
    await cleanCbzDir();
    final dir = await getCbzDir();
    await dir.create(recursive: true);

    final pages = await readCbzInMemory(filePath);
    final imageFiles = <String>[];
    for (final page in pages) {
      final outPath = p.join(dir.path, page.name);
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(page.bytes);
      imageFiles.add(outPath);
    }
    return imageFiles;
  }
}
