import 'package:dufs_client/util/filter_sort.dart';
import 'package:material_ui/material_ui.dart';

/// Glyph + spoken label for each type filter (the label is never painted).
(IconData, {String spoken}) typeGlyph(TypeFilter t) => switch (t) {
  TypeFilter.all => (Icons.apps, spoken: 'All types'),
  TypeFilter.folder => (Icons.folder, spoken: 'Folders'),
  TypeFilter.image => (Icons.image, spoken: 'Images'),
  TypeFilter.video => (Icons.movie, spoken: 'Videos'),
  TypeFilter.audio => (Icons.audiotrack, spoken: 'Audio'),
  TypeFilter.pdf => (Icons.picture_as_pdf, spoken: 'PDFs'),
  TypeFilter.text => (Icons.description, spoken: 'Text'),
  TypeFilter.other => (Icons.insert_drive_file, spoken: 'Other'),
};

/// Glyph + spoken label for each sort key.
(IconData, {String spoken}) sortGlyph(SortKey k) => switch (k) {
  SortKey.name => (Icons.sort_by_alpha, spoken: 'Name'),
  SortKey.size => (Icons.sd_storage, spoken: 'Size'),
  SortKey.modified => (Icons.edit_calendar, spoken: 'Modified'),
  SortKey.created => (Icons.event, spoken: 'Created'),
  SortKey.uploaded => (Icons.cloud_upload, spoken: 'Uploaded'),
  SortKey.duration => (Icons.timer, spoken: 'Duration'),
  SortKey.resolution => (Icons.aspect_ratio, spoken: 'Resolution'),
  SortKey.type => (Icons.category, spoken: 'Type'),
  SortKey.extension => (Icons.extension, spoken: 'Extension'),
};

/// A dropdown row showing only the glyph of `(icon, spoken)`.
Widget glyphItem((IconData, {String spoken}) glyph) =>
    Icon(glyph.$1, semanticLabel: glyph.spoken);

/// A section glyph in front of [control] (replaces a worded row label).
Widget glyphRow(IconData icon, String spoken, Widget control) => Row(
  children: [
    SizedBox(width: 48, child: Icon(icon, semanticLabel: spoken)),
    Expanded(child: control),
  ],
);
