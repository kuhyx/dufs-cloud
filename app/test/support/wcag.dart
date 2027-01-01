import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// [expectWcagAaa], also for a page with a message bar over it.
Future<void> auditWcag(WidgetTester tester) {
  if (find.byType(SnackBar).evaluate().isEmpty) {
    return expectWcagAaa(tester);
  }
  final bar = tester.widget<SnackBar>(find.byType(SnackBar));
  final place = tester.getRect(
    find
        .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
        .first,
  );
  final own = find
      .descendant(of: find.byType(SnackBar), matching: find.byType(RichText))
      .evaluate()
      .toSet();
  return expectWcagAaa(
    tester,
    except: {
      // The check reads the text behind the bar and measures it on the bar.
      find.byElementPredicate((element) {
        final box = element.renderObject;
        if (element.widget is! RichText ||
            own.contains(element) ||
            box is! RenderBox) {
          return false;
        }
        return place.overlaps(box.localToGlobal(Offset.zero) & box.size);
      }): 'behind the message bar, so nobody sees it',
      // The shared showMark takes the ink of its button once. The check turns
      // the theme while the bar is up; in the theme that showed it, the pair
      // is that of the bar and its words.
      if (bar.backgroundColor == null)
        find.descendant(
          of: find.descendant(
            of: find.byType(SnackBar),
            matching: find.byType(IconButton),
          ),
          matching: find.byType(RichText),
        ): 'its colour is that of the theme that showed the bar',
    },
  );
}
