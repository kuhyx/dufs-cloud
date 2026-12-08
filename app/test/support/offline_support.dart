import 'dart:async';

import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/services/upload_queue.dart';
import 'package:dufs_client/widgets/cue.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'browser_harness.dart';
import 'finders.dart';

/// No route to the server: every request fails like a dead network.
MockClient offlineMock() =>
    MockClient((_) async => throw http.ClientException('offline'));

/// Tears the screen down and builds a fresh one over the same stored prefs,
/// the way a cold start would.
Future<void> restart(
  WidgetTester tester,
  http.Client mock, {
  SourceStore? sources,
}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    browserApp(await Settings.load(), mock, sources: sources),
  );
  await tester.pumpAndSettle();
}

/// The [kind] cue of a snackbar (the error state has its own error cue).
Finder inSnack(CueKind kind) =>
    find.descendant(of: find.byType(SnackBar), matching: cueOf(kind));

/// The pending-upload count drawn on the upload button.
Finder pendingBadge(String count) =>
    find.descendant(of: find.byType(Badge), matching: find.text(count));

/// Files the fake picker hands out, reopenable by their content URI.
class FakeSources implements SourceStore {
  FakeSources(this.files);

  final Map<String, List<int>> files;
  final Set<String> kept = <String>{};

  /// Refs the device refuses to open, as after a reinstall dropped the grant.
  final Set<String> unreadable = <String>{};

  UploadSource pickable(String name, String ref) => UploadSource(
    name: name,
    size: files[ref]!.length,
    open: () => open(ref),
    ref: ref,
  );

  @override
  Stream<List<int>> open(String ref) => unreadable.contains(ref)
      ? Stream.error(PlatformException(code: 'denied'))
      : Stream.value(files[ref]!);

  @override
  Future<void> keep(String ref) async => kept.add(ref);

  @override
  Future<void> release(String ref) async => kept.remove(ref);
}

/// Builds the browser offline over [settings], picks [name] (reopenable as
/// [ref] through [sources]) and taps upload, so it lands in the queue.
Future<void> queueOffline(
  WidgetTester tester,
  Settings settings,
  FakeSources sources,
  String name,
  String ref,
) async {
  await tester.pumpWidget(
    browserApp(
      settings,
      offlineMock(),
      pick: () async => [sources.pickable(name, ref)],
      sources: sources,
    ),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    await tester.tap(find.byType(FloatingActionButton));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pumpAndSettle();
}
