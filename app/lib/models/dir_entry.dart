import 'package:dufs_client/util/drive_link.dart' as drive;
import 'package:dufs_client/util/paths.dart' as paths;

/// Whether a cloud entry is a directory or a file.
enum EntryKind {
  /// A directory.
  dir,

  /// A file.
  file,
}

/// One entry from a dufs directory listing (a WebDAV PROPFIND response row).
class DirEntry {
  /// Creates a [DirEntry].
  const DirEntry({
    required this.name,
    required this.path,
    required this.kind,
    required this.size,
    this.mtimeMs = 0,
  });

  /// Rebuilds an entry kept by [toJson]; null for any other shape, so a
  /// damaged on-disk copy is skipped rather than shown wrong.
  static DirEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final (name, path, dir, size, mtime) = (
      json['n'],
      json['p'],
      json['d'],
      json['s'],
      json['m'],
    );
    if (name is! String || path is! String || dir is! bool) return null;
    if (size is! int || mtime is! int) return null;
    return DirEntry(
      name: name,
      path: path,
      kind: dir ? EntryKind.dir : EntryKind.file,
      size: size,
      mtimeMs: mtime,
    );
  }

  /// The compact form kept on disk by the listing cache.
  Map<String, Object> toJson() => {
    'n': name,
    'p': path,
    'd': isDir,
    's': size,
    'm': mtimeMs,
  };

  /// Base name, e.g. `pic.jpg`.
  final String name;

  /// Absolute path from the cloud root, e.g. `/Media/2026/07/pic.jpg`.
  final String path;

  /// Whether this entry is a directory or a file.
  final EntryKind kind;

  /// Size in bytes (0 for directories).
  final int size;

  /// Last-modified time in epoch milliseconds (0 if unknown).
  final int mtimeMs;

  /// Whether this is a directory.
  bool get isDir => kind == EntryKind.dir;

  /// Whether this file is a viewable image (by extension).
  bool get isImage => paths.isImage(name);

  /// Whether this file is a playable video (by extension).
  bool get isVideo => paths.isVideo(name);

  /// Whether this file is a link page to a Google Doc.
  bool get isDriveLink => drive.isDriveLink(name);

  /// Whether this file is an editable text file (by extension).
  bool get isText => paths.isText(name);

  /// Whether this file is a viewable PDF (by extension).
  bool get isPdf => paths.isPdf(name);

  /// Whether this file is a playable audio file (by extension).
  bool get isAudio => paths.isAudio(name);
}
