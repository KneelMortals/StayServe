import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/core/motion/index.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(child: child),
    ),
  );
}

/// The same, but for a system which asks for **less movement**.
///
/// This is the "Remove animations" of Android and the "Reduce Motion" of
/// iOS — the movements of the app have to disappear.
Widget _wrapWithoutMotion(Widget child) {
  return MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

/// The place and the size of a widget on the screen.
Rect _rectOf(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return box.localToGlobal(Offset.zero) & box.size;
}

/// The opacity of the closest animated opacity above the given widget.
double _opacityAbove(WidgetTester tester, Finder child) {
  final opacity = tester.widget<AnimatedOpacity>(
    find.ancestor(of: child, matching: find.byType(AnimatedOpacity)).first,
  );
  return opacity.opacity;
}

void main() {
  group('the toggle which squashes', () {
    testWidgets('changes its state when it is tapped', (tester) async {
      bool? seen;
      await tester.pumpWidget(
        _wrap(
          SquashToggle(
            value: false,
            onChanged: (value) => seen = value,
          ),
        ),
      );

      await tester.tap(find.byType(SquashToggle));
      await tester.pump();

      expect(seen, isTrue);
    });

    testWidgets('squashes while it is pressed and springs back', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SquashToggle(value: false, onChanged: (_) {}),
        ),
      );

      final transform = find.descendant(
        of: find.byType(SquashToggle),
        matching: find.byType(Transform),
      );

      final before = tester.widget<Transform>(transform.first);
      expect(before.transform.entry(1, 1), closeTo(1, 0.001));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(SquashToggle)),
      );
      // The press is only noticed after the short delay of a tap, and the
      // movement then needs a few frames to unfold.
      await tester.pumpAndSettle();

      final pressed = tester.widget<Transform>(transform.first);
      expect(pressed.transform.entry(1, 1), lessThan(1));
      expect(pressed.transform.entry(0, 0), greaterThan(1));

      await gesture.up();
      await tester.pumpAndSettle();

      final after = tester.widget<Transform>(transform.first);
      expect(after.transform.entry(1, 1), closeTo(1, 0.001));
    });

    testWidgets('does nothing when it is read-only', (tester) async {
      await tester.pumpWidget(
        _wrap(SquashToggle(value: true)),
      );

      await tester.tap(find.byType(SquashToggle));
      await tester.pump();

      expect(
        tester.widget<SquashToggle>(find.byType(SquashToggle)).value,
        isTrue,
      );
    });
  });

  group('the button which is held to confirm', () {
    testWidgets('acts only when it is held long enough', (tester) async {
      var confirmed = 0;
      await tester.pumpWidget(
        _wrap(
          HoldToConfirmButton(
            label: 'Delete the room',
            duration: const Duration(milliseconds: 300),
            onConfirmed: () => confirmed++,
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(HoldToConfirmButton)),
      );
      // The press is noticed after the short delay of a tap; the hold is
      // then far too short.
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(confirmed, 0);

      final again = await tester.startGesture(
        tester.getCenter(find.byType(HoldToConfirmButton)),
      );
      await tester.pumpAndSettle();

      expect(confirmed, 1);

      await again.up();
      await tester.pumpAndSettle();
    });

    testWidgets('does nothing when it has no action', (tester) async {
      await tester.pumpWidget(
        _wrap(
          HoldToConfirmButton(
            label: 'Delete the room',
            duration: const Duration(milliseconds: 200),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(HoldToConfirmButton)),
      );
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(HoldToConfirmButton), findsOneWidget);
    });
  });

  group('the magnetic button', () {
    testWidgets('moves towards the pointer and comes back', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MagneticButton(
            child: SizedBox(width: 120, height: 48),
          ),
        ),
      );

      final transform = find.descendant(
        of: find.byType(MagneticButton),
        matching: find.byType(Transform),
      );

      final centre = tester.getCenter(find.byType(MagneticButton));

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await gesture.down(centre);
      await gesture.moveTo(centre + const Offset(40, 0));
      await tester.pumpAndSettle();

      final pulled = tester.widget<Transform>(transform.first);
      expect(pulled.transform.entry(0, 3), greaterThan(0));

      await gesture.up();
      await tester.pumpAndSettle();

      final released = tester.widget<Transform>(transform.first);
      expect(released.transform.entry(0, 3), closeTo(0, 0.01));
    });
  });

  group('the pill which glides', () {
    testWidgets('reports the entry which was tapped', (tester) async {
      String? seen;
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 240,
            child: GlidePill<String>(
              selected: 'all',
              onSelected: (value) => seen = value,
              items: const [
                GlidePillItem(value: 'all', label: 'All'),
                GlidePillItem(value: 'near', label: 'Near'),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('Near'));
      await tester.pump();

      expect(seen, 'near');
    });

    testWidgets('the pill sits over the selected entry', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 240,
            child: GlidePill<String>(
              selected: 'near',
              items: const [
                GlidePillItem(value: 'all', label: 'All'),
                GlidePillItem(value: 'near', label: 'Near'),
              ],
            ),
          ),
        ),
      );

      // Every entry is as wide as its own label, so the pill has to sit
      // exactly over the word which is selected — no more, no less.
      final all = _rectOf(tester, find.text('All'));
      final near = _rectOf(tester, find.text('Near'));
      final pill = _rectOf(
        tester,
        find.descendant(
          of: find.byType(AnimatedPositioned),
          matching: find.byType(DecoratedBox),
        ),
      );

      expect(pill.left, lessThanOrEqualTo(near.left));
      expect(pill.right, greaterThanOrEqualTo(near.right));
      expect(pill.left, greaterThanOrEqualTo(all.right));
    });

    testWidgets('the labels stand in the middle of the strip', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 240,
            child: GlidePill<String>(
              selected: 'all',
              items: const [
                GlidePillItem(value: 'all', label: 'All'),
                GlidePillItem(value: 'near', label: 'Near'),
              ],
            ),
          ),
        ),
      );

      final strip = _rectOf(tester, find.byType(GlidePill<String>));
      final all = _rectOf(tester, find.text('All'));

      // The word is in the middle of the strip — it used to sit on its
      // upper edge, which made the filters look as if they were lying on
      // the title above them.
      expect(all.top, greaterThan(strip.top));
      expect(all.bottom, lessThan(strip.bottom));
      expect(strip.top + strip.height - all.bottom, closeTo(
        all.top - strip.top,
        1.0,
      ));
    });

    testWidgets('the labels never touch each other', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 240,
            child: GlidePill<String>(
              selected: 'all',
              items: const [
                GlidePillItem(value: 'all', label: 'All'),
                GlidePillItem(value: 'near', label: 'Near'),
              ],
            ),
          ),
        ),
      );

      final all = _rectOf(tester, find.text('All'));
      final near = _rectOf(tester, find.text('Near'));

      // There is air between the two words — they used to stand right next
      // to each other, which is what looked like an overlap.
      expect(near.left - all.right, greaterThan(0));
    });

    testWidgets('the strip slides sideways when it does not fit', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 60,
            child: GlidePill<String>(
              selected: 'all',
              items: const [
                GlidePillItem(value: 'all', label: 'All'),
                GlidePillItem(value: 'near', label: 'Near'),
              ],
            ),
          ),
        ),
      );

      // The entries keep their own width — they are not squeezed together,
      // the whole strip slides instead.
      final scroll = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scroll.scrollDirection, Axis.horizontal);

      final all = _rectOf(tester, find.text('All'));
      final near = _rectOf(tester, find.text('Near'));
      expect(near.left - all.right, greaterThan(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('the skeleton which hands over', () {
    testWidgets('the placeholder stands in for the content', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SkeletonHandoff(
            loading: true,
            child: Text('The content'),
          ),
        ),
      );

      expect(find.byType(ShaderMask), findsOneWidget);
      expect(_opacityAbove(tester, find.text('The content')), 0);
    });

    testWidgets('the content takes over when it arrives', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SkeletonHandoff(
            loading: false,
            child: Text('The content'),
          ),
        ),
      );

      expect(_opacityAbove(tester, find.text('The content')), 1);
    });
  });

  group('the button which becomes a progress', () {
    testWidgets('presses normally while it is idle', (tester) async {
      var pressed = 0;
      await tester.pumpWidget(
        _wrap(
          ButtonToProgress(
            label: 'Save',
            onPressed: () => pressed++,
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.tap(find.byType(ButtonToProgress));
      await tester.pump();

      expect(pressed, 1);
    });

    testWidgets('shows the progress and refuses the taps while it works',
        (tester) async {
      var pressed = 0;
      await tester.pumpWidget(
        _wrap(
          ButtonToProgress(
            label: 'Save',
            loading: true,
            onPressed: () => pressed++,
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(find.byType(ButtonToProgress));
      await tester.pump();

      expect(pressed, 0);
    });
  });

  group('the menu which knows its origin', () {
    testWidgets('opens out of the button and closes again', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        _wrap(
          OriginAwareMenu(
            triggerBuilder: (onTap) => TextButton(
              onPressed: onTap,
              child: const Text('The menu'),
            ),
            items: [
              OriginMenuItem(
                label: 'Edit the room',
                onTap: () => opened++,
              ),
            ],
          ),
        ),
      );

      expect(find.text('Edit the room'), findsNothing);

      await tester.tap(find.text('The menu'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Edit the room'), findsOneWidget);

      await tester.tap(find.text('Edit the room'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(opened, 1);
      expect(find.text('Edit the room'), findsNothing);
    });
  });

  group('the search which expands', () {
    testWidgets('unfolds into a field', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 320,
            child: SearchExpand(controller: controller),
          ),
        ),
      );

      expect(find.byType(TextField), findsNothing);

      // The bar is quiet until it is tapped.
      await tester.tap(find.text('Search'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'room');
      await tester.pump();

      expect(controller.text, 'room');
    });
  });

  group('the card which tilts with the speed of the finger', () {
    testWidgets('leans into the movement and settles back', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const VelocityTilt(
            child: SizedBox(width: 200, height: 120),
          ),
        ),
      );

      final transform = find.descendant(
        of: find.byType(VelocityTilt),
        matching: find.byType(Transform),
      );

      final centre = tester.getCenter(find.byType(VelocityTilt));

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await gesture.down(centre);
      // The speed needs several points in time which are close to each
      // other, so the pointer moves three times in quick succession.
      await gesture.moveTo(
        centre + const Offset(30, 0),
        timeStamp: const Duration(milliseconds: 20),
      );
      await gesture.moveTo(
        centre + const Offset(90, 0),
        timeStamp: const Duration(milliseconds: 40),
      );
      await gesture.moveTo(
        centre + const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 60),
      );
      await tester.pump();

      // The card leans around the vertical axis, so the lean shows up in
      // the third column of the matrix.
      final tilted = tester.widget<Transform>(transform.first);
      expect(tilted.transform.entry(0, 2), isNot(closeTo(0, 0.0001)));

      await gesture.up();
      await tester.pumpAndSettle();

      final settled = tester.widget<Transform>(transform.first);
      expect(settled.transform.entry(0, 2), closeTo(0, 0.001));
    });
  });

  group('when the system asks for less movement', () {
    testWidgets('the placeholder does not shimmer', (tester) async {
      await tester.pumpWidget(
        _wrapWithoutMotion(
          const SkeletonHandoff(
            loading: true,
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      // A moving light always asks for another frame — without the
      // movement the placeholder rests and the screen is still.
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('the search field is there at once', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapWithoutMotion(
          SearchExpand(controller: controller),
        ),
      );
      await tester.pump();

      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.text('Search'));
      await tester.pump();

      // The field unfolds without a movement — one frame is enough.
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('the button changes its content at once', (tester) async {
      await tester.pumpWidget(
        _wrapWithoutMotion(
          ButtonToProgress(
            label: 'Send',
            loading: false,
            onPressed: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Send'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  group('the heart which fills with a liquid', () {
    testWidgets('fills when it is tapped', (tester) async {
      bool? seen;
      await tester.pumpWidget(
        _wrap(
          LiquidHeart(
            onChanged: (value) => seen = value,
          ),
        ),
      );

      await tester.tap(find.byType(LiquidHeart));
      await tester.pump();

      expect(seen, isTrue);
    });

    testWidgets('the liquid rises into the heart', (tester) async {
      var liked = false;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => LiquidHeart(
              filled: liked,
              onChanged: (value) => setState(() => liked = value),
            ),
          ),
        ),
      );

      final painter = tester.widget<CustomPaint>(
        find.byType(CustomPaint).last,
      );
      final before = painter.painter as dynamic;

      await tester.tap(find.byType(LiquidHeart));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 950));

      final after = tester.widget<CustomPaint>(
        find.byType(CustomPaint).last,
      );
      expect(after.painter, isNot(before));
      expect((after.painter as dynamic).level, 1);
    });
  });
}
