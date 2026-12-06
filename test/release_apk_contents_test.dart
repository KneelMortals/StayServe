import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tools/check_release_apk_contents.dart';

/// The contents of the Android release APKs.
///
/// A release APK which does not carry the AOT library of the Dart code
/// (`libapp.so`) cannot start the app: the Flutter engine finds no code to
/// run. The size limit of the CI does not catch it — the APK is *smaller*
/// without the library.
///
/// The build of this machine produced such an APK once: the state of the
/// build folder was a mixture of two builds, and the AOT library was left
/// out of the package. The check below is the safety net against it.
void main() {
  group('the contents of a release APK', () {
    late Directory workspace;

    setUp(() {
      workspace = Directory.systemTemp.createTempSync('stayserve-apk');
    });

    tearDown(() {
      if (workspace.existsSync()) {
        workspace.deleteSync(recursive: true);
      }
    });

    /// Builds a ZIP archive (an APK is one) with the given files.
    String buildApk(String name, Map<String, String> files) {
      final folder = Directory('${workspace.path}/$name')..createSync();
      for (final entry in files.entries) {
        File('${folder.path}/${entry.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }

      final archive = '${workspace.path}/$name.apk';
      final result = Process.runSync('zip', [
        '-r',
        '-q',
        archive,
        '.',
      ], workingDirectory: folder.path);
      expect(result.exitCode, 0, reason: 'the test APK could not be built');

      return archive;
    }

    test('an APK with the AOT library is complete', () {
      final apk = buildApk('good', {
        'lib/arm64-v8a/libapp.so': 'the code of the app',
        'lib/arm64-v8a/libflutter.so': 'the engine',
        'AndroidManifest.xml': '<manifest/>',
      });

      final contents = checkApk(apk);

      expect(contents.isComplete, isTrue);
      expect(contents.missingLibraries, isEmpty);
    });

    test('an APK without the AOT library is refused', () {
      // The engine is there, the code of the app is not: the app would
      // die on the first frame.
      final apk = buildApk('without-code', {
        'lib/arm64-v8a/libflutter.so': 'the engine',
        'AndroidManifest.xml': '<manifest/>',
      });

      final contents = checkApk(apk);

      expect(contents.isComplete, isFalse);
      expect(contents.missingLibraries, contains('libapp.so'));
    });

    test('an APK without the engine is refused', () {
      final apk = buildApk('without-engine', {
        'lib/arm64-v8a/libapp.so': 'the code of the app',
        'AndroidManifest.xml': '<manifest/>',
      });

      final contents = checkApk(apk);

      expect(contents.isComplete, isFalse);
      expect(contents.missingLibraries, contains('libflutter.so'));
    });

    test('a file which is not an archive is refused', () {
      final apk = File('${workspace.path}/broken.apk')
        ..writeAsStringSync('this is not a ZIP archive');
      final path = apk.path;

      expect(() => checkApk(path), throwsFormatException);
    });

    test('the list of the APKs names the ones which are incomplete', () {
      final good = buildApk('good', {
        'lib/arm64-v8a/libapp.so': 'the code of the app',
        'lib/arm64-v8a/libflutter.so': 'the engine',
      });
      final broken = buildApk('broken', {
        'lib/arm64-v8a/libflutter.so': 'the engine',
      });

      final incomplete = checkApks([good, broken]);

      expect(incomplete, hasLength(1));
      expect(incomplete.first.path, broken);
    });
  });
}
