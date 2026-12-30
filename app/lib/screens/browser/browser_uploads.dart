import 'dart:async';

import 'package:dufs_client/models/transfer_progress.dart';
import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/screens/browser/browser_transfers.dart';
import 'package:dufs_client/services/device_picker.dart';
import 'package:dufs_client/services/network_error.dart';
import 'package:dufs_client/services/upload_queue.dart';
import 'package:dufs_client/util/paths.dart' as paths;
import 'package:dufs_client/widgets/cue.dart';
import 'package:material_ui/material_ui.dart';

/// How often a non-empty upload queue retries on its own.
const kUploadRetry = Duration(minutes: 1);

/// Uploads, and the queue that holds the ones the server could not take yet.
/// The queue drains by itself: after any listing the server answered, when
/// the app comes back to the foreground, and every [kUploadRetry].
mixin BrowserUploads on BrowserTransfers {
  Timer? _retry;
  AppLifecycleListener? _lifecycle;

  /// Refs of lost uploads already named once, so the minute retry does not
  /// raise the same prompt again and again.
  final Set<String> _lostNamed = <String>{};

  /// Starts the resume trigger; call from `initState`.
  void startUploadTriggers() {
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(drainUploads()),
    );
  }

  /// Stops every trigger; call from `dispose`.
  void stopUploadTriggers() {
    _retry?.cancel();
    _lifecycle?.dispose();
  }

  @override
  void onReachable() => unawaited(drainUploads());

  @override
  void onQueueLoaded() {
    if (!mounted) return;
    _countPending();
    unawaited(drainUploads());
  }

  /// Sends what the queue holds, then names the outcome like an online
  /// upload would and refreshes the folder when it received files.
  /// [askForLost] is false when a message has to stay readable; a later drain
  /// asks then.
  Future<void> drainUploads({bool askForLost = true}) async {
    final client = dufsClient;
    final queue = uploadQueue;
    if (client == null || queue == null || queue.pending.isEmpty) return;
    final (:sent, :refused, :lost) = await queue.drain(client);
    if (!mounted) return;
    _countPending();
    if (sent.isNotEmpty || refused.isNotEmpty) {
      cloudIndex = null;
      _outcome(sent.length + refused.length, [for (final r in refused) r.name]);
      if ([...sent, ...refused].any((i) => i.dir == currentPath)) {
        unawaited(load(currentPath));
      }
    }
    // A new message replaces the one before: the prompt comes after a
    // success, and waits for the next drain when a failure has to be read.
    if (askForLost && refused.isEmpty) _askForLost(lost);
  }

  /// Names waiting uploads whose file the device can no longer open (after a
  /// reinstall the picker's grant is gone) and offers to pick them again.
  void _askForLost(List<QueuedUpload> lost) {
    final fresh = [
      for (final l in lost)
        if (_lostNamed.add(l.ref)) l,
    ];
    if (fresh.isEmpty) return;
    final names = [for (final l in lost) l.name];
    snack(
      CueKind.error,
      spoken: '${lost.length} waiting uploads need their file picked again',
      detail: '${lost.length} · ${names.join(', ')}',
      action: (
        icon: Icons.attach_file,
        spoken: 'Pick again',
        onPressed: () => unawaited(repickLost()),
      ),
    );
  }

  /// Opens the picker for the waiting uploads that lost their file; each
  /// picked file with the name and size of one takes its place in the queue,
  /// then the queue is sent again.
  Future<void> repickLost() async {
    final queue = uploadQueue;
    if (queue == null) return;
    final files = await (widget.pickUploads ?? DevicePicker().pick)();
    if (files.isEmpty || !mounted) return;
    final other = <String>[];
    for (final file in files) {
      if (!await queue.refind(file)) other.add(file.name);
    }
    if (!mounted) return;
    _lostNamed.clear();
    await drainUploads(askForLost: other.isEmpty);
    if (other.isNotEmpty) {
      snack(
        CueKind.error,
        spoken: '${other.length} picked files are not waiting to upload',
        detail: other.join(', '),
      );
    }
  }

  void _countPending() {
    final count = uploadQueue?.pending.length ?? 0;
    setState(() => pendingUploads = count);
    if (count == 0) {
      _retry?.cancel();
      _retry = null;
    } else {
      _retry ??= Timer.periodic(kUploadRetry, (_) => drainUploads());
    }
  }

  void _outcome(int total, List<String> failed, {int queued = 0}) {
    if (failed.isNotEmpty) {
      snack(
        CueKind.error,
        spoken: '${failed.length} of $total failed',
        detail: '${failed.length}/$total · ${failed.join(', ')}',
      );
    } else if (queued > 0) {
      snack(
        CueKind.queued,
        spoken: 'Waiting to upload $queued',
        detail: '$queued',
      );
    } else {
      snack(CueKind.success, spoken: 'Uploaded $total', detail: '$total');
    }
  }

  /// Queues [file] for [dir]; false when it cannot be reopened later.
  Future<bool> _queue(String dir, UploadSource file) async {
    final queue = uploadQueue;
    return queue != null && await queue.add(dir, file);
  }

  /// Picks files and uploads them into the current folder. Once the server
  /// proves unreachable, that file and the rest wait in the queue instead.
  Future<void> upload() async {
    final client = dufsClient;
    if (client == null) return;
    final files = await (widget.pickUploads ?? DevicePicker().pick)();
    if (files.isEmpty) return;
    final dir = currentPath;
    final cancel = beginTransfer();
    final run = cue.begin();
    final failed = <String>[];
    var done = 0;
    var queued = 0;
    var offline = false;
    try {
      for (final (i, file) in files.indexed) {
        if (offline) {
          await _queue(dir, file) ? queued++ : failed.add(file.name);
          continue;
        }
        final progress = TransferProgress(
          kind: TransferKind.upload,
          index: i + 1,
          total: files.length,
          name: file.name,
          done: 0,
          size: file.size,
        );
        report(progress);
        try {
          await client.upload(
            dir,
            file.name,
            file.open(),
            file.size,
            onProgress: (n) => report(progress.withDone(n)),
            cancel: cancel,
          );
          done++;
        } on TransferCancelled {
          // dufs writes a PUT as it arrives, so the aborted file exists on
          // the server truncated, looking real. Best effort: remove it.
          try {
            await client.delete(paths.joinPath(dir, file.name));
          } on Exception {
            // Leaving a partial behind is the lesser evil here.
          }
          rethrow;
        } on Exception catch (e) {
          offline = isNetworkError(e);
          // One bad file must not abort the batch; it is named at the end.
          if (!offline || !await _queue(dir, file)) {
            failed.add(file.name);
          } else {
            queued++;
          }
        }
      }
      if (failed.isEmpty && queued == 0) unawaited(run.succeeded());
      _outcome(files.length, failed, queued: queued);
    } on TransferCancelled {
      snack(
        CueKind.cancelled,
        spoken: 'Cancelled after $done of ${files.length}',
        detail: '$done/${files.length}',
      );
    } finally {
      if (mounted && queued > 0) _countPending();
      // Whatever landed is on the server now, so the listing must reflect it.
      cloudIndex = null;
      if (mounted) await load(currentPath);
      endTransfer();
    }
  }
}
