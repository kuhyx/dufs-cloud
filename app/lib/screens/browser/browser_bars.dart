import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:dufs_client/screens/browser/browser_body.dart';
import 'package:dufs_client/screens/browser/browser_uploads.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:dufs_client/ui/glyph_tip.dart';
import 'package:dufs_client/widgets/share_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// The two rows of controls under the files: browsing, and the contextual one
/// shown while selecting. Every control is a glyph; the old wording is the
/// spoken label.
mixin BrowserBars on BrowserBody, BrowserUploads {
  /// The regular row: up, search box, filters, upload and the rest in a menu.
  Widget browseControls() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Row(
        children: [
          if (currentPath != '/')
            IconButton(
              icon: const Icon(Icons.arrow_upward, semanticLabel: 'Up'),
              onPressed: () => navigate(parentPath),
            ),
          Expanded(
            child: dufsClient == null
                ? const SizedBox.shrink()
                : TextField(
                    controller: search,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, semanticLabel: 'Filter'),
                    ),
                    onChanged: (t) => setFilter(filter.copyWith(query: t)),
                  ),
          ),
          // The folder shown is the kept copy: the server did not answer.
          if (stale)
            glyphTip(
              'Offline',
              Icon(
                Icons.cloud_off,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                semanticLabel: 'Offline',
              ),
            ),
          if (dufsClient == null)
            _settingsButton()
          else ...[
            glyphTip(
              'Filters',
              IconButton(
                icon: Icon(
                  filterActive ? Icons.filter_alt : Icons.filter_alt_outlined,
                  semanticLabel: 'Filters',
                ),
                onPressed: openFilterSheet,
              ),
            ),
            _moreMenu(dufsClient!),
            if (!selecting)
              glyphTip(
                'Upload',
                IconButton.filled(
                  onPressed: busy ? null : upload,
                  // The count of uploads waiting for the server.
                  icon: Badge.count(
                    count: pendingUploads,
                    isLabelVisible: pendingUploads > 0,
                    child: const Icon(Icons.upload, semanticLabel: 'Upload'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  // Nothing to set in the browser build: the screen is only its credit.
  Icon get _settingsIcon => siteApp
      ? const Icon(Icons.info_outline, semanticLabel: 'About')
      : const Icon(Icons.settings, semanticLabel: 'Settings');

  Widget _settingsButton() =>
      IconButton(icon: _settingsIcon, onPressed: openSettings);

  /// The buttons used now and then: new folder, shared links, settings.
  Widget _moreMenu(DufsClient client) {
    return PopupMenuButton<VoidCallback>(
      icon: const Icon(Icons.menu, semanticLabel: 'Menu'),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: () => unawaited(newFolder()),
          enabled: !busy,
          child: const Icon(
            Icons.create_new_folder,
            semanticLabel: 'New folder',
          ),
        ),
        // Sharing needs a server, which the browser build does not have.
        if (!siteApp)
          PopupMenuItem(
            value: () => unawaited(showShareSheet(context, client, const [])),
            child: const Icon(Icons.link, semanticLabel: 'Shared links'),
          ),
        PopupMenuItem(value: openSettings, child: _settingsIcon),
      ],
    );
  }

  /// The row shown while items are selected.
  Widget selectControls() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            icon: const Icon(Icons.close, semanticLabel: 'Cancel selection'),
            onPressed: exitSelect,
          ),
          // Checked-box glyph + count: how many are selected.
          const Icon(Icons.check_box, semanticLabel: 'Selected'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Text('${selected.length}', key: const Key('selected-count')),
          ),
          // Armed state: the shared "icon that is on" look.
          if (rangeArmed)
            IconButton.filled(
              icon: const Icon(
                Icons.checklist_rtl,
                semanticLabel: 'Range select armed — tap an item',
              ),
              onPressed: busy ? null : toggleRangeArmed,
            )
          else
            IconButton(
              icon: const Icon(
                Icons.checklist_rtl,
                semanticLabel: 'Select range',
              ),
              onPressed: busy ? null : toggleRangeArmed,
            ),
          if (!siteApp)
            if (dufsClient case final client?)
              glyphTip(
                'Share',
                IconButton(
                  icon: const Icon(Icons.link, semanticLabel: 'Share link'),
                  onPressed: busy
                      ? null
                      : () => showShareSheet(context, client, [
                          for (final e in selectedEntries) e.path,
                        ]),
                ),
              ),
          glyphTip(
            'Move',
            IconButton(
              icon: const Icon(Icons.drive_file_move, semanticLabel: 'Move'),
              onPressed: busy ? null : moveSelected,
            ),
          ),
          glyphTip(
            'Zip',
            IconButton(
              icon: const Icon(Icons.folder_zip, semanticLabel: 'Download zip'),
              onPressed: busy ? null : downloadSelectedZip,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete, semanticLabel: 'Delete'),
            onPressed: busy ? null : deleteSelected,
          ),
        ],
      ),
    );
  }
}
