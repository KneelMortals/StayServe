import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/core/motion/index.dart';
import 'package:stayserve/core/theme/app_theme.dart';
import 'package:stayserve/core/widgets/common_widgets.dart';
import 'package:stayserve/features/admin/presentation/providers/admin_providers.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_analytics_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_dashboard_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_invoices_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_launch_areas_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_payments_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_requests_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_rooms_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_settings_screen.dart';
import 'package:stayserve/features/admin/presentation/screens/admin_users_screen.dart';
import 'package:stayserve/features/admin/presentation/widgets/admin_scaffold.dart';
import 'package:stayserve/features/messaging/presentation/providers/messaging_providers.dart';
import 'package:stayserve/features/notifications/presentation/providers/notification_providers.dart';
import 'package:stayserve/firebase/admin/admin_repository.dart';
import 'package:stayserve/firebase/messaging/conversation_repository.dart';
import 'package:stayserve/models/interaction_model.dart';
import 'package:stayserve/models/join_request_model.dart';
import 'package:stayserve/models/launch_pincode_config.dart';
import 'package:stayserve/models/payment_model.dart';
import 'package:stayserve/models/room_model.dart';
import 'package:stayserve/models/user_model.dart';

import 'support/audit_fakes.dart';

// ---------------------------------------------------------------------------
// Test data.
//
// The data is deliberately "too long": the names, the e-mail addresses and
// the room titles are much longer than a real one, because that is exactly
// what made the admin panel look broken.
// ---------------------------------------------------------------------------

final DateTime _now = DateTime(2026, 11, 13);

UserModel _user({
  required String uid,
  required String name,
  required String email,
  UserRole role = UserRole.student,
  bool isActive = true,
  bool deletionScheduled = false,
  String? banReason,
}) {
  return UserModel(
    uid: uid,
    name: name,
    email: email,
    phone: '+91 98765 43210',
    role: role,
    isActive: isActive,
    createdAt: _now,
    updatedAt: _now,
    banReason: banReason,
    deletionScheduled: deletionScheduled,
    deletionScheduledAt: deletionScheduled ? _now : null,
    deleteAfter: deletionScheduled ? _now.add(const Duration(days: 7)) : null,
  );
}

final List<UserModel> _users = [
  _user(
    uid: 'admin-1',
    name: 'Shaurya Pratap Rai',
    email: 'shauryapratapraiom@gmail.com',
    role: UserRole.admin,
  ),
  _user(
    uid: 'owner-1',
    name: 'Dharmpal Singh With A Very Long Name',
    email: 'dhrampal99880@gmail.com',
    role: UserRole.owner,
  ),
  _user(
    uid: 'student-1',
    name: 'Student',
    email: 'shauryaprataprai2007@gmail.com',
  ),
  _user(
    uid: 'student-2',
    name: 'Banned Student',
    email: 'fourteennine14@gmail.com',
    isActive: false,
    banReason: 'Policy violation — spam of the owners',
  ),
  _user(
    uid: 'student-3',
    name: 'Scheduled For Deletion',
    email: 'to.be.deleted@gmail.com',
    isActive: false,
    deletionScheduled: true,
  ),
];

RoomModel _room({
  String roomId = 'room-1',
  String ownerId = 'owner-1',
  String title = 'A very long room title that does not fit on one line',
}) {
  return RoomModel(
    roomId: roomId,
    ownerId: ownerId,
    title: title,
    description: 'A comfortable room near the college',
    monthlyRent: 12000,
    securityDeposit: 30000,
    location: const Location(city: 'Bengaluru', state: 'Karnataka'),
    roomType: RoomType.single,
    furnishing: FurnishingType.semi,
    availableFrom: _now,
    amenities: const ['WiFi', 'Power backup', 'Water'],
    occupancy: 2,
    currentOccupancy: 1,
    genderPreference: GenderPreference.any,
    status: RoomStatus.available,
    createdAt: _now,
    updatedAt: _now,
  );
}

final List<RoomModel> _rooms = [
  _room(),
  _room(roomId: 'room-2', ownerId: 'owner-2', title: 'Second listing'),
];

