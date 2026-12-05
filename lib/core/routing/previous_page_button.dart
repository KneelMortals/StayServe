import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/presentation/providers/auth_provider.dart';
import 'app_router.dart';
import 'navigation_history.dart';

/// The button in the app bar which leads back to the page the user came
/// from.
///
/// ## Why the app needs it
///
/// The navigation of StayServe uses `context.go(...)`, which **replaces**
/// the navigation stack instead of pushing onto it. That is the right thing
/// for a bottom navigation bar — the tabs should not pile up — but it means
/// that a screen which is opened that way has **no** back button of its
/// own: the app bar of the support screen and of the notifications screen
/// showed nothing which led out of them.
///
/// On Android the system back button still worked — the guard of
/// `BackToPreviousPage` sees to it. On an iPhone there is no system back
/// button at all, so the user was stuck on the screen: the only way out was
/// to sign out and sign in again.
///
/// The button therefore reads the page the user came from out of the
/// navigation history and goes there. The history is changed exactly as the
/// guard changes it, so the system back button and the button of the app
/// bar always agree.
class PreviousPageButton extends ConsumerWidget {
  /// The button itself.
  const PreviousPageButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(navigationHistoryProvider);
    final previous = history.previous;

    // Without a page to go back to the button leads to the dashboard of
    // the role — the one place which always exists.
    final role = ref.watch(userRoleProvider);
    final target = previous ?? homeForRole(role);

    // A **real** back button — not a plain icon. The app bar of the screen
    // looks like every other app bar of the app, and the button is found by
    // the tests which walk through the app.
    return BackButton(
      onPressed: () {
        // The history is changed first, so the system back button and this
        // button always lead to the same page.
        final previousPage = ref.read(navigationHistoryProvider).back();
        context.go(previousPage ?? target);
      },
    );
  }
}
