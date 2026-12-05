import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The folder of the iOS icons.
const String iconFolder = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';

/// The colour type of a PNG file.
///
/// The byte lies in the header of the file:
///
/// | byte | meaning                                        |
/// |------|------------------------------------------------|
/// | 0    | the length of the signature (8)                 |
/// | 12   | the length of the "IHDR" chunk (13)             |
/// | 24   | the width                                      |
/// | 28   | the height                                     |
/// | 25   | the colour type                                |
///
/// The colour type 6 is "RGBA" — the file has an alpha channel. App Store
/// Connect refuses an app icon with an alpha channel, because the icon of an
/// iOS app is never transparent.
int? pngColourType(File file) {
  final bytes = file.readAsBytesSync();
  if (bytes.length < 29) return null;
  // The signature of a PNG file.
  const List<int> signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return null;
  }
  return bytes[25];
}

/// The size of a PNG file in pixels.
List<int>? pngSize(File file) {
  final bytes = file.readAsBytesSync();
  if (bytes.length < 24) return null;
  final data = ByteData.sublistView(bytes);
  return [data.getUint32(16), data.getUint32(20)];
}

void main() {
  group('the iOS release of the app', () {
    test('targets the iOS version which the plugins need', () {
      final project = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();
      final targets = RegExp(
        r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);',
      ).allMatches(project).map((match) => match.group(1)!).toList();

      expect(targets, isNotEmpty);
      for (final target in targets) {
        final parts = target.split('.').map(int.parse).toList();
        // The Flutter tool raises the target to 15.0 when a plugin needs it.
        // A lower value in the repository would make every build rewrite the
        // project file.
        expect(
          parts[0] * 100 + parts[1],
          greaterThanOrEqualTo(1500),
          reason: 'the deployment target is $target',
        );
      }
    });

    test('shows the name of the product under the icon', () {
      final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        RegExp(
          r'<key>CFBundleDisplayName</key>\s*<string>([^<]+)</string>',
        ).firstMatch(infoPlist)?.group(1),
        'StayServe',
      );
    });

    test('declares that the app uses no non-exempt encryption', () {
      final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        RegExp(
          r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>',
        ).hasMatch(infoPlist),
        isTrue,
      );
    });

    test('uses one bundle id in the project and in the Firebase app', () {
      final project = File(
        'ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync();
      final googleServices = File(
        'ios/Runner/GoogleService-Info.plist',
      ).readAsStringSync();

      final bundleId = RegExp(
        r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);',
      ).firstMatch(project)?.group(1);
      expect(bundleId, 'com.stayserve.stayserve');

      final firebaseBundleId = RegExp(
        r'<key>BUNDLE_ID</key>\s*<string>([^<]+)</string>',
      ).firstMatch(googleServices)?.group(1);
      expect(firebaseBundleId, bundleId);
    });

    test('explains every permission the app asks for', () {
      final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      // The app reads the location and the photo library.
      expect(infoPlist, contains('NSLocationWhenInUseUsageDescription'));
      expect(infoPlist, contains('NSPhotoLibraryUsageDescription'));
    });

    test('every icon has the size of its slot and no alpha channel', () {
      final contents =
          jsonDecode(File('$iconFolder/Contents.json').readAsStringSync())
              as Map<String, dynamic>;
      final images = (contents['images'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

      expect(images, isNotEmpty);
      for (final image in images) {
        final filename = image['filename'] as String?;
        if (filename == null) continue;
        final file = File('$iconFolder/$filename');

        expect(file.existsSync(), isTrue, reason: filename);

        // The colour type 6 is "RGBA" — App Store Connect refuses it.
        expect(
          pngColourType(file),
          isNot(6),
          reason: '$filename must not have an alpha channel',
        );

        // The size of the slot, for example 20x20 at 3x means 60 pixels.
        final slot = (image['size'] as String).split('x').first;
        final scale = (image['scale'] as String).replaceAll('x', '');
        final expected = double.parse(slot) * double.parse(scale);
        final size = pngSize(file)!;
        expect(
          size[0],
          expected.round(),
          reason: '$filename is ${size[0]} pixels wide',
        );
        expect(size[1], expected.round(), reason: filename);
      }
    });

    test('the icon set has the icon of the App Store', () {
      final file = File('$iconFolder/Icon-App-1024x1024@1x.png');
      expect(file.existsSync(), isTrue);
      expect(pngSize(file), [1024, 1024]);
    });

    test('asks for the push environment of the production build', () {
      final entitlements = File(
        'ios/Runner/Runner.entitlements',
      ).readAsStringSync();
      expect(
        RegExp(
          r'<key>aps-environment</key>\s*<string>\$\(APS_ENVIRONMENT\)</string>',
        ).hasMatch(entitlements),
        isTrue,
      );
    });
  });
}
