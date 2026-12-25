import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/features/owners/presentation/screens/owner_profile_screen.dart';
import 'package:stayserve/firebase/settings/platform_settings.dart';

import 'support/audit_fakes.dart';

void main() {
  testWidgets('the owner profile shows the live platform fee of the admin', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final user = auditMockUser(uid: 'owner-1', email: 'owner@example.test');
    final profile = auditUser(
      uid: 'owner-1',
      name: 'Test Owner',
      email: 'owner@example.test',
      role: UserRole.owner,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            (ref) => Stream.value(AuthSession(user: user, profile: profile)),
          ),
          // The admin set the commission to 45 % in Admin -> Settings.
          platformSettingsProvider.overrideWith(
            (ref) async => const PlatformSettings(feePercentage: 45),
          ),
        ],
        child: const MaterialApp(home: OwnerProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('45% — paid once, on the first payment'), findsOneWidget);
    expect(find.text('30% — paid once, on the first payment'), findsNothing);

    await tester.tap(find.text('Platform fee'));
    await tester.pumpAndSettle();
    expect(find.textContaining('45% platform fee'), findsOneWidget);
    expect(find.textContaining('30% platform fee'), findsNothing);
    expect(
      find.textContaining('As the room owner, you pay this fee.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('you pay the 45% fee to our UPI'),
      findsOneWidget,
    );
  });

  testWidgets('the owner fee dialog names the student as the payer', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final user = auditMockUser(uid: 'owner-1', email: 'owner@example.test');
    final profile = auditUser(
      uid: 'owner-1',
      name: 'Test Owner',
      email: 'owner@example.test',
      role: UserRole.owner,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            (ref) => Stream.value(AuthSession(user: user, profile: profile)),
          ),
          platformSettingsProvider.overrideWith(
            (ref) async =>
                const PlatformSettings(feePercentage: 45, feePayer: 'student'),
          ),
        ],
        child: const MaterialApp(home: OwnerProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // The tile keeps the concise live percentage; the dialog explains who pays.
    expect(find.text('45% — paid once, on the first payment'), findsOneWidget);

    await tester.tap(find.text('Platform fee'));
    await tester.pumpAndSettle();

    expect(find.textContaining('45% platform fee'), findsOneWidget);
    expect(
      find.textContaining('The student pays this fee — you never pay it.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('the student pays the 45% fee to our UPI'),
      findsOneWidget,
    );
    expect(find.textContaining('As the room owner, you pay'), findsNothing);
    expect(find.textContaining('30% platform fee'), findsNothing);
  });
}
