import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/core/routing/app_router.dart';
import 'package:stayserve/core/routing/navigation_history.dart';
import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/features/messaging/presentation/providers/messaging_providers.dart';
import 'package:stayserve/features/owners/presentation/screens/owner_profile_screen.dart';
import 'package:stayserve/features/students/presentation/screens/student_profile_screen.dart';
import 'package:stayserve/features/support/presentation/screens/help_support_screen.dart';
import 'package:stayserve/firebase/messaging/conversation_repository.dart';
import 'package:stayserve/models/messaging_model.dart';
import 'package:stayserve/models/user_model.dart';

import 'support/auth_identity_fakes.dart';

/// A phone-sized viewport.
const Size _phone = Size(360, 800);

/// A tall viewport, so that every entry of a profile is built at once.
const Size _tall = Size(360, 1800);

UserModel _profile(UserRole role) {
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

ConversationModel _supportConversation() {
  return ConversationModel(
    conversationId: 'SUPPORT-1',
    participants: const [adminSupportIdentity, 'user-1'],
    lastMessage: 'My booking is not visible.',
    lastMessageAt: DateTime.utc(2026, 1, 1),
    unreadCount: const {adminSupportIdentity: 1, 'user-1': 0},
    conversationType: 'adminSupport',
    adminId: adminSupportIdentity,
    roomTitle: 'StayServe Support',
    subject: 'Booking question',
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

GoRouter _router({String initialLocation = '/support'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/support',
        builder: (context, state) => const HelpSupportScreen(),
      ),
      GoRoute(
        path: '/chat/:conversationId',
        builder: (context, state) => Scaffold(
          body: Center(
            child: Text('CHAT ${state.pathParameters['conversationId']}'),
          ),
        ),
      ),
      GoRoute(
        path: '/student/profile',
        builder: (context, state) => const StudentProfileScreen(),
      ),
      GoRoute(
        path: '/owner/profile',
        builder: (context, state) => const OwnerProfileScreen(),
      ),
      GoRoute(
        path: '/student/messages',
        builder: (context, state) => const Scaffold(body: Text('MESSAGES')),
      ),
      GoRoute(
        path: '/owner/messages',
        builder: (context, state) => const Scaffold(body: Text('MESSAGES')),
      ),
      GoRoute(
        path: '/notifications',
        builder: (context, state) =>
            const Scaffold(body: Text('NOTIFICATIONS')),
      ),
    ],
  );
}

/// Every text which the screen shows.
List<String> _visibleTexts(WidgetTester tester) {
  final texts = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    final data = widget.data;
    if (data != null) texts.add(data);
  }
  return texts;
}

