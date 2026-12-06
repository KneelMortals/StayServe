import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Android build of StayServe prints **no warning** about the Kotlin
/// Gradle Plugin and **no warning** about the Java source level.
///
/// The first one is the warning of the Flutter tool:
///
///   WARNING: Your app uses the following plugins that apply Kotlin
///   Gradle Plugin (KGP): …
///
/// The second one is the notice of the Java compiler of the JDK which CI
/// uses (21). A few Flutter plugins still compile their Java sources with
/// `source` and `target` 8, and the compiler prints for every one of them
///
///   warning: [options] source value 8 is obsolete and will be removed in
///   a future release
///
/// The sources of those plugins are not part of this repository — the app
/// itself and every plugin of the FlutterFire train compile with Java 17.
/// The flag which AGP itself names silences the notice.
void main() {
  group('the warnings of the Android build', () {
    late String properties;
    late String settings;

    setUpAll(() {
      properties = File('android/gradle.properties').readAsStringSync();
      settings = File('android/settings.gradle.kts').readAsStringSync();
    });

    test('the Kotlin Gradle Plugin is not declared any more', () {
      // AGP 9 compiles the Kotlin sources itself; the plugin is deprecated
      // and makes AGP print a warning for every sub-project of the build.
      expect(
        settings,
        isNot(contains('id("org.jetbrains.kotlin.android")')),
        reason:
            'The Kotlin Gradle Plugin must not be declared any more — '
            'AGP 9 compiles the Kotlin sources itself.',
      );
      expect(
        properties,
        contains('android.builtInKotlin=true'),
        reason: 'The built-in Kotlin of AGP has to be enabled.',
      );
      expect(
        properties,
        contains('android.newDsl=true'),
        reason: 'AGP 9 uses the new DSL by default; the opt-out is deprecated',
      );
    });

    test('the notice about the Java source level is silenced', () {
      expect(
        properties,
        contains(
          'android.javaCompile.suppressSourceTargetDeprecationWarning=true',
        ),
        reason:
            'The plugins which compile with source/target 8 print a '
            'notice for every build; the flag which AGP names silences '
            'it.',
      );
    });

    test('the build does not opt out of the Kotlin support of AGP', () {
      // The Flutter tool adds the `false` variants by itself when a key
      // is missing — they must not be written down here as well.
      //
      // Only the assignments count: the comments of the file name the
      // variants to explain why the keys have to be set explicitly.
      for (final key in const ['android.builtInKotlin', 'android.newDsl']) {
        final assignment = RegExp(
          '^\\s*${RegExp.escape(key)}\\s*=\\s*false',
          multiLine: true,
        );

        expect(
          assignment.hasMatch(properties),
          isFalse,
          reason:
              '$key must not be set to false — the build would apply the '
              'Kotlin Gradle Plugin to every plugin sub-project again.',
        );
      }
    });
  });
}
