/// A browser plays with its own <video>: there is no libmpv to talk to.
library;

import 'package:media_kit/media_kit.dart';

/// Nothing to set in a browser.
Future<void> setMpvOptions(Player player, Map<String, String> options) async {}

/// No properties in a browser.
Future<String> readMpvProperty(Player player, String name) async => '';

/// No commands in a browser.
Future<bool> runMpvCommand(Player player, List<String> command) async => false;
