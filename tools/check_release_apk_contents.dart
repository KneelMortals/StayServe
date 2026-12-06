import 'dart:io';

/// The check of the contents of the Android release APKs.
///
/// An APK which does not carry the AOT library of the Dart code
/// (`libapp.so`) cannot start the app: the Flutter engine finds no code to
/// run and the app dies on the first frame.
///
/// The size limit of the CI does **not** catch this: an APK without the
/// library is *smaller*, so it passes the limit easily. The check below
/// looks at the files inside the APK instead.
const String aotLibrary = 'libapp.so';
const String engineLibrary = 'libflutter.so';

/// The libraries which every ABI of the APK has to carry.
const List<String> requiredLibraries = [aotLibrary, engineLibrary];

/// The result of the check of one APK.
class ApkContents {
  const ApkContents({
    required this.path,
    required this.entries,
    required this.missingLibraries,
  });

  /// The APK which was checked.
  final String path;

  /// The files inside the APK.
  final List<String> entries;

  /// The libraries which are not in the APK.
  final List<String> missingLibraries;

  /// Whether the APK carries everything the app needs to start.
  bool get isComplete => missingLibraries.isEmpty;
}

/// Reads the names of the files inside a ZIP archive (an APK is one).
///
/// The archive is read with the `unzip` command of the system: a release
/// APK is a normal ZIP file, and the command is on every machine which
/// builds the app.
List<String> readArchiveEntries(String path) {
  final result = Process.runSync('unzip', ['-Z1', path]);
  if (result.exitCode != 0) {
    throw FormatException(
      'The APK could not be read: ${result.stderr.toString().trim()}',
    );
  }
  return result.stdout
      .toString()
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
}

/// Checks one APK.
ApkContents checkApk(String path) {
  final entries = readArchiveEntries(path);
  final missing = <String>[];
  for (final library in requiredLibraries) {
    // The library lies in `lib/<abi>/`, so the name is enough for the check.
    final isThere = entries.any((entry) => entry.endsWith('/$library'));
    if (!isThere) missing.add(library);
  }
  return ApkContents(path: path, entries: entries, missingLibraries: missing);
}

/// Checks every APK of a list and returns the ones which are incomplete.
List<ApkContents> checkApks(List<String> paths) {
  final incomplete = <ApkContents>[];
  for (final path in paths) {
    final contents = checkApk(path);
    if (!contents.isComplete) incomplete.add(contents);
  }
  return incomplete;
}

Future<void> main(List<String> arguments) async {
  final paths = arguments.isEmpty
      ? Directory('build/app/outputs/flutter-apk')
            .listSync()
            .whereType<File>()
            .map((file) => file.path)
            .where((path) => path.endsWith('-release.apk'))
            .toList()
      : arguments;

  if (paths.isEmpty) {
    stderr.writeln('No release APK was found.');
    exitCode = 1;
    return;
  }

  var complete = true;
  for (final path in paths) {
    final contents = checkApk(path);
    if (contents.isComplete) {
      stdout.writeln('$path: the app can start');
      continue;
    }
    complete = false;
    stderr.writeln(
      '$path carries no ${contents.missingLibraries.join(' and ')}'
      ' — the app cannot start with this APK.',
    );
  }

  if (!complete) exitCode = 1;
}
