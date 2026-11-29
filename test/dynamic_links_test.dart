import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The calls of the Firebase Auth SDK which need Firebase Dynamic Links.
///
/// Firebase shut the Dynamic Links service down on 25 August 2025. The
/// email-link sign-in of a mobile app and the OAuth flow of an Android app
/// with an old Authentication SDK stop working with it.
///
/// StayServe signs in with an email and a **password**; the mail with a code
/// comes from the own Cloud Functions and carries no link at all. The test
/// makes sure that no dynamic link comes back into the app.
const List<String> forbiddenCalls = [
  'sendSignInLinkToEmail',
  'isSignInWithEmailLink',
  'signInWithEmailLink',
  'getDynamicLink',
  'dynamicLinkParameters',
  'FirebaseDynamicLinks',
];

/// The Dart files of a directory.
List<File> dartSourcesOf(String directory) {
  final files = <File>[];
  for (final entity in Directory(directory).listSync(recursive: true)) {
    if (entity is! File) continue;
    if (!entity.path.endsWith('.dart')) continue;
    if (entity.path.contains('/generated/')) continue;
    files.add(entity);
  }
  return files;
}

/// Compares two versions such as "23.1.0" and "23.2".
bool atLeast(String version, String wanted) {
  final parts = version.split('.').map((part) => int.tryParse(part) ?? 0);
  final target = wanted.split('.').map((part) => int.tryParse(part) ?? 0);
  for (var i = 0; i < 3; i++) {
    final left = i < parts.length ? parts.elementAt(i) : 0;
    final right = i < target.length ? target.elementAt(i) : 0;
    if (left != right) return left > right;
  }
  return true;
}

void main() {
  group('the app does not use Firebase Dynamic Links', () {
    test('the package firebase_dynamic_links is not a dependency', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(
        pubspec.contains('firebase_dynamic_links'),
        isFalse,
        reason: 'the Dynamic Links service was shut down on 25 August 2025',
      );
    });

    test('no source of the app calls a dynamic-link function', () {
      final offenders = <String>[];
      for (final file in [
        ...dartSourcesOf('lib'),
        ...dartSourcesOf('functions/src'),
      ]) {
        final content = file.readAsStringSync();
        for (final call in forbiddenCalls) {
          if (content.contains(call)) {
            offenders.add('\${file.path} calls $call');
          }
        }
        if (content.contains('.page.link')) {
          offenders.add('\${file.path} names a page.link host');
        }
      }
      expect(offenders, isEmpty);
    });

    test('the Android app has no dynamic-link host', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest.contains('page.link'), isFalse);
      expect(manifest.contains('firebaseapp.com'), isFalse);
    });

    test('the iOS app has no dynamic-link host', () {
      final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(infoPlist.contains('page.link'), isFalse);
    });

    test(
      'the Android app uses the Authentication SDK without dynamic links',
      () {
        final gradle = File('android/app/build.gradle.kts').readAsStringSync();
        final version = RegExp(
          r'firebase-auth:([0-9.]+)',
        ).firstMatch(gradle)?.group(1);
        expect(
          version,
          isNotNull,
          reason: 'the version of the Firebase Authentication SDK is pinned',
        );
        expect(
          atLeast(version!, '23.1.0'),
          isTrue,
          reason:
              'the SDK 23.1.0 replaced the dynamic-link OAuth flow with '
              'startActivityForSignInWithProvider',
        );
      },
    );

    test('the email sign-in asks for a password', () {
      final authService = File(
        'lib/firebase/auth/auth_service.dart',
      ).readAsStringSync();
      expect(authService.contains('signInWithEmailAndPassword'), isTrue);
      for (final call in forbiddenCalls) {
        expect(authService.contains(call), isFalse);
      }
    });

    test('the mail of the app carries a code and no link', () {
      final otp = File('functions/src/otp.ts').readAsStringSync();
      expect(otp.contains('sendEmail'), isTrue);
      expect(otp.contains('page.link'), isFalse);
      expect(otp.contains('__/auth/action'), isFalse);
    });
  });
}
