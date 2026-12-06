import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The build output of the project has to lie outside the synchronised
/// area of the Desktop.
///
/// The project lives in `~/Desktop`, and the Desktop is synchronised by
/// iCloud Drive. The file provider of iCloud marks every **folder** it
/// creates inside the synchronised area with the attribute
/// `com.apple.FinderInfo`. The Flutter framework is a **bundle** — it has
/// an `Info.plist` — and `codesign` refuses a bundle whose folder carries
/// the Finder information:
///
///     resource fork, Finder information, or similar detritus not allowed
///
/// The Flutter tool removes the attribute of the binary, but not of the
/// folder around it, so the iOS build failed with the unhelpful message
/// "Uncategorized (Xcode): Exited with status code 255".
///
/// The durable fix is a **link**: the `build` folder of the project becomes
/// a link to a folder outside the synchronised area. Everything keeps
/// working — the tools of the project all use the path `build`, and the
/// link leads them to the real folder.
///
/// These tests check that the fix stays in place: the script exists, the
/// runners call it before they build, and git ignores the link.
void main() {
  group('the build output outside the synchronised area', () {
    test('the script which prepares the folder exists', () {
      final script = File('tools/prepare_build_dir.sh');

      expect(script.existsSync(), isTrue);
    });

    test('the script moves the folder out of the synchronised area', () {
      final script = File('tools/prepare_build_dir.sh').readAsStringSync();

      // The folder of the output outside the synchronised area.
      expect(script, contains(r'Library/Application Support/StayServe/build'));
      // The variable which allows another place.
      expect(script, contains(r'STAYSERVE_BUILD_DIR'));
      // The marker of the file provider of iCloud.
      expect(script, contains('com.apple.file-provider-domain-id'));
      // The link replaces the folder.
      expect(script, contains(r'ln -s "$TARGET" "$ROOT/build"'));
    });

    test('the script reports the state without changing anything', () {
      final script = File('tools/prepare_build_dir.sh').readAsStringSync();

      expect(script, contains('--check'));
      expect(script, contains('CHECK_ONLY=1'));
    });

    test('the runners call the script before they build', () {
      for (final runner in [
        'tools/run_ios_simulator.sh',
        'tools/run_android_emulator.sh',
      ]) {
        final content = File(runner).readAsStringSync();

        expect(
          content,
          contains('prepare_build_dir.sh'),
          reason: '$runner has to prepare the build folder.',
        );

        // The preparation has to happen **before** the build starts.
        expect(
          content.indexOf('prepare_build_dir.sh'),
          lessThan(content.indexOf('flutter build')),
          reason: '$runner has to prepare the folder before the build.',
        );
      }
    });

    test('git ignores the link of the build folder', () {
      final ignored = File('.gitignore').readAsStringSync();

      // A link is not a folder, so the pattern has to match both.
      expect(ignored, contains('/build\n'));
      expect(ignored, contains('/build*/'));
    });

    test('the guide explains the cause and the fix', () {
      final guide = File('DEPLOYMENT.md').readAsStringSync();

      expect(guide, contains('resource fork, Finder information'));
      expect(guide, contains('prepare_build_dir.sh'));
    });
  });
}
