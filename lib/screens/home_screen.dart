import 'dart:async';

import 'package:aniflix/constants/app_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../services/download_service.dart';
import '../services/sync_service.dart';
import '../state/theme_state.dart';
import '../widgets/download_manager_sheet.dart';
import 'home/anime_list_tab.dart';
import 'home/saya_tab.dart';
import 'home/search_tab.dart';
import 'home/utils_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver, WindowListener {
  int _selectedIndex = 0;
  bool? _manualSidebarExpanded;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    unawaited(SyncService.instance.onAppForeground());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(SyncService.instance.onAppForeground());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      unawaited(SyncService.instance.onAppBackground());
    }
  }

  @override
  void onWindowFocus() {
    unawaited(SyncService.instance.onAppForeground());
  }

  @override
  void onWindowBlur() {
    unawaited(SyncService.instance.onAppBackground());
  }

  @override
  void onWindowClose() {
    unawaited(SyncService.instance.onAppBackground());
  }

  static const _tabs = [
    AnimeListTab(),
    SearchTab(),
    SayaTab(),
    UtilsTab(),
  ];

  static const List<({IconData icon, IconData activeIcon, String label, String shortcut})>
      _navItems = [
    (
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Beranda',
      shortcut: 'Ctrl+1',
    ),
    (
      icon: Icons.search_outlined,
      activeIcon: Icons.search_rounded,
      label: 'Pencarian',
      shortcut: 'Ctrl+2',
    ),
    (
      icon: Icons.video_library_outlined,
      activeIcon: Icons.video_library_rounded,
      label: 'Koleksi Saya',
      shortcut: 'Ctrl+3',
    ),
    (
      icon: Icons.tune_outlined,
      activeIcon: Icons.tune_rounded,
      label: 'Utilitas',
      shortcut: 'Ctrl+4',
    ),
  ];

  void _cycleTheme(ThemeState themeState) {
    final next = switch (themeState.colorSchemeKey) {
      'auto' => 'dark',
      'dark' => 'light',
      _ => 'auto',
    };
    themeState.setFromString(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 760;
    final isExpanded = _manualSidebarExpanded ?? (width >= 1120);
    final isDark = theme.brightness == Brightness.dark;
    final sidebarBg = isDark ? const Color(0xFF16161B) : const Color(0xFFEBECEF);
    final themeState = context.watch<ThemeState>();

    final body = IndexedStack(
      index: _selectedIndex,
      children: _tabs,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            setState(() => _selectedIndex = 0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            setState(() => _selectedIndex = 1),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            setState(() => _selectedIndex = 1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            setState(() => _selectedIndex = 2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
            setState(() => _selectedIndex = 3),
      },
      child: Focus(
        autofocus: true,
        child: isDesktop
            ? Scaffold(
                body: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      width: isExpanded ? 224 : 72,
                      decoration: BoxDecoration(
                        color: sidebarBg,
                        border: Border(
                          right: BorderSide(
                            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              isExpanded ? 16 : 12,
                              16,
                              isExpanded ? 12 : 12,
                              12,
                            ),
                            child: Row(
                              mainAxisAlignment: isExpanded
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: Image.asset(
                                    'assets/app_icon.png',
                                    width: 34,
                                    height: 34,
                                    errorBuilder: (_, _, _) => Icon(
                                      Icons.play_circle_fill,
                                      size: 32,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                if (isExpanded) ...[
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'AniFlix',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.2,
                                          ),
                                        ),
                                        Text(
                                          AppInfo.displayVersion,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: theme.colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Expanded(
                            child: ListView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              itemCount: _navItems.length,
                              itemBuilder: (context, idx) {
                                final item = _navItems[idx];
                                final selected = _selectedIndex == idx;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Tooltip(
                                    message: '${item.label} (${item.shortcut})',
                                    child: Material(
                                      color: selected
                                          ? theme.colorScheme.primaryContainer
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(10),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () => setState(() => _selectedIndex = idx),
                                        child: Container(
                                          height: 44,
                                          padding: EdgeInsets.symmetric(
                                            horizontal: isExpanded ? 12 : 0,
                                          ),
                                          child: Row(
                                            mainAxisAlignment: isExpanded
                                                ? MainAxisAlignment.start
                                                : MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                selected ? item.activeIcon : item.icon,
                                                size: 21,
                                                color: selected
                                                    ? theme.colorScheme.onPrimaryContainer
                                                    : theme.colorScheme.onSurfaceVariant,
                                              ),
                                              if (isExpanded) ...[
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Text(
                                                    item.label,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: selected
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                      color: selected
                                                          ? theme.colorScheme.onPrimaryContainer
                                                          : theme.colorScheme.onSurface,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              children: [
                                AnimatedBuilder(
                                  animation: DownloadService.instance,
                                  builder: (context, _) {
                                    final active = DownloadService.instance.activeCount;
                                    final total = DownloadService.instance.tasks.length;
                                    return Tooltip(
                                      message: active > 0
                                          ? 'Manajer Unduhan ($active aktif)'
                                          : 'Manajer Unduhan',
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () => showDownloadManagerDialog(context),
                                        child: Container(
                                          height: 40,
                                          padding: EdgeInsets.symmetric(
                                            horizontal: isExpanded ? 12 : 0,
                                          ),
                                          child: Row(
                                            mainAxisAlignment: isExpanded
                                                ? MainAxisAlignment.start
                                                : MainAxisAlignment.center,
                                            children: [
                                              Badge(
                                                isLabelVisible: active > 0,
                                                label: Text('$active'),
                                                child: Icon(
                                                  Icons.download_for_offline_outlined,
                                                  size: 19,
                                                  color: active > 0
                                                      ? theme.colorScheme.primary
                                                      : theme.colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                              if (isExpanded) ...[
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Text(
                                                    active > 0
                                                        ? 'Unduhan ($active aktif)'
                                                        : (total > 0
                                                            ? 'Unduhan ($total)'
                                                            : 'Unduhan'),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: active > 0
                                                          ? FontWeight.w600
                                                          : FontWeight.normal,
                                                      color: active > 0
                                                          ? theme.colorScheme.primary
                                                          : theme.colorScheme.onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(height: 4),
                                Tooltip(
                                  message: 'Tema: ${themeState.colorSchemeKey.toUpperCase()}',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => _cycleTheme(themeState),
                                    child: Container(
                                      height: 40,
                                      padding: EdgeInsets.symmetric(
                                        horizontal: isExpanded ? 12 : 0,
                                      ),
                                      child: Row(
                                        mainAxisAlignment: isExpanded
                                            ? MainAxisAlignment.start
                                            : MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            switch (themeState.colorSchemeKey) {
                                              'dark' => Icons.dark_mode_outlined,
                                              'light' => Icons.light_mode_outlined,
                                              _ => Icons.brightness_auto_outlined,
                                            },
                                            size: 19,
                                            color: theme.colorScheme.onSurfaceVariant,
                                          ),
                                          if (isExpanded) ...[
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                switch (themeState.colorSchemeKey) {
                                                  'dark' => 'Tema Gelap',
                                                  'light' => 'Tema Terang',
                                                  _ => 'Tema Sistem',
                                                },
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: theme.colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Tooltip(
                                  message: isExpanded ? 'Ciutkan Sidebar' : 'Perluas Sidebar',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => setState(() => _manualSidebarExpanded = !isExpanded),
                                    child: Container(
                                      height: 38,
                                      padding: EdgeInsets.symmetric(
                                        horizontal: isExpanded ? 12 : 0,
                                      ),
                                      child: Row(
                                        mainAxisAlignment: isExpanded
                                            ? MainAxisAlignment.start
                                            : MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            isExpanded
                                                ? Icons.keyboard_double_arrow_left_rounded
                                                : Icons.keyboard_double_arrow_right_rounded,
                                            size: 20,
                                            color: theme.colorScheme.onSurfaceVariant,
                                          ),
                                          if (isExpanded) ...[
                                            const SizedBox(width: 12),
                                            Text(
                                              'Ciutkan Panel',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color: theme.colorScheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: body),
                  ],
                ),
              )
            : Scaffold(
                body: body,
                bottomNavigationBar: NavigationBar(
                  backgroundColor: sidebarBg,
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  destinations: _navItems
                      .map(
                        (item) => NavigationDestination(
                          icon: Icon(item.icon),
                          selectedIcon: Icon(item.activeIcon),
                          label: item.label,
                        ),
                      )
                      .toList(),
                ),
              ),
      ),
    );
  }
}
