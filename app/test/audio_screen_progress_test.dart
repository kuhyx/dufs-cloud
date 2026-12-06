import 'package:dufs_client/screens/audio_screen.dart';
import 'package:dufs_client/services/playback_tracker.dart';

import 'support/progress_screen_cases.dart';

void main() {
  progressScreenCases(
    (server, player) => AudioScreen(
      client: server.client,
      path: '/Music/a song.mp3',
      progressPath: '/Music/a song.mp3',
      title: 'a song.mp3',
      playerFactory: () => player,
      flashFor: const Duration(milliseconds: 100),
    ),
    progressFile: '/.progress/Music/a%20song.mp3.json',
    title: 'a song.mp3',
  );
}
