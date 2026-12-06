import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/features/auth/presentation/providers/remote_config_providers.dart';
import 'package:stayserve/features/auth/presentation/screens/splash_screen.dart';
import 'package:stayserve/firebase/admin/admin_repository.dart';
import 'package:stayserve/firebase/auth/auth_service.dart';
import 'package:stayserve/models/user_model.dart';
import 'package:stayserve/services/location_service.dart';

import 'support/audit_fakes.dart';

/// The repository of an account which the server removed.
///
/// The account is gone, but the identity token on the device is still valid
/// — Firebase keeps it for up to an hour. The read of the profile is denied
/// by the Firestore rules, which is what the app sees on the next start.
class _RemovedAccountRepository extends FakeAuthRepository {
  bool signedOut = false;

  final Object failure;

  _RemovedAccountRepository({required this.failure});

  @override
  User? get currentUser =>
      MockUser(uid: 'removed-user', email: 'removed@example.test');

  @override
  Future<UserModel?> getUserProfile(String uid) async => throw failure;

  @override
  Future<void> signOut() async {
    signedOut = true;
  }
}

GoRouter _router() {
  return GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('the login screen'))),
      ),
    ],
  );
}

Future<void> _startTheApp(
  WidgetTester tester, {
  required AuthRepository repository,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(repository),
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        forceUpdateCheckProvider.overrideWith(
          (ref) async => ForceUpdateResult(
            isUpdateRequired: false,
            isForceUpdate: false,
            currentVersion: '1.0.0',
            latestVersion: '1.0.0',
            minVersion: '1.0.0',
            message: '',
            updateUrlAndroid: '',
            updateUrlIos: '',
            maintenanceMode: false,
            maintenanceMessage: '',
          ),
        ),
        adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
        // The launch-area configuration of the fake cannot be read, so the
        // app is open to everybody and the gate lets the user through.
        locationServiceProvider.overrideWithValue(
          LocationService.forTesting(isWeb: true),
        ),
      ],
      child: MaterialApp.router(routerConfig: _router()),
    ),
  );
  await tester.pumpAndSettle();
}

/// The start-up of the app when the account was removed.
///
/// The session of a removed account cannot be restored: the identity token
/// on the device stays valid for up to an hour, but the Firestore rules
/// deny the read of the profile — every single time.
///
/// The app used to keep the session and to offer a "Try again" button. The
/// user was stuck on the splash screen forever: the button could never work,
/// because the account was gone. The app signs the user out instead, so
/// the login screen appears and the user can sign in again.
void main() {
  testWidgets('a session of a removed account ends with the login screen', (
    tester,
  ) async {
    final repository = _RemovedAccountRepository(
      failure: FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message:
            'The caller does not have permission to execute the specified '
            'operation.',
      ),
    );

    await _startTheApp(tester, repository: repository);

    expect(repository.signedOut, isTrue);
    expect(find.text('the login screen'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a temporary failure keeps the session and offers a retry', (
    tester,
  ) async {
    // A network error is not a fact about the account: the session may
    // well be restored on the next try. The app must **not** sign the
    // user out because of it.
    final repository = _RemovedAccountRepository(
      failure: FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message: 'The service is currently unavailable.',
      ),
    );

    await _startTheApp(tester, repository: repository);

    expect(repository.signedOut, isFalse);
    expect(find.text('the login screen'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });
}