/// The owner of the first listing.
///
/// The profile has the shape the production installation holds: a verified
/// phone number in the unspaced E.164 format, a completed registration and
/// an active account. The administrator has to be able to write to this
/// person **from the listing**.
final UserModel _ownerProfile = UserModel(
  uid: 'owner-1',
  name: 'Shaurya Pratap Rai',
  email: 'shauryapratapraiom@gmail.com',
  phone: '+917307917981',
  role: UserRole.owner,
  emailVerified: true,
  phoneVerified: true,
  registrationCompleted: true,
  roleClaimed: true,
  isActive: true,
  createdAt: _now,
  updatedAt: _now,
);

/// A student with the phone format the production installation uses.
///
/// The phone number is stored **without** any separator, so the
/// administrator has to find it with the format they know.
final UserModel _productionStudent = UserModel(
  uid: 'student-production',
  name: 'Himanshu',
  email: 'himanshu@example.test',
  phone: '+918601030701',
  role: UserRole.student,
  emailVerified: true,
  phoneVerified: true,
  registrationCompleted: true,
  roleClaimed: true,
  isActive: true,
  createdAt: _now,
  updatedAt: _now,
);

/// The repository which answers the administrator lookups.
final FakeAdminRepository _adminRepository = FakeAdminRepository()
  ..profiles['owner-1'] = _ownerProfile
  ..profiles['student-1'] = _productionStudent;

JoinRequestModel _request({
  String requestId = 'JRQ-1794513452376',
  JoinRequestStatus status = JoinRequestStatus.ownerConfirmed,
  bool advancePaid = false,
  double monthlyRentAtJoin = 12000,
  double commissionPercentageAtJoin = 30,
  PaymentStatus? advancePaymentStatus,
  String? autoCloseReason,
  DateTime? autoClosedAt,
  String platformFeePayer = 'owner',
}) {
  return JoinRequestModel(
    requestId: requestId,
    roomId: 'room-1',
    studentId: 'student-1',
    ownerId: 'owner-1',
    status: status,
    createdAt: _now,
    updatedAt: _now,
    monthlyRentAtJoin: monthlyRentAtJoin,
    commissionPercentageAtJoin: commissionPercentageAtJoin,
    advancePaid: advancePaid,
    advanceAmount: advancePaid
        ? (monthlyRentAtJoin * commissionPercentageAtJoin / 100).roundToDouble()
        : null,
    advancePaymentReference: advancePaid ? '425781234567' : null,
    advancePaymentStatus:
        advancePaymentStatus ?? (advancePaid ? PaymentStatus.submitted : null),
    platformFeePayer: platformFeePayer,
    autoCloseReason: autoCloseReason,
    autoClosedAt: autoClosedAt,
  );
}

final List<JoinRequestModel> _requests = [
  _request(),
  _request(
    requestId: 'JRQ-1794513353709',
    status: JoinRequestStatus.adminReviewed,
    advancePaid: true,
  ),
];

CommissionInvoiceModel _invoice({
  String invoiceId = 'INV-JRQ-1794513452376',
  InvoiceStatus status = InvoiceStatus.pending,
}) {
  return CommissionInvoiceModel(
    invoiceId: invoiceId,
    roomId: 'room-1',
    ownerId: 'owner-1',
    tenantId: 'student-1',
    joinRequestId: 'JRQ-1794513452376',
    monthlyRent: 12000,
    commissionPercentage: 30,
    commissionAmount: 3600,
    status: status,
    createdAt: _now,
    updatedAt: _now,
  );
}

final List<CommissionInvoiceModel> _invoices = [
  _invoice(),
  _invoice(invoiceId: 'INV-JRQ-1794513353709', status: InvoiceStatus.paid),
  _invoice(invoiceId: 'INV-JRQ-1794513353708', status: InvoiceStatus.overdue),
];

PaymentModel _payment({
  String paymentId = 'PAY-1',
  String requestId = 'JRQ-1794513452376',
  PaymentStatus status = PaymentStatus.submitted,
  String payer = 'owner',
  String method = 'upi',
  String reference = '425781234567',
  double amount = 3600,
}) {
  return PaymentModel(
    paymentId: paymentId,
    requestId: requestId,
    studentId: 'student-1',
    ownerId: 'owner-1',
    roomId: 'room-1',
    amount: amount,
    feePercentage: 30,
    reference: reference,
    method: method,
    payer: payer,
    payeeVpa: 'shauryaprataprai461-2@oksbi',
    status: status,
    submittedAt: _now,
  );
}

