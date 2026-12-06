import 'package:dufs_client/screens/video_screen.dart';
import 'package:dufs_client/services/playback_tracker.dart';

import 'support/progress_screen_cases.dart';

void main() {
  // The stream comes from a proxy remux; progress stays keyed on the original.
  progressScreenCases(
    (server, player) => VideoScreen(
      client: server.client,
      path: '/.proxies/My clip.mkv.app.mkv',
      progressPath: '/My clip.mkv',
      title: 'My clip.mkv',
      playerFactory: () => player,
      flashFor: const Duration(milliseconds: 100),
    ),
    progressFile: '/.progress/My%20clip.mkv.json',
    title: 'My clip.mkv',
  );
}
