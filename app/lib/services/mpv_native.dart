/// The libmpv-only calls of the player; a browser has no libmpv behind it.
library;

export 'mpv_native_web.dart' if (dart.library.io) 'mpv_native_io.dart';