final List<PaymentModel> _payments = [
  _payment(),
  _payment(paymentId: 'PAY-2', status: PaymentStatus.verified),
  _payment(paymentId: 'PAY-3', status: PaymentStatus.rejected),
];

AdminStats _stats() {
  return AdminStats(
    totalUsers: 1284,
    totalStudents: 1103,
    totalOwners: 181,
    totalRooms: 742,
    availableRooms: 615,
    joinedRooms: 127,
    pendingConfirmations: 18,
    pendingInvoices: 42,
    totalRevenue: 4865000,
  );
}

/// The newest booking requests — the "recent activity" of the dashboard.
final List<AdminRecentRequest> _recentRequests = [
  AdminRecentRequest(
    request: _requests.first,
    roomTitle: 'A very long room title that does not fit on one line',
    studentName: 'Shaurya Pratap Rai',
  ),
  AdminRecentRequest(
    request: _requests.last,
    roomTitle: 'Second listing',
    studentName: 'Student',
  ),
];

const LaunchPincodeConfig _launchConfig = LaunchPincodeConfig(
  enabledPincodes: ['560001', '560002', '560003'],
  disabledPincodes: ['110001'],
  mode: 'whitelist',
  configured: true,
);

/// Every provider the admin screens read.
///
/// The screens are rendered with **data** — the point of the test is the
/// layout, and a list with long names is what used to break it.
List<Override> _overrides({
  List<JoinRequestModel>? requests,
  List<PaymentModel>? payments,
}) {
  return [
    adminStatsProvider.overrideWith((ref) => Stream.value(_stats())),
    adminRecentRequestsProvider.overrideWith(
      (ref) => Stream.value(_recentRequests),
    ),
    adminRepositoryProvider.overrideWithValue(_adminRepository),
    adminUsersProvider.overrideWith((ref, filter) => Stream.value(_users)),
    adminRoomsProvider.overrideWith((ref, filter) => Stream.value(_rooms)),
    // The listing carries the owner id but not the owner profile.
    adminUserProvider.overrideWith(
      (ref, uid) async => _adminRepository.profiles[uid],
    ),
    adminJoinRequestsProvider.overrideWith(
      (ref, filter) => Stream.value(requests ?? _requests),
    ),
    adminInvoicesProvider.overrideWith(
      (ref, filter) => Stream.value(_invoices),
    ),
    adminPaymentsProvider.overrideWith(
      (ref, filter) => Stream.value(
        (payments ?? _payments)
            .where((payment) => filter == null || payment.status == filter)
            .toList(),
      ),
    ),
    bookingInteractionDetailsProvider.overrideWith(
      (ref, requestId) async => const BookingInteractionDetails(
        requestId: 'JRQ-1794513452376',
        studentId: 'student-1',
        ownerId: 'owner-1',
        studentName: 'Arjun Shah',
        ownerName: 'Meera Nair',
        roomId: 'room-1',
        roomTitle: 'Sunset Studio',
        canSend: true,
      ),
    ),
    adminCommissionPercentageProvider.overrideWith((ref) async => 30.0),
    adminMaintenanceModeProvider.overrideWith((ref) async => false),
    adminNotificationsEnabledProvider.overrideWith((ref) async => true),
    adminFeePayerProvider.overrideWith((ref) async => 'owner'),
    adminLaunchPincodeConfigProvider.overrideWith(
      (ref) => Stream.value(_launchConfig),
    ),
    unreadNotificationCountProvider.overrideWith((ref) => Stream.value(7)),
  ];
}

