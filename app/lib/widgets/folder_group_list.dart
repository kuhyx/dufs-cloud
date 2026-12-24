import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/util/cloud_stats.dart';
import 'package:material_ui/material_ui.dart';

/// Search results grouped by folder: a collapsible header per group with that
/// group's tiles (from [groupGrid]) underneath.
class FolderGroupList extends StatelessWidget {
  /// Creates the list for [groups]; folders in [collapsed] hide their tiles.
  const FolderGroupList({
    required this.groups,
    required this.collapsed,
    required this.onToggle,
    required this.groupGrid,
    super.key,
  });

  /// The groups to show, in order.
  final List<FolderGroup> groups;

  /// Folders whose tiles are currently hidden.
  final Set<String> collapsed;

  /// Called with a group's folder when its header is tapped.
  final void Function(String folder) onToggle;

  /// Builds the tile grid of one group's entries.
  final Widget Function(List<DirEntry> entries) groupGrid;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        for (final g in groups) ...[
          ListTile(
            onTap: () => onToggle(g.folder),
            leading: Icon(
              collapsed.contains(g.folder)
                  ? Icons.chevron_right
                  : Icons.expand_more,
              semanticLabel: collapsed.contains(g.folder)
                  ? 'Expand'
                  : 'Collapse',
            ),
            title: Text(g.folder, overflow: TextOverflow.ellipsis),
            trailing: Text('${g.entries.length}'),
          ),
          if (!collapsed.contains(g.folder)) groupGrid(g.entries),
        ],
      ],
    );
  }
}
