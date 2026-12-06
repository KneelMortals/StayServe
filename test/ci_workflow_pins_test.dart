import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The GitHub Actions of the workflow have to be pinned to a **commit** of
/// their release and they have to be releases which run on the Node.js 24
/// runtime of the runners.
///
/// The releases before them run on Node.js 20, which the runners no longer
/// support: every job printed
///
///   ! Node.js 20 is deprecated. The following actions target Node.js 20
///   but are being forced to run on Node.js 24: actions/checkout@…, …
///
/// and `actions/setup-java` v1 to v4 are deprecated outright
/// ("setup-java v4 is deprecated and will no longer receive updates").
void main() {
  group('the pins of the GitHub Actions', () {
    const workflow = '.github/workflows/ci.yml';

    late String source;

    setUpAll(() {
      source = File(workflow).readAsStringSync();
    });

    test('every action is pinned to a commit of its release', () {
      final uses = RegExp(
        r'uses: ([^@\s]+)@([0-9a-f]{40}) # (v[0-9.]+)',
        multiLine: true,
      ).allMatches(source);

      expect(
        uses,
        isNotEmpty,
        reason: 'The workflow has to use actions at all.',
      );

      for (final match in uses) {
        final action = match.group(1)!;
        final sha = match.group(2)!;
        final version = match.group(3)!;

        expect(
          sha,
          matches(RegExp(r'^[0-9a-f]{40}$')),
          reason:
              '$action has to be pinned to a commit (40 hexadecimal '
              'characters), not to a tag: a tag can be moved, a commit '
              'cannot.',
        );
        expect(
          version,
          startsWith('v'),
          reason: '$action has to name its version next to the commit.',
        );
      }
    });

    test('no action of the workflow runs on the deprecated Node.js 20', () {
      // The first release of every action which runs on Node.js 24.
      const node24Versions = <String, String>{
        'actions/checkout': 'v5',
        'actions/setup-node': 'v5',
        'actions/setup-java': 'v5',
      };

      for (final entry in node24Versions.entries) {
        final match = RegExp(
          'uses: ${entry.key}@([0-9a-f]{40}) # (v[0-9.]+)',
        ).firstMatch(source);

        expect(
          match,
          isNotNull,
          reason: '${entry.key} has to be used by the workflow.',
        );

        final version = match!.group(2)!;

        expect(
          _atLeast(version, entry.value),
          isTrue,
          reason:
              '${entry.key} $version still runs on Node.js 20; the '
              'runners print a deprecation warning for it. The first '
              'release on Node.js 24 is ${entry.value}.',
        );
      }
    });

    test('the Java setup uses a release which is not deprecated', () {
      final match = RegExp(
        r'uses: actions/setup-java@[0-9a-f]{40} # (v[0-9.]+)',
      ).firstMatch(source);

      expect(match, isNotNull);

      // The versions v1 to v4 of the action are deprecated outright.
      expect(
        _atLeast(match!.group(1)!, 'v5'),
        isTrue,
        reason:
            'actions/setup-java ${match.group(1)} is deprecated; the '
            'releases v1 to v4 will not receive updates any more.',
      );
    });
  });
}

/// Whether the version `current` is at least the version `minimum`.
///
/// The versions are the major numbers of the releases (`v5`, `v7.2.0`).
bool _atLeast(String current, String minimum) {
  final left = _major(current);
  final right = _major(minimum);

  return left > right || (left == right && _patch(current) >= _patch(minimum));
}

/// The major number of a version, e.g. `7` of `v7.2.0`.
int _major(String version) {
  final digits = version.replaceFirst('v', '').split('.').first;

  return int.parse(digits);
}

/// The patch number of a version, e.g. `2` of `v7.2.0`.
int _patch(String version) {
  final parts = version.replaceFirst('v', '').split('.');

  return parts.length > 1 ? int.parse(parts[1]) : 0;
}
