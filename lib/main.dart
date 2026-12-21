import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'screens/attention/error_screen.dart';
import 'screens/connect_screen.dart';
import 'screens/watch_read/cbz_reader_screen.dart';
import 'state/app_overlays.dart';
import 'state/home_state.dart';
import 'state/theme_state.dart';
import 'theme/material_theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  await windowManager.ensureInitialized();
  const windowOptions = WindowOptions(
    size: Size(1240, 780),
    minimumSize: Size(800, 580),
    center: true,
    title: 'AniFlix',
    titleBarStyle: TitleBarStyle.normal,
  );
  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  String? initialCbzPath;
  for (final arg in args) {
    final trimmed = arg.trim();
    if (trimmed.toLowerCase().endsWith('.cbz') && await File(trimmed).exists()) {
      initialCbzPath = trimmed;
      break;
    }
  }

  if (Platform.isWindows) {
    const MethodChannel('aniflix/app_instance').setMethodCallHandler((call) async {
      if (call.method == 'openCbz') {
        final rawPath = call.arguments?.toString().trim();
        if (rawPath != null &&
            rawPath.toLowerCase().endsWith('.cbz') &&
            await File(rawPath).exists()) {
          final nav = DialogManager.navigatorKey.currentState;
          nav?.push(
            MaterialPageRoute<void>(
              builder: (_) => CbzReaderScreen(filePath: rawPath),
            ),
          );
        }
      }
    });
  }

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return ErrorScreen(
      error: details.exception,
      stackTrace: details.stack,
    );
  };

  runApp(AniFlixApp(initialCbzPath: initialCbzPath));
}

class AniFlixApp extends StatelessWidget {
  final String? initialCbzPath;

  const AniFlixApp({super.key, this.initialCbzPath});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => HomeState()),
        ChangeNotifierProvider(create: (_) => ThemeState()),
      ],
      child: Consumer<ThemeState>(
        builder: (context, themeState, _) {
          return MaterialApp(
            title: 'AniFlix',
            debugShowCheckedModeBanner: false,
            navigatorKey: DialogManager.navigatorKey,
            scaffoldMessengerKey: DialogManager.messengerKey,
            themeMode: themeState.mode,
            theme: AppMaterialTheme.lightTheme(),
            darkTheme: AppMaterialTheme.darkTheme(),
            builder: (context, child) {
              return AppOverlaysHost(
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: ConnectScreen(initialCbzPath: initialCbzPath),
          );
        },
      ),
    );
  }
}
