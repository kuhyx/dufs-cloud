import 'dart:async';

import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/share_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the share sheet for [paths] (empty: only the live links).
Future<void> showShareSheet(
  BuildContext context,
  DufsClient client,
  List<String> paths,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ShareSheet(client: client, paths: paths),
);

String _two(int n) => n.toString().padLeft(2, '0');

/// `2026-12-13 14:05` in local time, or ∞ for a link that never expires.
String expiryText(DateTime? at) => at == null
    ? '∞'
    : '${at.year}-${_two(at.month)}-${_two(at.day)} '
          '${_two(at.hour)}:${_two(at.minute)}';

/// Icon-only, like the web share dialog: a lifetime row (1h … ∞) makes a
/// link and copies it; below, the live links, each with a revoke button.
class ShareSheet extends StatefulWidget {
  /// A sheet sharing [paths] over [client].
  const ShareSheet({required this.client, required this.paths, super.key});

  /// The logged-in client.
  final DufsClient client;

  /// What a new link shares; empty hides the lifetime row.
  final List<String> paths;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  List<ShareLink>? _links;
  String? _url;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _attempt(
    Future<void> Function() op, {
    required String spoken,
  }) async {
    try {
      await op();
    } on Exception {
      if (mounted) setState(() => _error = spoken);
    }
  }

  Future<void> _refresh() =>
      _attempt(spoken: 'Could not load the shared links', () async {
        final links = await widget.client.listShares();
        if (mounted) setState(() => _links = links);
      });

  Future<void> _create(int? ttl) =>
      _attempt(spoken: 'Could not create the link', () async {
        setState(() => _error = null);
        final url = await widget.client.createShare(widget.paths, ttl);
        await Clipboard.setData(ClipboardData(text: url));
        if (!mounted) return;
        setState(() => _url = url);
        await _refresh();
      });

  Future<void> _revoke(String id) =>
      _attempt(spoken: 'Could not revoke the link', () async {
        await widget.client.revokeShare(id);
        await _refresh();
      });

  @override
  Widget build(BuildContext context) {
    final url = _url;
    final error = _error;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.link, semanticLabel: 'Share links'),
            if (widget.paths.isNotEmpty)
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final (glyph, spoken, ttl) in shareLifetimes)
                    OutlinedButton(
                      onPressed: () => _create(ttl),
                      child: Text(glyph, semanticsLabel: spoken),
                    ),
                ],
              ),
            if (url != null)
              ListTile(
                leading: Icon(
                  Icons.check,
                  color: scheme.primary,
                  semanticLabel: 'Link copied',
                ),
                title: SelectableText(url, key: const Key('share-url')),
              ),
            if (error != null)
              Icon(Icons.error, color: scheme.error, semanticLabel: error),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final link in _links ?? const <ShareLink>[])
                    ListTile(
                      title: Text(link.paths.join(', ')),
                      subtitle: Text('⏳ ${expiryText(link.expiresAt)}'),
                      trailing: IconButton(
                        icon: const Icon(
                          Icons.link_off,
                          semanticLabel: 'Revoke link',
                        ),
                        onPressed: () => _revoke(link.id),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
