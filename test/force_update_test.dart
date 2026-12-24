import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/core/constants/app_constants.dart';
import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/features/auth/presentation/providers/remote_config_providers.dart';
import 'package:stayserve/features/auth/presentation/screens/splash_screen.dart';
import 'package:stayserve/firebase/admin/admin_repository.dart';
import 'package:stayserve/firebase/auth/auth_service.dart';
import 'package:stayserve/firebase/functions/functions_service.dart';
import 'package:stayserve/firebase/remote_config/remote_config_service.dart';
import 'package:stayserve/services/location_service.dart';

import 'support/audit_fakes.dart';

ForceUpdateResult _forceUpdateResult({
  bool isUpdateRequired = true,
  bool isForceUpdate = true,
  String updateUrlAndroid =
      'https://play.google.com/store/apps/details?id=com.stayserve.stayserve',
  String updateUrlIos = 'https://apps.apple.com/app/stayserve/id0000000000',
}) {
  return ForceUpdateResult(
    isUpdateRequired: isUpdateRequired,
    isForceUpdate: isForceUpdate,
    currentVersion: '1.0.2',
    latestVersion: '1.0.3',
    minVersion: '1.0.3',
    message: 'Please update StayServe to continue.',
    updateUrlAndroid: updateUrlAndroid,
    updateUrlIos: updateUrlIos,
    maintenanceMode: false,
    maintenanceMessage: '',
  );
}

class _RecordingHttpsCallable implements HttpsCallable {
  _RecordingHttpsCallable(this.calls);

  final List<dynamic> calls;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    calls.add(parameters);
    return _CallableResult(<String, dynamic>{}) as HttpsCallableResult<T>;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Only call() is used in this test');
}

class _CallableResult implements HttpsCallableResult<dynamic> {
  _CallableResult(this.data);

