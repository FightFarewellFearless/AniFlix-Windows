import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class CbzService {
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

  /// Extracts a `.cbz` archive into a clean temp folder and returns sorted image paths.
  static Future<List<String>> extractCbz(String filePath) async {
    await cleanCbzDir();
    final dir = await getCbzDir();
    await dir.create(recursive: true);

    final bytes = await File(filePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final List<String> imageFiles = [];
    for (final file in archive) {
      if (!file.isFile) continue;
      final lower = file.name.toLowerCase();
      if (!(lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.gif') ||
          lower.endsWith('.bmp'))) {
        continue;
      }

      // Flatten relative path safely inside dir.
      final safeRel = file.name.replaceAll('\\', '/').split('/').where((s) => s != '..').join('_');
      final outPath = p.join(dir.path, safeRel);
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(file.content as List<int>);
      imageFiles.add(outPath);
    }

    imageFiles.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return imageFiles;
  }
}
