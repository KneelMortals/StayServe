import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The FlutterFire packages have to be the **release train of 2026-11-16**.
///
/// Two things depend on it:
///
///  * the Apple packages of the train ask for the **same** Swift package of
///    the Firebase Apple SDK (the resolver of Xcode rejects an app whose
///    packages ask for different versions — that broke the iOS build
///    before), and the Dart side and the native side of every package are
///    generated with the same Pigeon release (otherwise every Firebase call
///    dies with "Unable to establish connection on channel");
///  * the train is the first one which uses **AGP's built-in Kotlin**. The
///    releases before it apply the Kotlin Gradle Plugin, and the build then
///    prints
///
///        WARNING: Your app uses the following plugins that apply Kotlin
///        Gradle Plugin (KGP): …
///
///    and the build breaks as soon as Flutter removes the temporary support
///    for the legacy plugin.
///
/// The versions are checked here so that a downgrade cannot sneak in again
/// through a `flutter pub upgrade` or a hand-written constraint.
void main() {
  group('the FlutterFire release train', () {
    // The first version of every package which uses the built-in Kotlin.
    const minimumVersions = <String, String>{
      'firebase_core': '5.2.0',
      'firebase_auth': '7.1.0',
      'cloud_firestore': '7.2.0',
      'firebase_messaging': '17.1.0',
      'firebase_app_check': '0.5.2',
      'cloud_functions': '7.1.0',
      'firebase_remote_config': '7.1.0',
    };

    test('the pubspec pins the train without a range', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();

      for (final entry in minimumVersions.entries) {
        // A range (`^`) would let the resolver pick an older release.
        expect(
          pubspec,
          contains('  ${entry.key}: ${entry.value}\n'),
          reason:
              '${entry.key} has to be pinned to ${entry.value} without a range.',
        );
      }
    });

    test('the lock file holds the train', () {
      final lock = File('pubspec.lock').readAsStringSync();

      for (final entry in minimumVersions.entries) {
        final version = _versionInLock(lock, entry.key);

        expect(
          version,
          isNotNull,
          reason: '${entry.key} has to be in the lock file.',
        );
        expect(
          _atLeast(version!, entry.value),
          isTrue,
          reason:
              '${entry.key} $version is older than ${entry.value} and would '
              'apply the Kotlin Gradle Plugin again.',
        );
      }
    });

    test('the platform interfaces of the train match the packages', () {
      final lock = File('pubspec.lock').readAsStringSync();

      // The Dart side and the native side of a package have to be
      // generated with the same Pigeon release. A mismatch shows up as
      // "Firebase failed to initialise" on the device.
      final core = _versionInLock(lock, 'firebase_core');
      final coreInterface = _versionInLock(
        lock,
        'firebase_core_platform_interface',
      );

      expect(core, isNotNull);
      expect(coreInterface, isNotNull);
      // The interface of the 5.x line of the core is the 8.x line.
      expect(
        _major(coreInterface!),
        '8',
        reason: 'The platform interface has to belong to the 8.x line.',
      );
      expect(_major(core!), '5');
    });

    test('no plugin of the project applies the Kotlin Gradle Plugin', () {
      final dependencies = File('.flutter-plugins-dependencies');

      if (!dependencies.existsSync()) {
        // The file is written by `flutter pub get`. Without it there is
        // nothing to check.
        return;
      }

      final json =
          jsonDecode(dependencies.readAsStringSync()) as Map<String, dynamic>;
      final plugins = json['plugins'] as Map<String, dynamic>;

      for (final entry in plugins.entries) {
        for (final plugin in entry.value as List<dynamic>) {
          final path = plugin['path'] as String?;
          if (path == null) continue;

          // The plugin may use the Groovy DSL or the Kotlin DSL — both
          // have to be free of the Kotlin Gradle Plugin.
          for (final name in const ['build.gradle', 'build.gradle.kts']) {
            final buildFile = File('$path/android/$name');
            if (!buildFile.existsSync()) continue;

            final script = buildFile.readAsStringSync();

            expect(
              script,
              isNot(contains("apply plugin: 'kotlin-android'")),
              reason:
                  '${plugin['name']} applies the Kotlin Gradle Plugin and '
                  'makes the Android build print the KGP warning.',
            );
            expect(
              script,
              isNot(contains('apply plugin: "kotlin-android"')),
              reason:
                  '${plugin['name']} applies the Kotlin Gradle Plugin and '
                  'makes the Android build print the KGP warning.',
            );
            expect(
              script,
              isNot(contains("id('org.jetbrains.kotlin.android')")),
              reason:
                  '${plugin['name']} applies the Kotlin Gradle Plugin and '
                  'makes the Android build print the KGP warning.',
            );
            expect(
              script,
              isNot(contains('id("org.jetbrains.kotlin.android")')),
              reason:
                  '${plugin['name']} applies the Kotlin Gradle Plugin and '
                  'makes the Android build print the KGP warning.',
            );
          }
        }
      }
    });

    test('the Android build uses the built-in Kotlin of AGP', () {
      // AGP 9 compiles the Kotlin sources of the app and of every Flutter
      // plugin itself. The Kotlin Gradle Plugin is deprecated and makes AGP
      // print a warning for every sub-project of the build, so it must not
      // be declared any more.
      final properties = File('android/gradle.properties').readAsStringSync();

      expect(
        properties,
        contains('android.builtInKotlin=true'),
        reason: 'The built-in Kotlin of AGP has to be enabled.',
      );
      expect(
        properties,
        contains('android.newDsl=true'),
        reason:
            'AGP 9 uses the new DSL by default; the opt-out is deprecated '
            'and is removed in AGP 10.',
      );
      // The reason for the flag has to stay in the file.
      expect(properties, contains('built-in Kotlin'));

      final settings = File('android/settings.gradle.kts').readAsStringSync();

      // The comment of the file mentions the plugin, so the declaration
      // itself is what has to be gone.
      expect(
        settings,
        isNot(contains('id("org.jetbrains.kotlin.android")')),
        reason:
            'The Kotlin Gradle Plugin must not be declared any more — AGP 9 '
            'compiles the Kotlin sources itself.',
      );
      expect(
        settings,
        isNot(contains("id('org.jetbrains.kotlin.android')")),
        reason:
            'The Kotlin Gradle Plugin must not be declared any more — AGP 9 '
            'compiles the Kotlin sources itself.',
      );

      // The `kotlin { compilerOptions { … } }` block replaces the old
      // `android.kotlinOptions { … }` DSL.
      final appBuild = File('android/app/build.gradle.kts').readAsStringSync();

      expect(appBuild, contains('kotlin {'));
      expect(appBuild, contains('compilerOptions {'));
      expect(
        appBuild,
        isNot(contains('kotlinOptions {')),
        reason: 'The old `android.kotlinOptions` DSL does not exist any more.',
      );
    });
  });
}

/// The version of a package inside the lock file, or `null`.
String? _versionInLock(String lock, String package) {
  final match = RegExp(
    '^  $package:\\n(?:.*\\n)*?    version: "([^"]+)"',
    multiLine: true,
  ).firstMatch(lock);

  return match?.group(1);
}

/// The major part of a version, e.g. `8` of `8.2.0`.
String _major(String version) => version.split('.').first;

/// Whether [version] is at least [minimum].
bool _atLeast(String version, String minimum) {
  final current = version.split('.').map(int.parse).toList();
  final wanted = minimum.split('.').map(int.parse).toList();

  for (var i = 0; i < wanted.length; i++) {
    final left = i < current.length ? current[i] : 0;
    final right = wanted[i];

    if (left != right) return left > right;
  }

  return true;
}
