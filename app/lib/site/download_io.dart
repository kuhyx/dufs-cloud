/// Only the public browser build downloads this way.
library;

import 'dart:typed_data';

/// Unreachable off the web.
void saveToVisitor(String name, Uint8List bytes) =>
    throw UnsupportedError('downloads are browser-only');
