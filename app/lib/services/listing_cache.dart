/// The on-device copy of what the app pulled from the cloud: every folder
/// listing fetched and the media metadata index, so a folder opens at once,
/// offline too and after a restart, before the live answer replaces it
/// (offline-first, `~/.claude/rules/offline-first.instructions.md`).
///
/// Kept in the app's preferences, which load into memory in one read, so a
/// kept listing is on screen in the same frame as the tap. Listings share a
/// character [ListingCache.budget]; the least recently fetched go first.
library;

import 'dart:convert';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/media_meta.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Characters of listing JSON kept across all folders (~2 MB).
const kListingBudget = 2000000;

/// Largest metadata index body kept, in characters (~3 MB).
const kMetaBudget = 3000000;

/// Folder listings and the metadata index kept in [SharedPreferences].
class ListingCache {
  /// Creates the cache over [prefs].
  ListingCache(
    this.prefs, {
    String scope = '',
    this.budget = kListingBudget,
    this.metaBudget = kMetaBudget,
  }) : _base = scope.isEmpty ? 'listing.v1' : 'listing.v1@$scope';

  /// The app's preferences.
  final SharedPreferences prefs;

  /// Characters of listing JSON kept at most.
  final int budget;

  /// Characters of metadata index JSON kept at most.
  final int metaBudget;

  /// Key root; a non-empty scope (one server login) keeps logins apart.
  final String _base;

  String get _prefix => '$_base:';

  /// Folder paths, least recently saved first, each with its JSON length.
  String get _orderKey => '$_base.order';

  String get _metaKey => '$_base.meta';

  /// The kept listing of [dir], or null when none (or a damaged one) is kept.
  List<DirEntry>? read(String dir) {
    final raw = prefs.getString('$_prefix$dir');
    if (raw == null) return null;
    final Object? rows;
    try {
      rows = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (rows is! List) return null;
    final entries = rows.map(DirEntry.fromJson).toList();
    return entries.contains(null) ? null : entries.cast<DirEntry>();
  }

  /// Keeps [entries] as the listing of [dir], evicting the least recently
  /// saved folders while the total is over [budget].
  Future<void> save(String dir, List<DirEntry> entries) async {
    final raw = jsonEncode([for (final e in entries) e.toJson()]);
    final order = _order()..removeWhere((row) => row.$1 == dir);
    if (raw.length > budget) {
      await prefs.remove('$_prefix$dir');
      await _writeOrder(order);
      return;
    }
    order.add((dir, raw.length));
    var total = order.fold<int>(0, (sum, row) => sum + row.$2);
    while (total > budget) {
      final (gone, size) = order.removeAt(0);
      total -= size;
      await prefs.remove('$_prefix$gone');
    }
    await prefs.setString('$_prefix$dir', raw);
    await _writeOrder(order);
  }

  /// The kept metadata index, or null when none (or a damaged one) is kept.
  MetaIndex? meta() {
    final raw = prefs.getString(_metaKey);
    if (raw == null) return null;
    try {
      return metaIndexFromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  /// Keeps [raw], the `/.meta/index.json` body; one over [metaBudget] drops
  /// the old copy instead, since a stale index is worse than none.
  Future<void> saveMeta(String raw) async {
    if (raw.length > metaBudget) {
      await prefs.remove(_metaKey);
    } else {
      await prefs.setString(_metaKey, raw);
    }
  }

  List<(String, int)> _order() {
    final rows = prefs.getStringList(_orderKey) ?? const <String>[];
    final out = <(String, int)>[];
    for (final row in rows) {
      final cut = row.indexOf(' ');
      final size = int.tryParse(row.substring(0, cut < 0 ? 0 : cut));
      if (size != null) out.add((row.substring(cut + 1), size));
    }
    return out;
  }

  Future<void> _writeOrder(List<(String, int)> order) => prefs.setStringList(
    _orderKey,
    [for (final (dir, size) in order) '$size $dir'],
  );
}
