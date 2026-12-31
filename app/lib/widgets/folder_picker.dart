import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:dufs_client/util/paths.dart' as paths;
import 'package:dufs_client/widgets/cue.dart';
import 'package:material_ui/material_ui.dart';

/// A folder browser for choosing a move destination. Lists only directories,
/// lets the user descend or step up, and pops the chosen folder path. Reuses
/// [DufsClient.list], so no new server surface is needed.
class FolderPicker extends StatefulWidget {
  /// Creates a picker starting at [initialPath], moving [count] items.
  const FolderPicker({
    required this.client,
    required this.initialPath,
    required this.count,
    super.key,
  });

  /// The client used to list folders.
  final DufsClient client;

  /// Where browsing starts (usually the folder being moved out of).
  final String initialPath;

  /// How many items are being moved (shown beside the button).
  final int count;

  @override
  State<FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<FolderPicker> {
  late String _dir = widget.initialPath;
  List<DirEntry> _folders = <DirEntry>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = await widget.client.list(_dir);
      if (!mounted) return;
      setState(() {
        _folders = all.where((e) => e.isDir && e.path != progressRoot).toList();
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _go(String dir) {
    _dir = dir;
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.count;
    // System back climbs a folder; at the root it closes (cancels) the picker.
    return PopScope<String>(
      canPop: _dir == '/',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(paths.parentPath(_dir));
      },
      child: _buildScaffold(n),
    );
  }

  Widget _buildScaffold(int n) {
    return AppPage(
      name: 'Move',
      // What is being moved (glyph + count), where to, and the button.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            spacing: AppSpacing.sm,
            children: [
              const Icon(Icons.drive_file_move, semanticLabel: 'Move'),
              Text('$n'),
              Expanded(
                child: Text(_dir, style: Theme.of(context).textTheme.bodySmall),
              ),
              FilledButton(
                key: const Key('move-here'),
                onPressed: () => Navigator.of(context).pop(_dir),
                child: const Icon(Icons.check, semanticLabel: 'Move here'),
              ),
            ],
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: AppProgress());
    if (_error != null) {
      return ErrorState(
        spoken: 'Could not load: $_error',
        onRetry: () => unawaited(_load()),
      );
    }
    return ListView(
      padding: AppPage.room,
      children: [
        if (_dir != '/')
          ListTile(
            leading: const Icon(Icons.arrow_upward, semanticLabel: 'Up'),
            onTap: () => _go(paths.parentPath(_dir)),
          ),
        for (final folder in _folders)
          ListTile(
            leading: const Icon(Icons.folder, semanticLabel: 'Folder'),
            title: Text(folder.name),
            onTap: () => _go(folder.path),
          ),
      ],
    );
  }
}
