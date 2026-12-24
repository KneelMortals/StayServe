import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/features/owners/presentation/widgets/room_form.dart';

void main() {
  testWidgets(
    'a gallery result arriving after the room form is closed is ignored',
    (tester) async {
      final pendingPick = Completer<List<String>>();
      const channel = MethodChannel('plugins.flutter.io/image_picker');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'pickMultiImage') return pendingPick.future;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (!pendingPick.isCompleted) pendingPick.complete(const <String>[]);
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: RoomForm(onSubmit: (_) async {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addPhotos = find.text('Add photos');
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(addPhotos, 400, scrollable: list);
      await tester.pumpAndSettle();

      await tester.tap(addPhotos);
      await tester.pump();

      // The owner closes the page while the system gallery is still open.
      await tester.pumpWidget(const SizedBox.shrink());
      pendingPick.complete(<String>['/tmp/room-photo.jpg']);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );
}