void main() {
  group('the help and support screen', () {
    testWidgets('never shows an email address', (tester) async {
      await tester.binding.setSurfaceSize(_phone);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = _router();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value([_supportConversation()]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final texts = _visibleTexts(tester).join(' | ');
      expect(texts, contains('Write to the StayServe team'));
      expect(texts.toLowerCase(), isNot(contains('@gmail')));
      expect(texts.toLowerCase(), isNot(contains('shauryaprataprai')));
    });

    testWidgets('sends a message and opens the thread', (tester) async {
      await tester.binding.setSurfaceSize(_phone);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = _router();
      addTearDown(router.dispose);

      final repository = SupportConversationRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <ConversationModel>[]),
            ),
            conversationRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Write to the support team').first);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Your message'),
        'My booking is not visible.',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Subject (optional)'),
        'Booking question',
      );
      await tester.tap(find.text('Send message'));
      await tester.pumpAndSettle();

      expect(repository.sentMessages, hasLength(1));
      expect(
        repository.sentMessages.first['content'],
        'My booking is not visible.',
      );
      expect(repository.sentMessages.first['subject'], 'Booking question');
      // The thread of the account is opened right after the message.
      expect(find.text('CHAT SUPPORT-1'), findsOneWidget);
    });

    testWidgets('shows the support thread of the account', (tester) async {
      await tester.binding.setSurfaceSize(_phone);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = _router();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value([_supportConversation()]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Your support messages'), findsOneWidget);
      expect(find.text('Booking question'), findsOneWidget);
      expect(find.text('My booking is not visible.'), findsOneWidget);
    });
  });

  group('the way out of the support screen', () {
    testWidgets('has a button which leads back to the profile', (tester) async {
      await tester.binding.setSurfaceSize(_phone);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // The screen is opened from the profile with `context.go(...)`, which
      // **replaces** the navigation stack. The app bar of the screen showed
      // nothing which led out of it, and on an iPhone there is no system back
      // button either — the user was stuck on the screen.
      final router = GoRouter(
        initialLocation: '/support',
        routes: [
          GoRoute(
            path: '/support',
            builder: (context, state) => const HelpSupportScreen(),
          ),
          GoRoute(
            path: '/student/profile',
            builder: (context, state) =>
                const Scaffold(body: Center(child: Text('PROFILE'))),
          ),
        ],
      );
      addTearDown(router.dispose);

      final history = NavigationHistory()
        ..record('/student/profile')
        ..record('/support');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <ConversationModel>[]),
            ),
            navigationHistoryProvider.overrideWithValue(history),
            authSessionProvider.overrideWith(
              (ref) => Stream.value(
                AuthSession(
                  user: MockUser(uid: 'user-1', email: 'asha@example.test'),
                  profile: _profile(UserRole.student),
                ),
              ),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackButton), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('PROFILE'), findsOneWidget);
    });
  });

  group('the support route', () {
    test('a student may open the support channel', () {
      final profile = _profile(UserRole.student);
      final session = AuthSession(
        user: MockUser(uid: 'user-1', email: 'asha@example.test'),
        profile: profile,
      );
      final redirect = resolveAuthRedirect(
        sessionAsync: AsyncValue.data(session),
        directUser: session.user,
        location: '/support',
        signingOut: false,
      );
      expect(redirect, isNull);
    });

    test('a room owner may open the support channel', () {
      final profile = _profile(UserRole.owner);
      final session = AuthSession(
        user: MockUser(uid: 'user-1', email: 'asha@example.test'),
        profile: profile,
      );
      final redirect = resolveAuthRedirect(
        sessionAsync: AsyncValue.data(session),
        directUser: session.user,
        location: '/support',
        signingOut: false,
      );
      expect(redirect, isNull);
    });

    test('an administrator does not get a support channel', () {
      // The administrators of the platform answer the support messages —
      // they do not write to the support team themselves.
      final profile = _profile(UserRole.admin);
      final session = AuthSession(
        user: MockUser(uid: 'admin-1', email: 'admin@example.test'),
        profile: profile,
      );
      final redirect = resolveAuthRedirect(
        sessionAsync: AsyncValue.data(session),
        directUser: session.user,
        location: '/support',
        signingOut: false,
      );
      expect(redirect, '/admin/dashboard');
    });
  });

  group('the profiles', () {
    testWidgets('the student sees messages, help and the privacy policy', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(_tall);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = _router(initialLocation: '/student/profile');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authSessionProvider.overrideWith(
              (ref) => Stream.value(
                AuthSession(
                  user: MockUser(uid: 'user-1', email: 'asha@example.test'),
                  profile: _profile(UserRole.student),
                ),
              ),
            ),
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <ConversationModel>[]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Messages'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Messages'), findsOneWidget);
      expect(find.text('Help & Support'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);

      // The entry leads to the messages of the area.
      await tester.tap(find.text('Messages'));
      await tester.pumpAndSettle();
      expect(find.text('MESSAGES'), findsOneWidget);
    });

    testWidgets('the owner writes to the support team without an email', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(_tall);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = _router(initialLocation: '/owner/profile');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authSessionProvider.overrideWith(
              (ref) => Stream.value(
                AuthSession(
                  user: MockUser(uid: 'user-1', email: 'asha@example.test'),
                  profile: _profile(UserRole.owner),
                ),
              ),
            ),
            currentUserProvider.overrideWithValue(
              MockUser(uid: 'user-1', email: 'asha@example.test'),
            ),
            conversationsProvider.overrideWith(
              (ref) => Stream.value(const <ConversationModel>[]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Messages'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Messages'), findsOneWidget);
      expect(find.text('Help & Support'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);

      final texts = _visibleTexts(tester).join(' | ');
      expect(texts.toLowerCase(), isNot(contains('@gmail')));
      expect(texts.toLowerCase(), isNot(contains('shauryaprataprai')));

      // The support entry opens the messageable screen.
      await tester.tap(find.text('Help & Support'));
      await tester.pumpAndSettle();
      expect(find.text('Write to the StayServe team'), findsWidgets);
    });
  });
}

/// A repository double which records the support messages.
class SupportConversationRepository extends ConversationRepository {
  SupportConversationRepository()
    : super(
        firestore: IdentityFakeFirestore(),
        auth: MockFirebaseAuth(),
        functions: RecordingFunctionsService(),
      );

  final List<Map<String, String>> sentMessages = [];

  @override
  Future<SupportConversationResult> startSupportConversation({
    required String content,
    String subject = '',
    String? conversationId,
  }) async {
    sentMessages.add({
      'content': content,
      'subject': subject,
      'conversationId': conversationId ?? '',
    });
    return const SupportConversationResult(
      conversationId: 'SUPPORT-1',
      messageId: 'MESSAGE-1',
    );
  }
}
