/// Starts the public browser build (`siteApp`).
library;

export 'site_boot_io.dart' if (dart.library.js_interop) 'site_boot_web.dart';