/// The place and the size of a widget on the screen.
Rect _rectOf(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Renders one admin screen and returns the exception (if any).
Future<Object?> _render(
  WidgetTester tester, {
  required String path,
  required Widget screen,
  required Size size,
  List<JoinRequestModel>? requests,
  List<PaymentModel>? payments,
  List<Override> additionalOverrides = const [],
  List<RouteBase> extraRoutes = const [],
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final router = GoRouter(
    initialLocation: path,
    routes: [
      GoRoute(path: path, builder: (context, state) => screen),
      ...extraRoutes,
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ..._overrides(requests: requests, payments: payments),
        ...additionalOverrides,
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: buildAppTheme(Brightness.light),
      ),
    ),
  );

  // Let every stream settle, the layout settle and the animations finish.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));

  return tester.takeException();
}

/// Every admin screen with the path it lives on.
final List<MapEntry<String, Widget>> _screens = [
  MapEntry('/admin/dashboard', const AdminDashboardScreen()),
  MapEntry('/admin/users', const AdminUsersScreen()),
  MapEntry('/admin/rooms', const AdminRoomsScreen()),
  MapEntry('/admin/requests', const AdminRequestsScreen()),
  MapEntry('/admin/invoices', const AdminInvoicesScreen()),
  MapEntry('/admin/payments', const AdminPaymentsScreen()),
  MapEntry('/admin/analytics', const AdminAnalyticsScreen()),
  MapEntry('/admin/settings', const AdminSettingsScreen()),
  MapEntry('/admin/launch-areas', const AdminLaunchAreasScreen()),
];

/// Records an administrator cancellation without calling Firebase.
class _RecordingAdminController extends AdminController {
  String? cancelledRequestId;
  String? cancellationReason;

  @override
  Future<String?> cancelJoinRequest(String requestId, {String? reason}) async {
    cancelledRequestId = requestId;
    cancellationReason = reason;
    return null;
  }
}

void main() {
  group('the admin screens fit on a small phone', () {
    for (final entry in _screens) {
      testWidgets('${entry.key} has no overflow at 360x640', (tester) async {
        final error = await _render(
          tester,
          path: entry.key,
          screen: entry.value,
          size: const Size(360, 640),
        );

        expect(
          error,
          isNull,
          reason: '${entry.key} overflowed at 360x640: $error',
        );
      });
    }
  });

  group('the admin screens fit on a tablet', () {
    for (final entry in _screens) {
      testWidgets('${entry.key} has no overflow at 800x600', (tester) async {
        final error = await _render(
          tester,
          path: entry.key,
          screen: entry.value,
          size: const Size(800, 600),
        );

        expect(
          error,
          isNull,
          reason: '${entry.key} overflowed at 800x600: $error',
        );
      });
    }
  });

  testWidgets('payments show the resolved listing and participant names', (
    tester,
  ) async {
    final error = await _render(
      tester,
      path: '/admin/payments',
      screen: const AdminPaymentsScreen(),
      size: const Size(800, 600),
    );

    expect(error, isNull);
    expect(find.text('Room: Sunset Studio'), findsWidgets);
    expect(find.text('Student: Arjun Shah'), findsWidgets);
    expect(find.text('Owner: Meera Nair'), findsWidgets);
    expect(find.text('Room: room-1'), findsNothing);
    expect(find.text('Student: student-1'), findsNothing);
    expect(find.text('Owner: owner-1'), findsNothing);
  });

  group('the room filters of the admin', () {
    testWidgets('stand below the title and do not touch each other', (
      tester,
    ) async {
      final error = await _render(
        tester,
        path: '/admin/rooms',
        screen: const AdminRoomsScreen(),
        size: const Size(360, 640),
      );
      expect(error, isNull);

      final title = _rectOf(tester, find.text('All Rooms'));
      final pill = _rectOf(tester, find.byType(GlidePill<RoomStatus?>));

      // The filters stand **below** the title of the screen — they used to
      // sit right on it, which made them look as if they were lying on the
      // title.
      expect(pill.top, greaterThan(title.bottom));

      // Every word stands in the middle of the strip and has air around
      // it, so nothing overlaps anything else.
      final labels = ['All', 'Available', 'Occupied', 'Inactive', 'Draft'];
      final rects = <Rect>[
        for (final label in labels)
          _rectOf(
            tester,
            find.descendant(
              of: find.byType(GlidePill<RoomStatus?>),
              matching: find.text(label),
            ),
          ),
      ];

      for (final rect in rects) {
        expect(rect.top, greaterThan(pill.top));
        expect(rect.bottom, lessThan(pill.bottom));
      }

      for (var i = 1; i < rects.length; i++) {
        expect(
          rects[i].left,
          greaterThanOrEqualTo(rects[i - 1].right),
          reason: 'the filters must not overlap each other',
        );
      }
    });
  });

  group('the commission slider of the admin', () {
    testWidgets('goes up to a hundred per cent', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/settings',
        screen: const AdminSettingsScreen(),
        size: const Size(400, 1200),
      );
      expect(error, isNull);

      // The limit of 30 % is gone — the server accepts every value between
      // 0 % and 100 %, so the admin may set whatever the platform charges.
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.max, 100);
      expect(slider.divisions, 100);
      expect(find.text('100% (Max)'), findsOneWidget);
      expect(find.text('30% (Max)'), findsNothing);
    });

    testWidgets('takes the whole hundred when it is dragged to the end', (
      tester,
    ) async {
      final error = await _render(
        tester,
        path: '/admin/settings',
        screen: const AdminSettingsScreen(),
        size: const Size(400, 1200),
      );
      expect(error, isNull);

      await tester.ensureVisible(find.byType(Slider));
      await tester.pump();

      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pump();

      // The slider shows the full hundred.
      expect(find.text('100%'), findsWidgets);

      // And the examples below it are calculated with the new value.
      expect(
        find.textContaining('Commission Examples (at 100%):'),
        findsOneWidget,
      );
    });

    testWidgets('leans with the speed of the finger', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/settings',
        screen: const AdminSettingsScreen(),
        size: const Size(400, 1200),
      );
      expect(error, isNull);

      await tester.ensureVisible(find.byType(Slider));
      await tester.pump();

      // The slider leans into the movement of the finger.
      expect(find.byType(VelocityTilt), findsWidgets);

      final transform = find.descendant(
        of: find.byType(VelocityTilt),
        matching: find.byType(Transform),
      );
      final centre = tester.getCenter(find.byType(Slider));

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(centre);
      await gesture.moveTo(
        centre + const Offset(30, 0),
        timeStamp: const Duration(milliseconds: 20),
      );
      await gesture.moveTo(
        centre + const Offset(90, 0),
        timeStamp: const Duration(milliseconds: 40),
      );
      await gesture.moveTo(
        centre + const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 60),
      );
      await tester.pump();

      // The lean shows up in the third column of the matrix.
      final tilted = tester.widget<Transform>(transform.first);
      expect(tilted.transform.entry(0, 2), isNot(closeTo(0, 0.0001)));

      await gesture.up();
      await tester.pumpAndSettle();

      // And it settles back when the finger rests.
      final settled = tester.widget<Transform>(transform.first);
      expect(settled.transform.entry(0, 2), closeTo(0, 0.0001));
      expect(tester.takeException(), isNull);
    });
  });

  group('the admin navigation', () {
    testWidgets('the drawer lists every destination', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/admin/dashboard',
        routes: [
          GoRoute(
            path: '/admin/dashboard',
            builder: (context, state) => const AdminDashboardScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(),
          child: MaterialApp.router(
            routerConfig: router,
            theme: buildAppTheme(Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Open the drawer — it holds all nine destinations.
      final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
      scaffold.openDrawer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Every destination is reachable from the drawer.
      //
      // The drawer is a list, so the destinations at the bottom are only
      // built when they are scrolled into view.
      for (final destination in kAdminDestinations) {
        final label = find.text(destination.label);
        if (label.evaluate().isEmpty) {
          await tester.dragUntilVisible(
            label,
            find.byType(ListView).last,
            const Offset(0, -120),
          );
          await tester.pump();
        }
        expect(
          label,
          findsWidgets,
          reason: '"${destination.label}" is missing in the drawer',
        );
      }
    });
  });

  group('the admin document fallbacks', () {
    test('uses Firestore document ids for legacy profiles and requests', () {
      final user = adminUserFromDocument('legacy-user', {
        'name': 'Legacy User',
        'email': 'legacy@example.test',
        'role': 'student',
      });
      final request = adminJoinRequestFromDocument('legacy-request', {
        'roomId': 'room-1',
        'studentId': 'student-1',
        'ownerId': 'owner-1',
        'status': 'owner_confirmed',
      });

      expect(user?.uid, 'legacy-user');
      expect(request?.requestId, 'legacy-request');
      expect(request?.status, JoinRequestStatus.ownerConfirmed);
    });
  });

  group('the admin user search', () {
    test('matches the name, email, phone and uid', () {
      final byName = filterAdminUsers(_users, 'Dharmpal');
      final byEmail = filterAdminUsers(_users, 'dhrampal99880@gmail.com');
      final byPhone = filterAdminUsers(_users, '98765 43210');
      final byUid = filterAdminUsers(_users, 'student-2');

      expect(byName.map((user) => user.uid), ['owner-1']);
      expect(byEmail.map((user) => user.uid), ['owner-1']);
      expect(byPhone.length, _users.length);
      expect(byUid.map((user) => user.uid), ['student-2']);
    });

    test('supports multiple search terms', () {
      final result = filterAdminUsers(_users, 'owner dharmpal');

      expect(result.map((user) => user.uid), ['owner-1']);
    });

    testWidgets('filters the visible user cards', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/users',
        screen: const AdminUsersScreen(),
        size: const Size(400, 800),
      );
      expect(error, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('admin-user-search')),
        'dhrampal99880',
      );
      await tester.pump();

      expect(find.text('Dharmpal Singh With A Very Long Name'), findsOneWidget);
      expect(find.text('Shaurya Pratap Rai'), findsNothing);
      expect(find.text('Banned Student'), findsNothing);
    });

    testWidgets('shows a clear empty-search state', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/users',
        screen: const AdminUsersScreen(),
        size: const Size(400, 800),
      );
      expect(error, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('admin-user-search')),
        'no-such-user',
      );
      await tester.pump();

      expect(find.text('No users match your search'), findsOneWidget);
    });

    test('finds a phone number in every spelling', () {
      // The production installation stores the phone number **without**
      // any separator. The administrator types the number the way they
      // know it — with a leading zero, with dashes or with spaces.
      final users = [_productionStudent];

      for (final term in [
        '8601030701',
        '08601030701',
        '860-103-0701',
        '+91 86010 30701',
        '918601030701',
      ]) {
        expect(filterAdminUsers(users, term).map((user) => user.uid), [
          'student-production',
        ], reason: '"$term" has to find the student');
      }

      // Another number must not match.
      expect(filterAdminUsers(users, '08601030702'), isEmpty);
    });

    testWidgets('shows how many users were searched', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/users',
        screen: const AdminUsersScreen(),
        size: const Size(400, 800),
      );
      expect(error, isNull);

      // Without a search the administrator sees how many profiles are
      // loaded at all.
      expect(find.text('5 users loaded'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('admin-user-search')),
        'dhrampal99880',
      );
      await tester.pump();

      expect(find.text('1 of 5 users matches'), findsOneWidget);

      // Let the exact-identity lookup finish, so no timer is left over.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the admin room owner messaging', () {
    testWidgets('shows the name of the owner of a listing', (tester) async {
      final error = await _render(
        tester,
        path: '/admin/rooms',
        screen: const AdminRoomsScreen(),
        size: const Size(400, 800),
      );
      expect(error, isNull);

      // The listing carries the owner id — the name is read from the
      // profile.
      expect(find.text('Owner: Shaurya Pratap Rai'), findsOneWidget);
      // An unknown owner keeps the raw id.
      expect(find.text('Owner: owner-2'), findsOneWidget);
    });

    testWidgets('writes to the owner of a listing', (tester) async {
      final conversations = FakeConversationRepository();
      final error = await _render(
        tester,
        path: '/admin/rooms',
        screen: const AdminRoomsScreen(),
        size: const Size(400, 800),
        additionalOverrides: [
          conversationRepositoryProvider.overrideWithValue(conversations),
        ],
        extraRoutes: [
          GoRoute(
            path: '/chat/:conversationId',
            builder: (context, state) => const Text('Chat opened'),
          ),
        ],
      );
      expect(error, isNull);

      // The action lives in the menu of the listing.
      await tester.tap(find.byTooltip('Actions').first);
      await tester.pumpAndSettle();

      expect(find.text('Message owner'), findsOneWidget);
      await tester.tap(find.text('Message owner'));
      await tester.pumpAndSettle();

      // The dialog addresses the owner of the listing.
      expect(find.text('Message Shaurya Pratap Rai'), findsOneWidget);
      expect(
        find.textContaining('Recipient: Shaurya Pratap Rai'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byType(TextField),
        'Please contact the owner about the listing.',
      );
      await tester.tap(find.text('Send message'));
      await tester.pumpAndSettle();

      expect(conversations.adminSends, hasLength(1));
      expect(conversations.adminSends.single['userId'], 'owner-1');
      expect(
        conversations.adminSends.single['content'],
        'Please contact the owner about the listing.',
      );

      // The administrator lands in the support thread.
      expect(find.text('Chat opened'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('the admin booking requests', () {
    testWidgets('shows every request status at once', (tester) async {
      final requests = [
        _request(requestId: 'PENDING1', status: JoinRequestStatus.pending),
        _request(
          requestId: 'OWNER001',
          status: JoinRequestStatus.ownerConfirmed,
        ),
        _request(
          requestId: 'ACTIVE01',
          status: JoinRequestStatus.adminReviewed,
          advancePaid: true,
        ),
        _request(requestId: 'REJECT01', status: JoinRequestStatus.rejected),
      ];

      final error = await _render(
        tester,
        path: '/admin/requests',
        screen: const AdminRequestsScreen(),
        size: const Size(400, 800),
        requests: requests,
      );
      expect(error, isNull);

      expect(find.text('Request #PENDING1'), findsOneWidget);
      expect(find.text('Request #OWNER001'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Request #ACTIVE01'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Request #ACTIVE01'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Request #REJECT01'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Request #REJECT01'), findsOneWidget);
    });

    testWidgets('confirms and sends an administrator cancellation', (
      tester,
    ) async {
      final controller = _RecordingAdminController();
      final error = await _render(
        tester,
        path: '/admin/requests',
        screen: const AdminRequestsScreen(),
        size: const Size(400, 800),
        additionalOverrides: [
          adminControllerProvider.overrideWith(() => controller),
        ],
      );
      expect(error, isNull);

      final cancelButton = find.byKey(
        const ValueKey('cancel-booking-request-JRQ-1794513452376'),
      );
      expect(cancelButton, findsOneWidget);
      await tester.ensureVisible(cancelButton);
      await tester.tap(cancelButton);
      await tester.pumpAndSettle();

      expect(find.text('Cancel booking request?'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('admin-cancel-request-reason')),
        'The listing is no longer available',
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm-cancel-booking-request')),
      );
      await tester.pumpAndSettle();

      expect(controller.cancelledRequestId, 'JRQ-1794513452376');
      expect(
        controller.cancellationReason,
        'The listing is no longer available',
      );
      expect(
        find.text('Booking request JRQ-1794513452376 was cancelled.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('commission examples and auto-close presentation', () {
    testWidgets(
      'commission examples round like the server and name the payer',
      (tester) async {
        final error = await _render(
          tester,
          path: '/admin/settings',
          screen: const AdminSettingsScreen(),
          size: const Size(400, 1600),
          additionalOverrides: [
            adminCommissionPercentageProvider.overrideWith(
              (ref) async => 33.333,
            ),
            adminFeePayerProvider.overrideWith((ref) async => 'student'),
          ],
        );
        expect(error, isNull);

        expect(
          find.textContaining('Commission Examples (at 33%):'),
          findsOneWidget,
        );
        // 5000 * 33.333% = 1666.65 -> 1667, not truncated to 1650 or 1666.
        expect(find.text('₹5,000 → ₹1,667'), findsOneWidget);
        expect(find.textContaining('₹1,650'), findsNothing);
        expect(find.textContaining('₹1,666'), findsNothing);
        expect(
          find.textContaining('The student pays this amount once per booking'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'an auto-closed request explains why and shows rounded amounts',
      (tester) async {
        final closed = _request(
          requestId: 'JRQ-AUTO-REQ',
          status: JoinRequestStatus.autoClosed,
          monthlyRentAtJoin: 9999,
          commissionPercentageAtJoin: 30,
          advancePaid: true,
          advancePaymentStatus: PaymentStatus.submitted,
          autoCloseReason: 'roomTaken',
          autoClosedAt: _now,
        );
        final error = await _render(
          tester,
          path: '/admin/requests',
          screen: const AdminRequestsScreen(),
          size: const Size(400, 1000),
          requests: [closed],
        );
        expect(error, isNull);

        expect(find.text('Auto-closed'), findsOneWidget);
        expect(find.text('Request auto-closed'), findsOneWidget);
        expect(
          find.textContaining('another student paid for this room'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'reject the payment from Payments instead of activating the booking',
          ),
          findsOneWidget,
        );
        expect(find.text('Payments → Review Payment'), findsOneWidget);
        expect(find.text('Payments → Verify Payment'), findsNothing);
        // 9999 * 30% = 2999.7 -> 3000, not 2999.
        expect(find.text('₹9,999'), findsOneWidget);
        expect(find.text('₹3,000'), findsOneWidget);
        expect(find.text('₹2,999'), findsNothing);
      },
    );

    testWidgets(
      'a payment on an auto-closed request offers Reject, not Verify',
      (tester) async {
        final closed = _request(
          requestId: 'JRQ-AUTO-PAY',
          status: JoinRequestStatus.autoClosed,
          autoCloseReason: 'roomTaken',
          autoClosedAt: _now,
          advancePaymentStatus: PaymentStatus.submitted,
        );
        final payment = _payment(
          paymentId: 'PAY-AUTO',
          requestId: 'JRQ-AUTO-PAY',
          method: 'waived',
          reference: 'waived',
          payer: 'none',
          amount: 0,
        );

        final error = await _render(
          tester,
          path: '/admin/payments',
          screen: const AdminPaymentsScreen(),
          size: const Size(800, 1000),
          payments: [payment],
          additionalOverrides: [
            adminJoinRequestProvider.overrideWith(
              (ref, requestId) async => closed,
            ),
          ],
        );
        expect(error, isNull);

        expect(find.text('Fee waived'), findsOneWidget);
        expect(
          find.text('Reference: Not applicable — fee waived (₹0)'),
          findsOneWidget,
        );
        expect(find.textContaining('Reference: waived'), findsNothing);
        expect(find.textContaining('was closed automatically'), findsOneWidget);
        expect(find.widgetWithText(AppButton, 'Verify Payment'), findsNothing);
        expect(find.widgetWithText(AppButton, 'Reject'), findsOneWidget);

        await tester.tap(find.widgetWithText(AppButton, 'Reject'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This booking request was closed automatically and stays closed. '
            'Rejecting only marks the submitted payment as rejected.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('the verify dialog explains a waived fee without a reference', (
      tester,
    ) async {
      final payment = _payment(
        paymentId: 'PAY-WAIVED',
        requestId: 'JRQ-WAIVED',
        method: 'waived',
        reference: 'waived',
        payer: 'none',
        amount: 0,
      );
      final activeRequest = _request(
        requestId: 'JRQ-WAIVED',
        status: JoinRequestStatus.studentConfirmed,
        advancePaymentStatus: PaymentStatus.submitted,
      );

      final error = await _render(
        tester,
        path: '/admin/payments',
        screen: const AdminPaymentsScreen(),
        size: const Size(800, 1000),
        payments: [payment],
        additionalOverrides: [
          adminJoinRequestProvider.overrideWith(
            (ref, requestId) async => activeRequest,
          ),
        ],
      );
      expect(error, isNull);

      await tester.tap(find.widgetWithText(AppButton, 'Verify Payment'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('platform fee is waived for this booking'),
        findsOneWidget,
      );
      expect(
        find.textContaining('actually received for reference waived'),
        findsNothing,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('a submitted payment shows who pays the platform fee', (
      tester,
    ) async {
      final payment = _payment(
        paymentId: 'PAY-STUDENT',
        requestId: 'JRQ-STUDENT-PAYER',
        payer: 'student',
      );
      final error = await _render(
        tester,
        path: '/admin/payments',
        screen: const AdminPaymentsScreen(),
        size: const Size(800, 1000),
        payments: [payment],
      );
      expect(error, isNull);

      expect(find.text('Paid by'), findsOneWidget);
      expect(find.text('Student'), findsOneWidget);
      expect(find.text('Reference: 425781234567'), findsOneWidget);
    });
  });

  group('the admin area fits on every phone', () {
    // 320 px is the narrowest phone that is still in use; 414 px is a big
    // one. The dashboard and the drawer have to work on both.
    for (final width in [320.0, 360.0, 400.0, 414.0]) {
      testWidgets('the dashboard has no overflow at $width', (tester) async {
        final error = await _render(
          tester,
          path: '/admin/dashboard',
          screen: const AdminDashboardScreen(),
          size: Size(width, 1600),
        );

        expect(
          error,
          isNull,
          reason: 'The dashboard overflowed at $width: $error',
        );
      });

      testWidgets('the drawer has no overflow at $width', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final router = GoRouter(
          initialLocation: '/admin/dashboard',
          routes: [
            GoRoute(
              path: '/admin/dashboard',
              builder: (context, state) => const AdminDashboardScreen(),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: _overrides(),
            child: MaterialApp.router(
              routerConfig: router,
              theme: buildAppTheme(Brightness.light),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final scaffold = tester.state<ScaffoldState>(
          find.byType(Scaffold).first,
        );
        scaffold.openDrawer();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          tester.takeException(),
          isNull,
          reason: 'The drawer overflowed at $width',
        );
      });
    }
  });
}
