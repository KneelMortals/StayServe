import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android Firebase Auth session persistence', () {
    test('uses the Firebase Auth version without the broken Keystore store', () {
      final buildFile = File('android/app/build.gradle.kts').readAsStringSync();

      expect(
        buildFile,
        contains(
          'resolutionStrategy.force("com.google.firebase:firebase-auth:23.1.0")',
        ),
      );
    });

    test('does not restore an unreadable Firebase Auth backup', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(
        RegExp(r'android:allowBackup\s*=\s*"false"').hasMatch(manifest),
        isTrue,
      );
    });

    test(
      'leaves the firebase-components artifact to the Bill of Materials',
      () {
        final buildFile = File(
          'android/app/build.gradle.kts',
        ).readAsStringSync();

        // The Bill of Materials of the FlutterFire train (35.2.0) already
        // provides a much newer firebase-components. An older declaration
        // would only be overridden by it and would hide which artifact is
        // really used.
        expect(
          buildFile,
          isNot(contains('com.google.firebase:firebase-components:')),
        );
      },
    );

    test('documents why the Auth pin is safe behind the Bill of Materials', () {
      final buildFile = File('android/app/build.gradle.kts').readAsStringSync();

      // The pin puts firebase-auth 23.1.0 behind the Bill of Materials, which
      // brings firebase-common 23.0.0 and firebase-components 20.0.0. The
      // reason why that skew is safe has to stay in the file.
      expect(buildFile, contains('firebase-common 23.0.0'));
      expect(buildFile, contains('firebase-components 20.0.0'));
    });

    test('keeps the native Google OAuth Custom Tab task affinity valid', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      // Firebase Auth's native provider flow returns through a Chrome Custom
      // Tab. Flutter's old empty affinity makes that return fail with
      // `web-context-already-presented` on Android.
      expect(
        RegExp(r'android:taskAffinity\s*=\s*""').hasMatch(manifest),
        isFalse,
      );
    });
  });
}
