import 'package:flutter/material.dart';

import '../services/database_manager.dart';
import '../services/sync_service.dart';

class ThemeState extends ChangeNotifier {
  ThemeMode _mode = ThemeMode.system;

  ThemeMode get mode => _mode;

  String get colorSchemeKey {
    return switch (_mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'auto',
    };
  }

  void loadFromDatabase() {
    final val = DatabaseManager.instance.getSync('colorScheme') ?? 'auto';
    setFromString(val, persist: false);
  }

  Future<void> setFromString(String value, {bool persist = true}) async {
    _mode = switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    if (persist) {
      await DatabaseManager.instance.set('colorScheme', value);
      SyncService.instance.recordSettingChange('colorScheme', value);
    }
    notifyListeners();
  }
}
