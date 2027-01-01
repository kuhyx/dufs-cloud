import 'package:design_system/design_system.dart';
import 'package:dufs_client/util/filter_sort.dart';
import 'package:dufs_client/widgets/extension_picker.dart';
import 'package:dufs_client/widgets/filter_sheet.dart';
import 'package:dufs_client/widgets/quantile_range_slider.dart';
import 'package:dufs_client/widgets/range_bounds_field.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/finders.dart';

import '../support/wcag.dart';

void main() {
  final sizes = [for (var i = 0; i <= 100; i++) i * 1000000];
  final durations = [for (var i = 0; i <= 100; i++) i * 1000];

  Future<void> pump(
    WidgetTester tester, {
    required FilterState filter,
    required SortState sort,
    required void Function(FilterState) onFilter,
    required void Function(SortState) onSort,
    List<int>? durationValues,
    List<int>? resolutionValues,
  }) => tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Scaffold(
        body: FilterSheet(
          filter: filter,
          sort: sort,
          extensions: const ['jpg', 'png'],
          sizeValues: sizes,
          durationValues: durationValues ?? const [],
          resolutionValues: resolutionValues ?? const [],
          onFilter: onFilter,
          onSort: onSort,
        ),
      ),
    ),
  );

  testWidgets('edits type, extensions, size and sort', (tester) async {
    FilterState? f;
    SortState? s;
    await pump(
      tester,
      filter: defaultFilter,
      sort: defaultSort,
      onFilter: (v) => f = v,
      onSort: (v) => s = v,
    );

    // Type dropdown (direct callback: covers both the value and null guards).
    final typeDd = tester.widget<AppMenuField<TypeFilter>>(
      find.byType(AppMenuField<TypeFilter>),
    );
    typeDd.onChanged?.call(TypeFilter.video);
    expect(f?.type, TypeFilter.video);
    typeDd.onChanged?.call(null);

    // Extension chip cycles to include.
    await tester.tap(find.text('jpg'));
    expect(f?.extIncludes, ['jpg']);

    // Size slider reports a size bound.
    tester
        .widget<RangeSlider>(find.byType(RangeSlider))
        .onChanged
        ?.call(const RangeValues(0.2, 0.8));
    expect(f?.minSize, isNotNull);

    // Sort key + direction.
    final sortDd = tester.widget<AppMenuField<SortKey>>(
      find.byType(AppMenuField<SortKey>),
    );
    sortDd.onChanged?.call(SortKey.size);
    expect(s?.key, SortKey.size);
    sortDd.onChanged?.call(null);
    await tester.tap(spoken('Ascending'));
    expect(s?.dir, SortDir.desc);
    await auditWcag(tester);
  });

  testWidgets('hides the extension picker for the folder type', (tester) async {
    await pump(
      tester,
      filter: defaultFilter.copyWith(type: TypeFilter.folder),
      sort: defaultSort,
      onFilter: (_) {},
      onSort: (_) {},
    );
    expect(find.byType(ExtensionPicker), findsNothing);
    await auditWcag(tester);
  });

  testWidgets('shows a duration slider only for videos', (tester) async {
    FilterState? f;
    await pump(
      tester,
      filter: defaultFilter.copyWith(type: TypeFilter.video),
      sort: const SortState(dir: SortDir.desc),
      durationValues: durations,
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    // Two sliders now: size (0) then duration (1).
    final sliders = tester.widgetList<QuantileRangeSlider>(
      find.byType(QuantileRangeSlider),
    );
    expect(sliders.length, 2);
    tester
        .widgetList<RangeSlider>(find.byType(RangeSlider))
        .elementAt(1)
        .onChanged
        ?.call(const RangeValues(0.3, 0.6));
    expect(f?.minDurationMs, isNotNull);
    // Descending render covers the down-arrow branch.
    expect(spoken('Descending'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('shows a resolution slider for images and sorts by it', (
    tester,
  ) async {
    FilterState? f;
    SortState? s;
    await pump(
      tester,
      filter: defaultFilter.copyWith(type: TypeFilter.image),
      sort: defaultSort,
      resolutionValues: [for (var i = 0; i <= 100; i++) i * 1000000],
      onFilter: (v) => f = v,
      onSort: (v) => s = v,
    );
    // size (0) then resolution (1); no duration for images.
    final sliders = tester.widgetList<QuantileRangeSlider>(
      find.byType(QuantileRangeSlider),
    );
    expect(sliders.length, 2);
    tester
        .widgetList<RangeSlider>(find.byType(RangeSlider))
        .elementAt(1)
        .onChanged
        ?.call(const RangeValues(0.2, 0.9));
    expect(f?.minPixels, isNotNull);
    // The megapixel label formatter renders.
    expect(find.textContaining('MP'), findsWidgets);
    // The resolution sort key is selectable.
    final sortDd = tester.widget<AppMenuField<SortKey>>(
      find.byType(AppMenuField<SortKey>),
    );
    sortDd.onChanged?.call(SortKey.resolution);
    expect(s?.key, SortKey.resolution);
    await auditWcag(tester);
  });

  // --- typed bounds + Clear: parity with the web filter bar ---

  const bigFilter = FilterState(minSize: 500 * 1024 * 1024);

  testWidgets('a typed size bound is reported in bytes', (tester) async {
    FilterState? f;
    await pump(
      tester,
      filter: defaultFilter,
      sort: defaultSort,
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    await tester.enterText(fieldSpoken('min MB'), '500');
    await tester.pump();
    expect(f?.minSize, 500 * bytesPerMb);
    await auditWcag(tester);
  });

  testWidgets('a typed length bound is reported in milliseconds', (
    tester,
  ) async {
    FilterState? f;
    await pump(
      tester,
      filter: const FilterState(type: TypeFilter.video),
      sort: defaultSort,
      durationValues: durations,
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    await tester.enterText(fieldSpoken('max s'), '90');
    await tester.pump();
    expect(f?.maxDurationMs, 90000);
    await auditWcag(tester);
  });

  testWidgets('a typed resolution bound is reported in pixels', (tester) async {
    FilterState? f;
    await pump(
      tester,
      filter: const FilterState(type: TypeFilter.image),
      sort: defaultSort,
      resolutionValues: [for (var i = 0; i <= 100; i++) i * 100000],
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    await tester.enterText(fieldSpoken('min MP'), '2');
    await tester.pump();
    expect(f?.minPixels, 2 * pixelsPerMp);
    await auditWcag(tester);
  });

  testWidgets('clearing a typed bound removes it', (tester) async {
    FilterState? f;
    await pump(
      tester,
      filter: bigFilter,
      sort: defaultSort,
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    await tester.enterText(fieldSpoken('min MB'), '');
    await tester.pump();
    expect(f?.minSize, isNull);
    await auditWcag(tester);
  });

  testWidgets('no Clear button while the filter is untouched', (tester) async {
    await pump(
      tester,
      filter: defaultFilter,
      sort: defaultSort,
      onFilter: (_) {},
      onSort: (_) {},
    );
    expect(spoken('Clear'), findsNothing);
    await auditWcag(tester);
  });

  testWidgets('Clear appears once a filter is active and resets everything', (
    tester,
  ) async {
    FilterState? f;
    await pump(
      tester,
      filter: bigFilter,
      sort: defaultSort,
      onFilter: (v) => f = v,
      onSort: (_) {},
    );
    final clear = spoken('Clear');
    expect(clear, findsOneWidget);
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pump();
    expect(isFilterActive(f!), isFalse);
    await auditWcag(tester);
  });
}
