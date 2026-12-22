import 'package:dufs_client/screens/browser/browser_body.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:dufs_client/ui/theme.dart';
import 'package:dufs_client/widgets/share_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// The two app bars: browsing and the contextual one shown while selecting.
/// Every control is a glyph; the old wording is the spoken label.
mixin BrowserBars on BrowserBody {
  /// The regular bar: up, search box, filters, new folder and settings.
  AppBar browseAppBar() {
    return AppBar(
      leading: currentPath == '/'
          ? null
          : IconButton(
              icon: const Icon(Icons.arrow_upward, semanticLabel: 'Up'),
              onPressed: () => navigate(parentPath),
            ),
      title: dufsClient == null
          ? null
          : TextField(
              controller: search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, semanticLabel: 'Filter'),
                border: InputBorder.none,
              ),
              onChanged: (t) => setFilter(filter.copyWith(query: t)),
            ),
      actions: [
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
        if (dufsClient != null)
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
        // Sharing needs a server, which the browser build does not have.
        if (!siteApp)
          if (dufsClient case final client?)
            glyphTip(
              'Shared',
              IconButton(
                icon: const Icon(Icons.link, semanticLabel: 'Shared links'),
                onPressed: () => showShareSheet(context, client, const []),
              ),
            ),
        if (dufsClient != null)
          glyphTip(
            'New-folder',
            IconButton(
              icon: const Icon(
                Icons.create_new_folder,
                semanticLabel: 'New folder',
              ),
              onPressed: busy ? null : newFolder,
            ),
          ),
        IconButton(
          // The browser build has nothing to set: that screen is only its credit.
          icon: siteApp
              ? const Icon(Icons.info_outline, semanticLabel: 'About')
              : const Icon(Icons.settings, semanticLabel: 'Settings'),
          onPressed: openSettings,
        ),
      ],
    );
  }

  /// Contextual action bar shown while items are selected.
  AppBar selectAppBar() {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close, semanticLabel: 'Cancel selection'),
        onPressed: exitSelect,
      ),
      // Checked-box glyph + count: how many are selected.
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_box, semanticLabel: 'Selected'),
          const SizedBox(width: 8),
          Text('${selected.length}', key: const Key('selected-count')),
        ],
      ),
      actions: [
        IconButton(
          // Armed state: primary tint + filled background (two channels).
          isSelected: rangeArmed,
          style: rangeArmed
              ? IconButton.styleFrom(
                  backgroundColor: Theme.of(
                    context,
                  ).colorScheme.primaryContainer,
                )
              : null,
          icon: Icon(
            Icons.checklist_rtl,
            color: rangeArmed ? Theme.of(context).colorScheme.primary : null,
            semanticLabel: rangeArmed
                ? 'Range select armed — tap an item'
                : 'Select range',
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
    );
  }
}