  @override
  final dynamic data;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingFirebaseFunctions implements FirebaseFunctions {
  final List<String> names = [];
  final List<dynamic> calls = [];

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    names.add(name);
    return _RecordingHttpsCallable(calls);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Only httpsCallable() is used in this test');
}

void main() {
  group('version comparison fails open safely', () {
    test('dotted versions compare numerically', () {
      expect(compareAppVersions('1.0.2', '1.0.3'), -1);
      expect(compareAppVersions('1.0.3', '1.0.3'), 0);
      expect(compareAppVersions('1.1.0', '1.0.9'), 1);
      expect(compareAppVersions('1.0', '1.0.0'), 0);
    });

    test('leading v and build metadata are accepted', () {
      expect(parseAppVersion('v1.0.3+4'), [1, 0, 3]);
      expect(compareAppVersions('1.0.3+4', '1.0.3'), 0);
    });

    test('malformed versions do not throw or force an update', () {
      expect(parseAppVersion('latest'), isNull);
      expect(parseAppVersion('1.0.3.4'), isNull);
      expect(parseAppVersion(''), isNull);
      expect(compareAppVersions('1.0.2', 'latest'), 0);
      expect(compareAppVersions('latest', '1.0.3'), 0);
    });

    test('Remote Config refreshes at most every five minutes', () {
      expect(remoteConfigMinimumFetchInterval, const Duration(minutes: 5));
    });
  });

  group('the update link belongs to the running platform', () {
    test('Android opens the Android URL', () {
      final result = _forceUpdateResult();
      expect(
        updateUrlForPlatform(
          result,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        result.updateUrlAndroid,
      );
    });

    test('iOS opens the iOS URL, never the Android one', () {
      final result = _forceUpdateResult();
      expect(
        updateUrlForPlatform(
          result,
          platform: TargetPlatform.iOS,
          isWeb: false,
        ),
        result.updateUrlIos,
      );
    });

    test('a missing platform URL does not fall back to the other store', () {
      final result = _forceUpdateResult(updateUrlAndroid: '');
      expect(
        updateUrlForPlatform(
          result,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isEmpty,
      );
    });

    test('the web build has no store link', () {
      final result = _forceUpdateResult();
      expect(
        updateUrlForPlatform(
          result,
          platform: TargetPlatform.android,
          isWeb: true,
        ),
        isEmpty,
      );
    });

    test('messages name the right store', () {
      expect(
        updateStoreName(platform: TargetPlatform.android, isWeb: false),
        'the Play Store',
      );
      expect(
        updateStoreName(platform: TargetPlatform.iOS, isWeb: false),
        'the App Store',
      );
    });
  });

  group('the forced update dialog is a hard gate', () {
    late List<String> launchedUrls;

    setUp(() {
      launchedUrls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            (call) async {
              if (call.method == 'launch') {
                final args = call.arguments as Map<dynamic, dynamic>;
                launchedUrls.add(args['url'] as String);
                return true;
              }
              return true;
            },
          );
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            null,
          );
    });

    Future<void> pumpSplash(
      WidgetTester tester,
      ForceUpdateResult result,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
            authStateProvider.overrideWith((ref) => Stream.value(null)),
            forceUpdateCheckProvider.overrideWith((ref) async => result),
            adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
            locationServiceProvider.overrideWithValue(FakeLocationService()),
          ],
          child: const MaterialApp(home: SplashScreen()),
        ),
      );
      // The splash spinner never stops, so pump the dialog transition
      // explicitly instead of waiting for the tree to settle forever.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets(
      'barrier taps and the system back button cannot dismiss it; Android opens the Play Store link',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final result = _forceUpdateResult();
        await pumpSplash(tester, result);

        expect(find.text('Update Required'), findsOneWidget);
        expect(find.text('Later'), findsNothing);

        // Tapping outside the dialog.
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Update Required'), findsOneWidget);

        // The Android system back button.
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Update Required'), findsOneWidget);

        await tester.tap(find.text('Update Now'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(launchedUrls, [result.updateUrlAndroid]);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets('iOS opens the App Store link, not the Play Store link', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final result = _forceUpdateResult();
      await pumpSplash(tester, result);

      await tester.tap(find.text('Update Now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(launchedUrls, [result.updateUrlIos]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'a missing Android link shows the Play Store message and launches nothing',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await pumpSplash(tester, _forceUpdateResult(updateUrlAndroid: ''));

        await tester.tap(find.text('Update Now'));
        await tester.pump();

        expect(launchedUrls, isEmpty);
        expect(
          find.text(
            'The update link is not available. Please update StayServe from '
            'the Play Store.',
          ),
          findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'the maintenance dialog blocks back and barrier, and OK retries startup',
      (tester) async {
        var checks = 0;
        final maintenance = ForceUpdateResult(
          isUpdateRequired: false,
          isForceUpdate: false,
          currentVersion: '1.0.3',
          latestVersion: '1.0.3',
          minVersion: '1.0.0',
          message: '',
          updateUrlAndroid: '',
          updateUrlIos: '',
          maintenanceMode: true,
          maintenanceMessage: 'Back in a few minutes.',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
              authStateProvider.overrideWith((ref) => Stream.value(null)),
              forceUpdateCheckProvider.overrideWith((ref) async {
                checks++;
                return checks == 1 ? maintenance : _forceUpdateResult();
              }),
              adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
              locationServiceProvider.overrideWithValue(FakeLocationService()),
            ],
            child: const MaterialApp(home: SplashScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Under Maintenance'), findsOneWidget);
        expect(find.text('Back in a few minutes.'), findsOneWidget);

        // Tapping outside the dialog.
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Under Maintenance'), findsOneWidget);

        // The Android system back button.
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Under Maintenance'), findsOneWidget);

        // OK dismisses the dialog and starts a fresh start-up attempt.
        await tester.tap(find.text('OK'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(checks, 2);
        expect(find.text('Under Maintenance'), findsNothing);
        expect(find.text('Update Required'), findsOneWidget);
      },
    );
  });

  group('callables carry the versioned client envelope', () {
    test(
      'parameters and null payloads are wrapped with version and platform',
      () async {
        final fake = _RecordingFirebaseFunctions();
        final service = FunctionsService(fake);

        await service.callFunction(
          'createJoinRequest',
          parameters: {'roomId': 'room-1'},
        );
        await service.callFunction('syncAuthProfile');

        expect(fake.names, ['createJoinRequest', 'syncAuthProfile']);
        final expectedMeta = <String, dynamic>{
          'clientVersion': AppConstants.appVersion,
          'platform': callableClientPlatform(),
        };
        expect(fake.calls[0], {
          callableEnvelopeKey: expectedMeta,
          'data': {'roomId': 'room-1'},
        });
        expect(fake.calls[1], {
          callableEnvelopeKey: expectedMeta,
          'data': null,
        });
      },
    );
  });
}
