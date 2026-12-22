import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Saves [bytes] to the visitor's device as [name].
void saveToVisitor(String name, Uint8List bytes) {
  final url = web.URL.createObjectURL(
    web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/octet-stream'),
    ),
  );
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body!.append(anchor);
  anchor
    ..click()
    ..remove();
  // Not revoked at once: some browsers start reading after click() returns.
  Future<void>.delayed(
    const Duration(minutes: 1),
    () => web.URL.revokeObjectURL(url),
  );
}
