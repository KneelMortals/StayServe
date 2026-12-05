import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/core/routing/navigation_history.dart';
import 'package:stayserve/core/routing/previous_page_button.dart';
import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/models/user_model.dart';

/// The button in the app bar which leads back to the page the user came
/// from.
///
/// The screens which are opened with \`context.go(...)\` replace the
/// navigation stack, so the app bar of them showed nothing which led out of
/// them. On Android the system back button still worked — the guard of
/// \`BackToPreviousPage\` sees to it — but on an iPhone there is no system
/// back button at all, so the user was stuck on the screen.
void main() {
  UserModel profile(UserRole role) {
    final now = DateTime.utc(2026, 1, 1);
    return UserModel(
      uid: 'user-1',
      name: 'Asha',
      email: 'asha@example.test',
      phone: '+919876500001',
      role: role,
      emailVerified: true,
      phoneVerified: true,
      registrationCompleted: true,
      roleClaimed: true,
      createdAt: now,
      updatedAt: now,
    );
  }

  GoRouter router() {
    return GoRouter(
      initialLocation: '/support',
      routes: [
        GoRoute(
          path: '/support',
          builder: (context, state) => Scaffold(
            appBar: AppBar(leading: const PreviousPageButton()),
            body: const Center(child: Text('SUPPORT')),
          ),
        ),
        GoRoute(
          path: '/student/profile',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('PROFILE'))),
        ),
        GoRoute(
          path: '/owner/dashboard',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('DASHBOARD'))),
        ),
      ],
    );
  }

  Future<void> show(
    WidgetTester tester, {
    required NavigationHistory history,
    required UserRole role,
  }) async {
    final goRouter = router();
    addTearDown(goRouter.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          navigationHistoryProvider.overrideWithValue(history),
          authSessionProvider.overrideWith(
            (ref) => Stream.value(
              AuthSession(
                user: MockUser(uid: 'user-1', email: 'asha@example.test'),
                profile: profile(role),
              ),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: goRouter),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('leads to the page the user came from', (tester) async {
    final history = NavigationHistory()
      ..record('/student/profile')
      ..record('/support');

    await show(tester, history: history, role: UserRole.student);

    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('PROFILE'), findsOneWidget);
    // The history is changed as well — the system back button and the button
    // of the app bar always agree.
    expect(history.locations, ['/student/profile']);
  });

  testWidgets('leads to the dashboard of the role when there is no page', (
    tester,
  ) async {
    final history = NavigationHistory();

    await show(tester, history: history, role: UserRole.owner);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('DASHBOARD'), findsOneWidget);
  });
}
