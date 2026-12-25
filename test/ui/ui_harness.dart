import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// An app without Material, as the widgets of the package need none.
Widget app(Widget home) => WidgetsApp(
  color: const Color(0xFF000000),
  pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
      PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (BuildContext context, _, _) => builder(context),
      ),
  home: home,
);

/// Gives the test a screen of [size] logical pixels.
void useScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The default button of the page that a screen reader calls [label].
Finder button(String label) => find.byWidgetPredicate(
  (Widget widget) =>
      widget is Semantics &&
      widget.properties.button == true &&
      widget.properties.label == label,
);
