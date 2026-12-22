/// libmpv calls, on the platforms where media_kit plays through it.
library;

import 'package:media_kit/media_kit.dart';

/// Sets the libmpv [options] on [player].
Future<void> setMpvOptions(Player player, Map<String, String> options) async {
  final native = player.platform! as NativePlayer;
  for (final MapEntry(:key, :value) in options.entries) {
    await native.setProperty(key, value);
  }
}

/// Reads libmpv property [name] of [player].
Future<String> readMpvProperty(Player player, String name) =>
    (player.platform! as NativePlayer).getProperty(name);

/// Runs [command] on [player]; false when the player is already disposed.
Future<bool> runMpvCommand(Player player, List<String> command) async {
  final native = player.platform! as NativePlayer;
  if (native.disposed) return false;
  await native.command(command);
  return true;
}
