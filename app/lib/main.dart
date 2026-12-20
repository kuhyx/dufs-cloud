import 'dart:async';

import 'package:dufs_client/screens/browser_screen.dart';
import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/auto_move_task.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Loads libmpv, which backs VideoScreen (see services/app_player.dart).
  MediaKit.ensureInitialized();
  final settings = await Settings.load();
  runApp(DufsApp(settings: settings));
  // Phone media to the cloud every 15 minutes, app open or not.
  unawaited(startAutoMove(AutoMovePrefs(settings.prefs)));
}

/// Root widget of the dufs mobile client.
class DufsApp extends StatelessWidget {
  /// Creates the app with the loaded [settings].
  const DufsApp({required this.settings, super.key});

  /// Persisted connection settings.
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cloud',
      debugShowCheckedModeBanner: false,
      builder: hideTooltips,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      home: BrowserScreen(settings: settings),
    );
  }
}
