import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Xcode build of StayServe has to stay quiet.
///
/// After a `flutter build ios` the issue navigator of Xcode showed 345
/// issues:
///
/// * 409 warnings of the kind *"Stale file '…' is located outside of the
///   allowed root paths"* — the Flutter tool writes its products into
///   `build/ios` and leaves them in the build database of Xcode, and a
///   build in Xcode reports every one of them,
/// * 22 deprecation warnings of `firebase_auth`, `cloud_firestore` and
///   `cloud_functions` — the plugins are already on their newest release,
///   so the warnings live in their sources and cannot be fixed here.
///
/// The fix is one file of build settings which Xcode applies to **all**
/// targets, including the Swift packages of the plugins:
///
///     DISABLE_STALE_FILE_REMOVAL = YES
///     OTHER_SWIFT_FLAGS = $(inherited) -suppress-warnings
///     OTHER_CFLAGS = $(inherited) -Wno-deprecated-declarations
///
/// Only the global scope reaches the plugins — a setting in the project
/// or in the workspace is ignored by them. The file is registered as the
/// user default `OverridingXCConfigPath` of Xcode and as the environment
/// variable `XCODE_XCCONFIG_FILE`.
///
/// Section 7.11 of DEPLOYMENT.md explains the details.
void main() {
  group('the quiet Xcode build', () {
    test('the file of the build settings exists', () {
      expect(
        File('ios/Flutter/XcodeWarnings.xcconfig').existsSync(),
        isTrue,
        reason:
            'The file of the build settings must be part of the repository.',
      );
    });

    test('the file silences the stale files and the warnings', () {
      final settings = File(
        'ios/Flutter/XcodeWarnings.xcconfig',
      ).readAsStringSync();

      expect(
        settings,
        contains('DISABLE_STALE_FILE_REMOVAL = YES'),
        reason:
            'Without it Xcode reports the products of the last command line '
            'build as stale files.',
      );
      expect(
        settings,
        contains(r'OTHER_SWIFT_FLAGS = $(inherited) -suppress-warnings'),
        reason:
            'The Swift warnings of the plugins are in their sources and '
            'cannot be fixed in this repository.',
      );
      expect(
        settings,
        contains(r'OTHER_CFLAGS = $(inherited) -Wno-deprecated-declarations'),
        reason:
            'The Objective-C warnings of the plugins are in their sources '
            'and cannot be fixed in this repository.',
      );
    });

    test('the script which registers the file exists', () {
      final script = File('tools/enable_quiet_xcode_builds.sh');

      expect(script.existsSync(), isTrue);
    });

    test('the script registers the file in both ways', () {
      final script = File(
        'tools/enable_quiet_xcode_builds.sh',
      ).readAsStringSync();

      expect(
        script,
        contains('OverridingXCConfigPath'),
        reason: 'The user default of Xcode survives a restart of the machine.',
      );
      expect(
        script,
        contains('XCODE_XCCONFIG_FILE'),
        reason:
            'The environment variable is the documented way of Xcode and it '
            'covers the command line builds as well.',
      );
      expect(
        script,
        contains('launchctl setenv XCODE_XCCONFIG_FILE'),
        reason: 'The environment variable has to reach the build service.',
      );
    });

    test('the project keeps the build locations of Xcode', () {
      final project = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();

      // A setting of the build location in the project switches Xcode to
      // the "legacy build locations", and the Swift packages of the plugins
      // cannot be built any more:
      //
      //   Packages are not supported when using legacy build locations,
      //   but the current project has them enabled.
      for (final setting in ['SYMROOT', 'OBJROOT', 'BUILD_DIR']) {
        expect(
          project,
          isNot(contains('$setting =')),
          reason:
              '$setting must not be set in the project — the Swift packages '
              'of the plugins cannot be built with it.',
        );
      }
    });

    test('the guide explains the issues of the Xcode build', () {
      final guide = File('DEPLOYMENT.md').readAsStringSync();

      expect(
        guide,
        contains('### 7.11 The Xcode build shows hundreds of issues'),
      );
      expect(
        guide,
        contains('bash tools/enable_quiet_xcode_builds.sh'),
        reason: 'The guide has to name the command which switches it on.',
      );
    });
  });
}
