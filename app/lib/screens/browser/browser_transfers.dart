import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/transfer_progress.dart';
import 'package:dufs_client/screens/browser/browser_loading.dart';
import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/download_zip.dart';
import 'package:dufs_client/services/public_downloads.dart';
import 'package:dufs_client/site/download.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:dufs_client/widgets/cue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Upload, download and zip transfers tracked by the banner.
mixin BrowserTransfers on BrowserLoading {
  /// Starts a banner-tracked batch and returns its cancel flag, which every
  /// streaming loop in the batch checks between chunks.
  TransferCancel beginTransfer() {
    final cancel = TransferCancel();
    // Snackbars queue: a stale "Saved to …" from the last batch must not
    // delay this batch's own outcome by its remaining seconds.
    ScaffoldMessenger.of(context).clearSnackBars();
    setState(() {
      busy = true;
      transferCancel = cancel;
    });
    return cancel;
  }

  /// Shows [progress] in the banner.
  void report(TransferProgress progress) {
    if (mounted) setState(() => transfer = progress);
  }

  /// Ends the batch and hides the banner.
  void endTransfer() {
    if (!mounted) return;
    setState(() {
      busy = false;
      transfer = null;
      transferCancel = null;
    });
  }

  /// Where a download is staged before MediaStore moves it to Download/.
  Future<File> stageFile(String name) async {
    final getDir = widget.tempDir ?? getTemporaryDirectory;
    return File(p.join((await getDir()).path, name));
  }

  /// Deletes a staged file that will not be published.
  Future<void> discard(File? staged) async {
    if (staged != null && staged.existsSync()) await staged.delete();
  }

  /// Moves a fully staged file into the public Download/ folder and names
  /// the spot it landed in, with an Open action. The old app-private
  /// documents dir was a place no file manager could reach.
  /// The browser build's [publish]: a download of the visitor's browser.
  void handToVisitor(String name, Uint8List bytes) {
    saveToVisitor(name, bytes);
    snack(CueKind.success, 'Saved $name', detail: name);
  }

  Future<void> publish(File staged) async {
    final downloads = widget.publicDownloads ?? PublicDownloads();
    final saved = await downloads.save(staged.path, p.basename(staged.path));
    // Fetched from the cloud on purpose: auto-move must not send it back.
    await AutoMovePrefs(widget.settings.prefs).keep(saved.location);
    snack(
      CueKind.success,
      'Saved to ${saved.location}',
      detail: saved.location,
      duration: const Duration(seconds: 8),
      action: IconButton(
        icon: const Icon(Icons.open_in_new, semanticLabel: 'Open'),
        onPressed: () async {
          // Dismiss like a SnackBarAction would, so a follow-up cue shows.
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          if (!await downloads.open(saved)) {
            snack(
              CueKind.error,
              'No app can open ${saved.name}',
              detail: saved.name,
            );
          }
        },
      ),
    );
  }

  /// Downloads [entry] to Download/.
  Future<void> download(DirEntry entry) async {
    final client = dufsClient;
    if (client == null) return;
    final cancel = beginTransfer();
    final progress = TransferProgress(
      kind: TransferKind.download,
      index: 1,
      total: 1,
      name: entry.name,
      done: 0,
      size: entry.size,
    );
    report(progress);
    File? staged;
    try {
      if (siteApp) {
        final bytes = BytesBuilder(copy: false);
        await client.download(
          entry.path,
          onChunk: bytes.add,
          onProgress: (n) => report(progress.withDone(n)),
          cancel: cancel,
        );
        handToVisitor(entry.name, bytes.takeBytes());
        return;
      }
      staged = await stageFile(entry.name);
      final sink = staged.openWrite();
      try {
        await client.download(
          entry.path,
          onChunk: sink.add,
          onProgress: (n) => report(progress.withDone(n)),
          cancel: cancel,
        );
      } finally {
        await sink.close();
      }
      await publish(staged);
    } on TransferCancelled {
      await discard(staged);
      snack(CueKind.cancelled, 'Download cancelled');
    } on Exception catch (e) {
      await discard(staged);
      snack(CueKind.error, 'Download failed: $e', detail: entry.name);
    } finally {
      endTransfer();
    }
  }

  /// Zips the selected entries into Download/.
  Future<void> downloadSelectedZip() async {
    final client = dufsClient;
    if (client == null || selected.isEmpty) return;
    final cancel = beginTransfer();
    final run = cue.begin();
    File? staged;
    try {
      final bytes = await buildSelectionZip(
        client,
        currentPath,
        selectedEntries,
        onProgress: report,
        cancel: cancel,
      );
      if (siteApp) {
        handToVisitor('$kSelectionZipStem.zip', Uint8List.fromList(bytes));
        unawaited(run.succeeded());
        exitSelect();
        return;
      }
      staged = await stageFile('$kSelectionZipStem.zip');
      await staged.writeAsBytes(bytes);
      await publish(staged);
      unawaited(run.succeeded());
      exitSelect();
    } on TransferCancelled {
      snack(CueKind.cancelled, 'Zip cancelled');
    } on Exception catch (e) {
      await discard(staged);
      snack(CueKind.error, 'Zip failed: $e');
    } finally {
      endTransfer();
    }
  }
}
