import 'package:design_system/design_system.dart';
import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/util/paths.dart' as paths;
import 'package:dufs_client/widgets/progress_marker.dart';
import 'package:material_ui/material_ui.dart';

/// A grid cell for one cloud entry: a thumbnail (media) or type icon, the base
/// name, and a human-readable size. Files carry a small overflow menu for
/// download/delete. An optional selection checkbox drives multi-select.
class EntryTile extends StatelessWidget {
  /// Creates a tile for [entry].
  const EntryTile({
    required this.client,
    required this.entry,
    required this.onTap,
    this.onLongPress,
    this.onDownload,
    this.onDelete,
    this.onRename,
    this.selected,
    this.onToggleSelect,
    this.progress,
    this.dropTarget = false,
    super.key,
  });

  /// The client used to build thumbnail URLs.
  final DufsClient client;

  /// The entry to render.
  final DirEntry entry;

  /// Called when the tile body is tapped.
  final VoidCallback onTap;

  /// Called on a long-press of the tile body (enters multi-select); null
  /// disables the gesture.
  final VoidCallback? onLongPress;

  /// Called to download the file (files only; null hides the menu item).
  final VoidCallback? onDownload;

  /// Called to delete the entry (null hides the menu item).
  final VoidCallback? onDelete;

  /// Called to rename the entry (null hides the menu item).
  final VoidCallback? onRename;

  /// Whether the tile is selected; null hides the selection checkbox.
  final bool? selected;

  /// Toggles selection when the checkbox is tapped.
  final VoidCallback? onToggleSelect;

  /// The file's saved playback progress, drawn as a bar or a done glyph
  /// (see `progress_marker.dart`); null draws nothing.
  final PlaybackProgress? progress;

  /// Marks the card as the folder a dragged item would drop into.
  final bool dropTarget;

  @override
  Widget build(BuildContext context) {
    final fraction = progressFraction(progress);
    final done = progress?.finished ?? false;
    // The overlays sit beside the card, not in it, so their taps stay theirs.
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xs),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            selected: dropTarget,
            onTap: onTap,
            onLongPress: onLongPress,
            // The bar lies inside the card, which clips it to its corners.
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: done
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                _preview(),
                                const Positioned(
                                  left: 4,
                                  bottom: 4,
                                  child: DoneMarker(),
                                ),
                              ],
                            )
                          : _preview(),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // bodyMedium (16px, the read-content floor) — this is
                        // the primary thing a user reads in the tile.
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                      child: Text(
                        entry.isDir ? '' : paths.humanSize(entry.size),
                        // labelSmall (12px): a metadata badge, not body text,
                        // so it stays small (tokens.md chrome carve-out).
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
                if (fraction != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ProgressBarMarker(fraction: fraction),
                  ),
              ],
            ),
          ),
          if (selected != null)
            Positioned(
              top: 0,
              left: 0,
              child: Checkbox(
                value: selected,
                semanticLabel: entry.name,
                onChanged: (_) => onToggleSelect?.call(),
              ),
            ),
          if (onDelete != null)
            Positioned(
              top: 0,
              right: 0,
              child: PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, semanticLabel: 'More'),
                onSelected: (v) {
                  if (v == 'download') onDownload?.call();
                  if (v == 'rename') onRename?.call();
                  if (v == 'delete') onDelete?.call();
                },
                // Glyph-only rows; the old words are spoken labels.
                itemBuilder: (_) => [
                  if (onDownload != null)
                    const PopupMenuItem(
                      value: 'download',
                      child: Icon(Icons.download, semanticLabel: 'Download'),
                    ),
                  if (onRename != null)
                    const PopupMenuItem(
                      value: 'rename',
                      child: Icon(Icons.edit, semanticLabel: 'Rename'),
                    ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Icon(Icons.delete, semanticLabel: 'Delete'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _preview() {
    if (entry.isImage || entry.isVideo) {
      return Image.network(
        client.thumbUri(entry.path).toString(),
        headers: client.authHeaders,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            Icon(_icon(), size: 40, semanticLabel: entry.name),
      );
    }
    return Icon(_icon(), size: 40, semanticLabel: entry.name);
  }

  IconData _icon() {
    if (entry.isDir) return Icons.folder;
    if (entry.isVideo) return Icons.movie;
    if (entry.isImage) return Icons.image;
    if (entry.isAudio) return Icons.audiotrack;
    if (entry.isPdf) return Icons.picture_as_pdf;
    if (entry.isDriveLink) return Icons.link;
    if (entry.isText) return Icons.description;
    return Icons.insert_drive_file;
  }
}
