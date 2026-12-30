import 'dart:async';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/transfer_progress.dart';
import 'package:dufs_client/screens/browser/browser_selection.dart';
import 'package:dufs_client/screens/settings_screen.dart';
import 'package:dufs_client/services/cloud_index.dart';
import 'package:dufs_client/services/device_picker.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/listing_cache.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:dufs_client/services/upload_queue.dart';
import 'package:dufs_client/util/cloud_stats.dart';
import 'package:dufs_client/util/filter_sort.dart';
import 'package:dufs_client/widgets/filter_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// Connecting, listing, the whole-cloud index, filtering and back handling.
mixin BrowserLoading on BrowserSelection {
  /// Builds the client from the settings, fetches the metadata and lists `/`.
  Future<void> bootstrap() async {
    if (!widget.settings.isConfigured) {
      setState(() {
        loading = false;
        loadErrorSemantics = 'Tap the gear to set your cloud URL and login.';
      });
      return;
    }
    dufsClient?.close();
    final build = widget.clientFactory ?? DufsClient.new;
    final client = dufsClient = build(
      baseUrl: widget.settings.baseUrl,
      username: widget.settings.username,
      password: await widget.settings.password(),
    );
    // Kept data belongs to one server login: another URL or user must not
    // see it, nor receive its queued uploads.
    final prefs = widget.settings.prefs;
    final scope = '${widget.settings.baseUrl}|${widget.settings.username}';
    final cache = listingCache = ListingCache(prefs, scope: scope);
    uploadQueue = UploadQueue(
      prefs,
      widget.sources ?? DevicePicker(),
      scope: scope,
      onChange: widget.settings.backupNow,
    );
    onQueueLoaded();
    metaIndex = cache.meta() ?? metaIndex;
    unawaited(refreshMeta(client));
    await load('/');
  }

  /// Replaces the metadata index with the server's, and keeps it. Any
  /// failure leaves the kept copy in place.
  Future<void> refreshMeta(DufsClient client) async {
    final String? raw;
    try {
      raw = await client.fetchMetaJson();
    } on Exception {
      return;
    }
    if (raw == null || !mounted) return;
    await listingCache?.saveMeta(raw);
    final live = listingCache?.meta();
    if (live != null && mounted) setState(() => metaIndex = live);
  }

  /// Shows the kept listing of [path] at once, then the live one. When the
  /// live one fails the kept copy stays (flagged [stale]); with no copy the
  /// error state shows.
  Future<void> load(String path) async {
    final client = dufsClient;
    if (client == null) return;
    final kept = listingCache?.read(path);
    setState(() {
      loadErrorSemantics = null;
      stale = false;
      currentPath = path;
      if (kept != null) listing = _visible(kept);
      loading = kept == null;
    });
    try {
      final entries = await client.list(path);
      await listingCache?.save(path, entries);
      if (!mounted || currentPath != path) return;
      setState(() {
        listing = _visible(entries);
        loading = false;
      });
      unawaited(loadMarkers(client));
      onReachable();
    } on Exception catch (e) {
      if (!mounted || currentPath != path) return;
      setState(() {
        if (kept == null) loadErrorSemantics = '$e';
        stale = kept != null;
        loading = false;
      });
    }
  }

  List<DirEntry> _visible(List<DirEntry> entries) =>
      entries.where((e) => e.path != progressRoot).toList();

  /// Lists the saved progress of the folder on screen for its tile markers.
  /// Skipped while search or filter results are shown: those never draw
  /// markers, and would need one listing per folder covered.
  Future<void> loadMarkers(DufsClient client) async {
    if (filterActive) return;
    final run = ++markerRun;
    final found = await client.listProgress(currentPath);
    if (!mounted || run != markerRun) return;
    setState(() => markers = found);
  }

  /// [loadMarkers] with the current client, when there is one.
  void reloadMarkers() {
    final client = dufsClient;
    if (client != null) unawaited(loadMarkers(client));
  }

  /// Builds the whole-cloud index unless it exists or is being built.
  Future<void> ensureIndex() async {
    final client = dufsClient;
    if (cloudIndex != null || indexing || client == null) return;
    final cancel = TransferCancel();
    setState(() {
      indexing = true;
      indexProgress = IndexProgress.none;
      indexCancel = cancel;
    });
    final run = cue.begin();
    final index = await buildCloudIndex(
      client,
      cancel: cancel,
      onProgress: (p) {
        if (mounted) setState(() => indexProgress = p);
      },
    );
    if (!mounted) return;
    setState(() {
      cloudIndex = index;
      indexing = false;
      indexPartial = cancel.cancelled;
      indexCancel = null;
    });
    if (!cancel.cancelled) await run.succeeded();
  }

  /// Applies [f] and starts the index build the filter needs.
  void setFilter(FilterState f) {
    // Keep the app-bar search box in step when the query is changed from
    // somewhere else — the sheet's Clear button resets it to empty, and
    // leaving the old text on screen would claim a filter that is no longer
    // applied. Typing already leaves the two equal, so this is a no-op then.
    if (search.text != f.query) search.text = f.query;
    final wasActive = filterActive;
    setState(() => filter = f);
    // Back on the folder grid: its spots may have moved meanwhile.
    if (wasActive && !filterActive) reloadMarkers();
    unawaited(ensureIndex());
  }

  /// Navigation exits any active search (its results are path-independent).
  void navigate(String path) {
    search.clear();
    setState(() {
      filter = defaultFilter;
      collapsed.clear();
    });
    unawaited(load(path));
  }

  /// Peels one layer: selection, then the filter, then one folder up.
  void onBack() {
    if (selecting) {
      exitSelect();
    } else if (filterActive) {
      search.clear();
      setState(() {
        filter = defaultFilter;
        collapsed.clear();
      });
      reloadMarkers();
    } else {
      navigate(parentPath);
    }
  }

  /// Shows the filter and sort sheet.
  void openFilterSheet() {
    unawaited(ensureIndex());
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (_, setSheet) => FilterSheet(
          filter: filter,
          sort: sort,
          extensions: availableExtensions(scoped),
          sizeValues: sizeValues(scoped),
          durationValues: durationValues(scoped, metaIndex),
          resolutionValues: resolutionValues(scoped, metaIndex),
          onFilter: (f) {
            setFilter(f);
            setSheet(() {});
          },
          onSort: (s) {
            setState(() => sort = s);
            setSheet(() {});
          },
        ),
      ),
    );
  }

  /// Opens settings and reconnects when they changed.
  Future<void> openSettings() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SettingsScreen(settings: widget.settings),
      ),
    );
    if (changed ?? false) await bootstrap();
  }
}
