import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/features/auth/presentation/screens/login_screen.dart';

/// The sign-in of the login screen.
///
/// A successful sign-in sends the user to the home screen of the role, and
/// the login screen is disposed with it. The code after the sign-in read the
/// provider of the **widget** — and a widget which is disposed throws
/// "Cannot use ref after the widget was disposed". The exception showed up
/// in the log of the app and it broke the walkthrough on the device.
void main() {
  testWidgets('survives the screen which is disposed by the sign-in', (
    tester,
  ) async {
    late GoRouter router;

    // The fake signs the user in and sends them to the home screen — the
    // screen of the sign-in is disposed while the sign-in is still running.
    final controller = _NavigatingAuthController(() => router.go('/home'));

    router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (context, state) => const LoginScreen(),
        ),
        GoRoute(
          path: '/home',
          builder: (context, state) => const Scaffold(body: Text('HOME')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authControllerProvider.overrideWith(() => controller)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'asha@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'StayServe-Test-123!',
    );
    await tester.tap(find.text('Sign In'));

    // The sign-in navigates away while it is running: the first delay lets
    // the navigation start, the frame in between disposes the login screen,
    // and the second delay lets the sign-in finish on a screen which is
    // gone.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    expect(find.text('HOME'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// The sign-in which sends the user away while it runs.
class _NavigatingAuthController extends AuthController {
  _NavigatingAuthController(this._navigate);

  final void Function() _navigate;

  @override
  Future<void> build() async {}

  @override
  Future<void> signIn({required String email, required String password}) async {
    _navigate();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
