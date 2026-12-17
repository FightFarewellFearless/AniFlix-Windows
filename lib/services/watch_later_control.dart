import 'dart:convert';

import '../models/watch_later.dart';
import 'database_manager.dart';

class WatchLaterControl {
  static Future<void> add(WatchLaterItem item) async {
    final db = DatabaseManager.instance;
    final raw = db.getSync('watchLater') ?? '[]';
    final List<WatchLaterItem> list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    list.insert(0, item);
    await db.set('watchLater', jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  static Future<void> deleteAt(int index) async {
    final db = DatabaseManager.instance;
    final raw = db.getSync('watchLater') ?? '[]';
    final List<WatchLaterItem> list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => WatchLaterItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    if (index >= 0 && index < list.length) {
      list.removeAt(index);
      await db.set('watchLater', jsonEncode(list.map((e) => e.toJson()).toList()));
    }
  }
}
