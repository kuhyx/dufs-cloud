/// The browser build's PDF screen: the bundled pdf.js viewer in a frame, on a
/// `blob:` URL of the file.
library;

import 'dart:ui_web' as ui_web;

import 'package:design_system/design_system.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/widgets/page_footer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

/// Full-screen viewer of the PDF at [path].
class PdfScreen extends StatelessWidget {
  /// Shows [path] from [client] under [title].
  const PdfScreen({
    required this.client,
    required this.path,
    required this.title,
    super.key,
  });

  /// Gives the file's URL.
  final DufsClient client;

  /// Cloud path of the PDF.
  final String path;

  /// The file's name, shown under the viewer.
  final String title;

  @override
  Widget build(BuildContext context) {
    final viewer = Uri.base
        .resolve('assets/assets/pdfjs/web/viewer.html')
        .replace(queryParameters: {'file': client.fileUri(path).toString()});
    final type = 'pdf:$viewer';
    ui_web.platformViewRegistry.registerViewFactory(
      type,
      (int _) => web.HTMLIFrameElement()
        ..src = viewer.toString()
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%',
    );
    // The footer keeps the floating back button off the frame, which would
    // swallow its clicks.
    return AppPage(
      name: title,
      body: Column(
        children: [
          Expanded(child: HtmlElementView(viewType: type)),
          PageFooter(name: title),
        ],
      ),
    );
  }
}
