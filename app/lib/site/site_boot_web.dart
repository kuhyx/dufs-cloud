import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/screens/browser_screen.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/site/cloud_store.dart';
import 'package:dufs_client/site/sample.dart';
import 'package:dufs_client/site/site_client.dart';
import 'package:dufs_client/site/web_cloud.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:idb_shim/idb_browser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

const String _kSeeded = 'site_seeded';

/// The browser screen over the files kept in this browser.
Future<Widget> buildSiteHome() async {
  final store = await CloudStore.open(
    idbFactoryBrowser,
    makeUrl: (bytes, mimeType) => web.URL.createObjectURL(
      web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType)),
    ),
    // A tear-off of a JS interop member does not compile.
    // ignore: unnecessary_lambdas
    revokeUrl: (url) => web.URL.revokeObjectURL(url),
  );
  final prefs = await SharedPreferences.getInstance();
  // Once: a visitor who empties the cloud keeps it empty.
  if (!(prefs.getBool(_kSeeded) ?? false)) {
    if (store.isEmpty) {
      await seedSamples(store, _fetchSample, now: DateTime.now());
    }
    await prefs.setBool(_kSeeded, true);
  }
  final settings = await Settings.load();
  if (!settings.isConfigured) {
    await settings.save(
      baseUrl: kSiteBaseUrl,
      username: 'visitor',
      password: '',
    );
  }
  final cloud = WebCloud(store);
  return BrowserScreen(
    settings: settings,
    clientFactory: ({required baseUrl, required username, required password}) =>
        SiteClient(cloud),
    pickUploads: _pickFiles,
  );
}

Future<Uint8List?> _fetchSample(String name) async {
  try {
    final response = await http.get(Uri.base.resolve('sample/$name'));
    return response.statusCode == 200 ? response.bodyBytes : null;
  } on http.ClientException {
    return null;
  }
}

/// The browser's own file picker. Each file is read when it uploads.
Future<List<UploadSource>> _pickFiles() {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = true;
  input.style.display = 'none';
  web.document.body!.append(input);
  final picked = Completer<List<UploadSource>>();
  void done(List<UploadSource> files) {
    input.remove();
    if (!picked.isCompleted) picked.complete(files);
  }

  input
    ..onchange = ((web.Event _) {
      final list = input.files!;
      done([for (var i = 0; i < list.length; i++) _source(list.item(i)!)]);
    }).toJS
    ..oncancel = ((web.Event _) => done(const [])).toJS
    ..click();
  return picked.future;
}

UploadSource _source(web.File file) => UploadSource(
  name: file.name,
  size: file.size,
  open: () => Stream.fromFuture(
    file.arrayBuffer().toDart.then((b) => b.toDart.asUint8List()),
  ),
);
