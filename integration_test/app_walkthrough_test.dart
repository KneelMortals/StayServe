// A walkthrough of the app on a real device.
//
// It is used by `tools/run_ios_simulator.sh` and `tools/run_android_emulator.sh`
// to check the app on the device: the app has to start, get past the
// location gate, sign in and visit the pages of the role — Home, Search,
// Saved, Joined rooms, Requests and Profile for a student; Dashboard, My
// Rooms, Create Room, Requests, Invoices and Profile for an owner; every
// drawer destination for an administrator — together with the shared
// Messages, Notifications and Help & Support screens.
//
// The credentials come from the command line:
//
//   flutter drive \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/app_walkthrough_test.dart \
//     --dart-define=STAYSERVE_TEST_EMAIL=… \
//     --dart-define=STAYSERVE_TEST_PASSWORD=…
//
// The account is a disposable one; the script creates it before the run and
// deletes it afterwards, so the production data stays untouched.
//
// When the address of an administrator is given as well, the walkthrough
// also answers the support message as the administrator and checks that the
// answer arrives in the thread of the user.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:stayserve/core/widgets/room_card.dart';
import 'package:stayserve/main.dart' as app;

/// The e-mail address of the disposable account.
const String testEmail = String.fromEnvironment('STAYSERVE_TEST_EMAIL');

/// The password of the disposable account.
const String testPassword = String.fromEnvironment('STAYSERVE_TEST_PASSWORD');

/// The pincode the test types into the location gate.
const String testPincode = String.fromEnvironment(
  'STAYSERVE_TEST_PINCODE',
  defaultValue: '226028',
);

/// The role the account is expected to have — student, owner or admin. It
/// changes which screens the walkthrough opens.
const String testRole = String.fromEnvironment(
  'STAYSERVE_TEST_ROLE',
  defaultValue: 'student',
);

/// The e-mail address of the administrator (optional).
const String adminEmail = String.fromEnvironment('STAYSERVE_ADMIN_EMAIL');

/// The password of the administrator (optional).
const String adminPassword = String.fromEnvironment('STAYSERVE_ADMIN_PASSWORD');

/// The text of the message which the walkthrough sends to the support team.
///
/// It has to be unique, so the walkthrough can find its own message in the
/// thread and nothing else.
final String walkthroughMessage =
    'automated walkthrough ${DateTime.now().millisecondsSinceEpoch} — '
    'please ignore this message.';

/// The answer of the administrator.
const String walkthroughAnswer = 'Thank you — the walkthrough is over.';

/// The title of the home screen of the role.
///
/// The title of the app bar is the marker of the screen — the "Overview" of
/// the administrator is a heading of the drawer, and the drawer is closed on
/// a phone, so it is not in the tree at all.
String get _homeTitle => switch (testRole) {
  'owner' => 'Dashboard',
  'admin' => 'Admin Dashboard',
  _ => 'StayServe',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the app works on the device', (tester) async {
    if (testEmail.isEmpty || testPassword.isEmpty) {
      fail(
        'The walkthrough needs STAYSERVE_TEST_EMAIL and '
        'STAYSERVE_TEST_PASSWORD.',
      );
    }

    // The app is started the same way as in production.
    app.main();
    await _pumpFor(tester, const Duration(seconds: 10));

    await _reachTheLoginScreen(tester);
    await _signIn(tester, testEmail, testPassword);

    // The home screen of the role.
    await _waitFor(
      tester,
      find.text(_homeTitle),
      timeout: const Duration(seconds: 90),
      what: 'the home screen',
    );

    if (testRole == 'admin') {
      // The administrator has no profile and no Help & Support — every page
      // of the admin area lives in the navigation drawer.
      await _checkTheAdminArea(tester);
    } else {
      if (testRole == 'owner') {
        await _checkTheOwnerArea(tester);
      } else {
        await _checkTheStudentArea(tester);
      }
      await _openTheMessages(tester);
      await _openTheProfile(tester);
      await _checkTheProfile(tester);
      await _openTheNotifications(tester);
      await _openTheSupport(tester);
    }

    // The answer of the administrator has to arrive in the thread.
    if (adminEmail.isNotEmpty && adminPassword.isNotEmpty) {
      await _theAdminAnswers(tester);
    }

    // Nothing may be broken at the end of the walkthrough.
    expect(tester.takeException(), isNull);
  });
}

/// The location gate of the start-up.
///
/// On a device there is no GPS fix, so the app asks for the pincode. The
/// dialog may appear more than once (the gate retries itself), so the loop
/// below waits for the login screen instead of assuming a single dialog.
Future<void> _reachTheLoginScreen(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 120));

  while (DateTime.now().isBefore(deadline)) {
    if (_has(_emailField)) return;

    if (_has(find.text('Enter location manually'))) {
      await tester.tap(find.text('Enter location manually'));
      await _waitFor(
        tester,
        _field('Pincode'),
        timeout: const Duration(seconds: 30),
        what: 'the pincode field',
      );
      continue;
    }

    if (_has(_field('Pincode'))) {
      await tester.enterText(_field('Pincode'), testPincode);
      await tester.tap(find.text('Check'));
      await _pumpFor(tester, const Duration(seconds: 3));
      continue;
    }

    await _pumpFor(tester, const Duration(seconds: 2));
  }

  fail('The login screen did not appear — the location gate is stuck.');
}

/// Signs in with an account.
Future<void> _signIn(WidgetTester tester, String email, String password) async {
  await _reachTheLoginScreen(tester);

  await tester.enterText(_emailField, email);
  await tester.enterText(_passwordField, password);

  // The keyboard of iOS is a part of the screen: it covers the lower part
  // of the form — the "Sign In" button with it. A tap on the place of the
  // button would hit the keyboard and not the button, and the sign-in would
  // never happen. The keyboard is closed first and the button is scrolled
  // into the view.
  await _dismissKeyboard(tester);
  await _scrollTo(tester, find.text('Sign In'));
  await tester.tap(find.text('Sign In'));

  // The form may complain about the values; the wait gives it the time to
  // answer.
  await _pumpFor(tester, const Duration(seconds: 10));
}

/// Closes the keyboard of the device.
///
/// The keyboard of iOS belongs to the screen and hides what is below it —
/// the keyboard of Android is a separate window and does not.
Future<void> _dismissKeyboard(WidgetTester tester) async {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null) return;
  focus.unfocus();
  await _pumpFor(tester, const Duration(seconds: 1));
}

/// The title of the app bar of the current screen.
///
/// The bottom navigation repeats the labels of the tabs, so the title has to
/// be searched inside the app bar only.
Finder _appBarTitle(String title) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(title));

/// Opens one destination of the admin navigation drawer and checks that the
/// screen with the expected title opened.
Future<void> _openAdminDestination(
  WidgetTester tester,
  String label,
  String title,
) async {
  final menu = find.byTooltip('Open navigation menu');
  if (!_has(menu)) {
    fail('The admin area has no navigation menu.');
  }
  await tester.tap(menu.first);
  await _pumpFor(tester, const Duration(seconds: 2));

  final destination = find.widgetWithText(NavigationDrawerDestination, label);
  if (!_has(destination)) {
    fail('The navigation of the administrator has no $label entry.');
  }
  // The drawer has ten entries — the lower ones are below the fold on a
  // phone and have to be scrolled into view before they can be tapped.
  await _scrollTo(tester, destination);
  await tester.tap(destination.first);
  await _waitFor(
    tester,
    _appBarTitle(title),
    timeout: const Duration(seconds: 30),
    what: 'the "$label" screen of the administrator',
  );
  // Gives the screen the time to run its first Firestore / callable load so
  // a broken query or an unhandled error shows up during the walkthrough.
  await _pumpFor(tester, const Duration(seconds: 4));
}

/// Checks the area of the administrator.
///
/// The navigation lives in a drawer on a phone. Every destination of the
/// drawer is opened in turn — including the inbox of the messages.
Future<void> _checkTheAdminArea(WidgetTester tester) async {
  await _waitFor(
    tester,
    _appBarTitle('Admin Dashboard'),
    timeout: const Duration(seconds: 30),
    what: 'the title of the admin dashboard',
  );
  await _pumpFor(tester, const Duration(seconds: 4));

  const destinations = <String, String>{
    'Analytics': 'Revenue Analytics',
    'Users': 'Manage Users',
    'Rooms': 'All Rooms',
    'Requests': 'Booking Requests',
    'Messages': 'Messages',
    'Invoices': 'All Invoices',
    'Payments': 'Payments',
    'Settings': 'Settings',
    'Launch Areas': 'Launch Areas',
    'Dashboard': 'Admin Dashboard',
  };
  for (final entry in destinations.entries) {
    await _openAdminDestination(tester, entry.key, entry.value);
  }
}

/// Taps a tab of the bottom navigation.
Future<void> _tapNavigationDestination(
  WidgetTester tester,
  String label,
) async {
  final tab = find.widgetWithText(NavigationDestination, label);
  if (!_has(tab)) {
    fail('The bottom navigation has no "$label" tab.');
  }
  await tester.tap(tab.first);
  await _pumpFor(tester, const Duration(seconds: 3));
}

/// Checks every page of the student area.
///
/// Home, Search, Saved, Joined rooms (with both of its tabs) and the list of
/// all requests. When the search returns a listing, its detail page is
/// opened as well.
Future<void> _checkTheStudentArea(WidgetTester tester) async {
  await _waitFor(
    tester,
    find.text('Quick Filters'),
    timeout: const Duration(seconds: 30),
    what: 'the content of the student home screen',
  );

  // The list of every join request of the student, opened from the app bar
  // of the home screen.
  final myRequests = find.byTooltip('My requests');
  if (!_has(myRequests)) {
    fail('The home screen has no My requests button.');
  }
  await tester.tap(myRequests.first);
  await _waitFor(
    tester,
    _appBarTitle('My Requests'),
    timeout: const Duration(seconds: 30),
    what: 'the My Requests screen',
  );
  await _pumpFor(tester, const Duration(seconds: 3));

  await _tapNavigationDestination(tester, 'Home');
  await _waitFor(
    tester,
    _appBarTitle('StayServe'),
    timeout: const Duration(seconds: 20),
    what: 'the home screen after My Requests',
  );

  // Search.
  await _tapNavigationDestination(tester, 'Search');
  await _waitFor(
    tester,
    _appBarTitle('Search Rooms'),
    timeout: const Duration(seconds: 30),
    what: 'the Search Rooms screen',
  );
  // Rooms come from Firestore — give the first page time to arrive.
  final roomCard = find.byType(RoomCard);
  for (var attempt = 0; attempt < 10 && !_has(roomCard); attempt++) {
    await _pumpFor(tester, const Duration(seconds: 1));
  }
  if (_has(roomCard)) {
    // Tap the text area at the bottom of the card, not its middle — the
    // middle of the card is the photo, which opens the photo viewer instead
    // of the listing.
    await _scrollTo(tester, roomCard.first);
    final cardRect = tester.getRect(roomCard.first);
    await tester.tapAt(Offset(cardRect.left + 24, cardRect.bottom - 20));
    await _waitFor(
      tester,
      find.text('Amenities'),
      timeout: const Duration(seconds: 30),
      what: 'a room detail screen',
    );
    await _pumpFor(tester, const Duration(seconds: 2));
    final back = find.byType(BackButton);
    if (_has(back)) {
      await tester.tap(back.first);
      await _waitFor(
        tester,
        _appBarTitle('Search Rooms'),
        timeout: const Duration(seconds: 20),
        what: 'the search screen after the room detail',
      );
    }
  }

  // Saved rooms.
  await _tapNavigationDestination(tester, 'Saved');
  await _waitFor(
    tester,
    _appBarTitle('Saved Rooms'),
    timeout: const Duration(seconds: 30),
    what: 'the Saved Rooms screen',
  );
  await _pumpFor(tester, const Duration(seconds: 3));

  // Joined rooms with its two tabs.
  await _tapNavigationDestination(tester, 'Joined');
  await _waitFor(
    tester,
    _appBarTitle('My Rooms'),
    timeout: const Duration(seconds: 30),
    what: 'the Joined rooms screen',
  );
  await _pumpFor(tester, const Duration(seconds: 3));
  final requestsTab = find.widgetWithText(Tab, 'Requests');
  if (_has(requestsTab)) {
    await tester.tap(requestsTab.first);
    await _pumpFor(tester, const Duration(seconds: 3));
  }

  await _tapNavigationDestination(tester, 'Home');
  await _waitFor(
    tester,
    _appBarTitle('StayServe'),
    timeout: const Duration(seconds: 20),
    what: 'the home screen after Joined rooms',
  );
}

/// Checks every page of the owner area.
///
/// Dashboard, My Rooms, the form of a new listing (and the edit form when
/// the owner has a listing), Requests, Invoices and the profile.
Future<void> _checkTheOwnerArea(WidgetTester tester) async {
  await _waitFor(
    tester,
    find.text('Quick Actions'),
    timeout: const Duration(seconds: 30),
    what: 'the content of the owner dashboard',
  );

  // My Rooms.
  await _tapNavigationDestination(tester, 'My Rooms');
  await _waitFor(
    tester,
    _appBarTitle('My Rooms'),
    timeout: const Duration(seconds: 30),
    what: 'the My Rooms screen',
  );
  await _pumpFor(tester, const Duration(seconds: 4));

  // The form of a new listing — the "+" of the app bar of My Rooms.
  final add = find.byIcon(Icons.add);
  if (_has(add)) {
    await tester.tap(add.first);
  } else {
    final addRoom = find.text('Add a Room');
    if (!_has(addRoom)) {
      fail('My Rooms has no button to add a room.');
    }
    await tester.tap(addRoom.first);
  }
  await _waitFor(
    tester,
    _appBarTitle('Create Room Listing'),
    timeout: const Duration(seconds: 30),
    what: 'the Create Room Listing screen',
  );
  await _pumpFor(tester, const Duration(seconds: 2));
  final createBack = find.byType(BackButton);
  if (_has(createBack)) {
    await tester.tap(createBack.first);
    await _waitFor(
      tester,
      _appBarTitle('My Rooms'),
      timeout: const Duration(seconds: 20),
      what: 'My Rooms after the create form',
    );
  }
  await _pumpFor(tester, const Duration(seconds: 2));

  // When the account already has a listing, its edit form is opened too.
  final edit = find.text('Edit listing');
  if (_has(edit)) {
    await _scrollTo(tester, edit.first);
    await tester.tap(edit.first);
    await _waitFor(
      tester,
      _appBarTitle('Edit Room'),
      timeout: const Duration(seconds: 30),
      what: 'the Edit Room screen',
    );
    await _pumpFor(tester, const Duration(seconds: 2));
    final editBack = find.byType(BackButton);
    if (_has(editBack)) {
      await tester.tap(editBack.first);
      await _waitFor(
        tester,
        _appBarTitle('My Rooms'),
        timeout: const Duration(seconds: 20),
        what: 'My Rooms after the edit form',
      );
    }
  }

  // Requests.
  await _tapNavigationDestination(tester, 'Requests');
  await _waitFor(
    tester,
    _appBarTitle('Requests'),
    timeout: const Duration(seconds: 30),
    what: 'the Requests screen of the owner',
  );
  await _pumpFor(tester, const Duration(seconds: 3));

  // Invoices.
  await _tapNavigationDestination(tester, 'Invoices');
  await _waitFor(
    tester,
    _appBarTitle('Invoices'),
    timeout: const Duration(seconds: 30),
    what: 'the Invoices screen of the owner',
  );
  await _pumpFor(tester, const Duration(seconds: 3));

  // Back to the dashboard.
  await _tapNavigationDestination(tester, 'Dashboard');
  await _waitFor(
    tester,
    _appBarTitle('Dashboard'),
    timeout: const Duration(seconds: 20),
    what: 'the owner dashboard',
  );
}

/// Opens the Messages section of the app bar.
Future<void> _openTheMessages(WidgetTester tester) async {
  final messages = find.byTooltip('Messages');
  if (!_has(messages)) {
    fail('The app bar has no Messages button.');
  }
  await tester.tap(messages.first);

  await _waitFor(
    tester,
    _appBarTitle('Messages'),
    timeout: const Duration(seconds: 30),
    what: 'the Messages section',
  );
  await _pumpFor(tester, const Duration(seconds: 5));

  // Go back to the home screen when the section was pushed onto a page.
  final back = find.byType(BackButton);
  if (_has(back)) {
    await tester.tap(back.first);
    await _pumpFor(tester, const Duration(seconds: 3));
  }
}

/// Opens the profile of the account.
///
/// The profile is a tab of the bottom navigation of the student and of the
/// owner.
Future<void> _openTheProfile(WidgetTester tester) async {
  // The profile may already be open — the walkthrough visits it more than
  // once.
  if (_profileIsOpen()) return;

  // From a screen which was pushed onto the profile the way back is the
  // back button of the app bar. The thread of the support is pushed onto
  // the support screen, which is pushed onto the profile — so more than one
  // step can be needed.
  for (var step = 0; step < 3; step++) {
    final back = find.byType(BackButton);
    if (!_has(back)) break;
    await tester.tap(back.first);
    await _pumpFor(tester, const Duration(seconds: 3));
    if (_profileIsOpen()) return;
  }

  final tab = find.widgetWithText(NavigationDestination, 'Profile');
  if (_has(tab)) {
    await tester.tap(tab.first);
  } else {
    final byIcon = find.byIcon(Icons.person_outline);
    if (!_has(byIcon)) {
      fail(
        'The profile could not be opened. The screen shows: '
        '${_visibleTexts(tester).take(30).join(' | ')}',
      );
    }
    await tester.tap(byIcon.first);
  }

  await _waitFor(
    tester,
    find.text('Terms of Service'),
    timeout: const Duration(seconds: 30),
    what: 'the profile screen',
  );
}

/// Whether the profile of the account is on the screen.
///
/// The "Terms of Service" entry and the log out button are there in the
/// profile of the student and in the profile of the owner — and nowhere
/// else.
bool _profileIsOpen() =>
    _has(find.text('Terms of Service')) && _has(find.text('Logout'));

/// Checks the profile of the student and of the owner.
///
/// The profile has to carry the Help & Support entry, the Privacy Policy
/// and the Terms of Service — and it must not name the service which
/// confirmed an address.
Future<void> _checkTheProfile(WidgetTester tester) async {
  for (final entry in [
    'Help & Support',
    'Privacy Policy',
    'Terms of Service',
  ]) {
    // The entries are below the fold of the profile of the owner — they are
    // not even built before the list is scrolled.
    await _scrollTo(tester, find.text(entry));
    if (!_has(find.text(entry))) {
      fail('The profile has no "$entry" entry.');
    }
  }

  // The wording of the sign-in details is checked on the edit screen. The
  // button is below the fold of the screen — it has to be scrolled into
  // view before it can be tapped.
  final editProfile = find.text('Edit Profile');
  await _scrollTo(tester, editProfile);
  await tester.tap(editProfile);
  await _waitFor(
    tester,
    find.text('Sign-in details'),
    timeout: const Duration(seconds: 30),
    what: 'the edit profile screen',
  );

  for (final wording in [
    'Phone number verified',
    'Google account verified',
    'Firebase',
    'OpenID Connect',
  ]) {
    if (_has(find.textContaining(wording))) {
      fail('The profile names the sign-in technology ("$wording").');
    }
  }

  // The state of the address is still shown.
  if (!_has(find.text('Your email address is confirmed'))) {
    fail('The profile does not say that the e-mail address is confirmed.');
  }

  // Back to the profile.
  final back = find.byType(BackButton);
  if (_has(back)) {
    await tester.tap(back.first);
    await _pumpFor(tester, const Duration(seconds: 3));
  }
}

/// Opens the notifications screen from the profile and comes back.
Future<void> _openTheNotifications(WidgetTester tester) async {
  if (!_profileIsOpen()) {
    await _openTheProfile(tester);
  }
  final tile = find.text('Notifications');
  if (!_has(tile)) {
    fail('The profile has no Notifications entry.');
  }
  await _scrollTo(tester, tile);
  await tester.tap(tile.first);
  await _waitFor(
    tester,
    _appBarTitle('Notifications'),
    timeout: const Duration(seconds: 30),
    what: 'the Notifications screen',
  );
  await _pumpFor(tester, const Duration(seconds: 3));

  final back = find.byType(BackButton);
  if (!_has(back)) {
    fail('The Notifications screen has no back button.');
  }
  await tester.tap(back.first);
  await _waitFor(
    tester,
    _appBarTitle('Profile'),
    timeout: const Duration(seconds: 20),
    what: 'the profile after Notifications',
  );
  await _pumpFor(tester, const Duration(seconds: 2));
}

/// Opens Help & Support and sends a message.
Future<void> _openTheSupport(WidgetTester tester) async {
  final tile = find.text('Help & Support');
  if (!_has(tile)) {
    fail('The profile has no Help & Support entry.');
  }
  await _scrollTo(tester, tile);
  await tester.tap(tile.first);
  await _waitFor(
    tester,
    find.text('Write to the support team'),
    timeout: const Duration(seconds: 30),
    what: 'the Help & Support screen',
  );

  // The thread of the account is opened directly.
  final write = find.text('Write to the support team');
  if (_has(write)) {
    await tester.tap(write.first);
    await _pumpFor(tester, const Duration(seconds: 5));
  }

  final messageField = _field('Your message');
  if (!_has(messageField)) {
    fail('The message field of the support thread is missing.');
  }

  await tester.enterText(messageField, walkthroughMessage);
  await tester.tap(find.text('Send message'));

  // The sheet closes and the thread opens — the message has to be there.
  await _waitFor(
    tester,
    _chatField,
    timeout: const Duration(seconds: 30),
    what: 'the thread of the support',
  );

  if (!_has(_messageBubble(walkthroughMessage))) {
    fail('The support message was not sent.');
  }
}

/// The administrator answers the support message.
///
/// The administrator signs in, finds **every** support thread in the inbox
/// of the admin area, answers the message of the walkthrough — and the user
/// sees the answer in the own thread.
Future<void> _theAdminAnswers(WidgetTester tester) async {
  // The user signs out first.
  if (testRole == 'admin') {
    final adminLogout = find.byTooltip('Log out');
    if (!_has(adminLogout)) {
      fail('The admin area has no log out button.');
    }
    await tester.tap(adminLogout.first);
  } else {
    await _openTheProfile(tester);
    final logout = find.text('Logout');
    // The button is at the bottom of the profile — it has to be scrolled
    // into the view before it can be found and tapped.
    await _scrollTo(tester, logout);
    if (!_has(logout)) {
      fail('The profile has no Logout button.');
    }
    await tester.tap(logout.first);
  }
  await _waitFor(
    tester,
    _emailField,
    timeout: const Duration(seconds: 60),
    what: 'the login screen after the log out',
  );

  // The administrator signs in.
  await _signIn(tester, adminEmail, adminPassword);
  await _waitFor(
    tester,
    find.text('Admin Dashboard'),
    timeout: const Duration(seconds: 90),
    what: 'the dashboard of the administrator',
  );

  // The navigation of the admin area lives in a drawer on a phone.
  await _openAdminDestination(tester, 'Messages', 'Messages');

  // The administrator answers only when there is a thread of the
  // walkthrough — the account under test may be an administrator itself.
  if (testRole == 'admin') {
    return;
  }

  // Every support thread has to be in the inbox of the administrator.
  // The inbox discovers its threads through the server callable and then
  // reads each thread document, so the first paint can come a few seconds
  // after the screen itself opens.
  final support = find.text('StayServe Support');
  await _waitFor(
    tester,
    support,
    timeout: const Duration(seconds: 30),
    what:
        'the support thread of the walkthrough in the inbox of the administrator',
  );
  await tester.tap(support.first);
  await _pumpFor(tester, const Duration(seconds: 8));

  // The message of the walkthrough has to be in the thread.
  if (!_has(_messageBubble(walkthroughMessage))) {
    fail('The administrator does not see the message of the walkthrough.');
  }

  // The answer.
  final replyField = find.byWidgetPredicate(
    (widget) =>
        widget is TextField &&
        widget.decoration?.hintText == 'Reply as StayServe Admin…',
  );
  if (!_has(replyField)) {
    fail('The thread of the administrator has no field for the answer.');
  }
  await tester.enterText(replyField.first, walkthroughAnswer);
  await tester.tap(find.byIcon(Icons.send));
  await _pumpFor(tester, const Duration(seconds: 10));

  if (!_has(_messageBubble(walkthroughAnswer))) {
    fail('The answer of the administrator did not reach the thread.');
  }

  // Back to the admin area — the log out button is in its app bar, and the
  // thread has an app bar of its own.
  final back = find.byType(BackButton);
  if (_has(back)) {
    await tester.tap(back.first);
    await _pumpFor(tester, const Duration(seconds: 5));
  }
  await _waitFor(
    tester,
    find.text('Messages'),
    timeout: const Duration(seconds: 30),
    what: 'the inbox of the administrator',
  );

  // The administrator signs out again.
  final adminLogout = find.byTooltip('Log out');
  if (!_has(adminLogout)) {
    fail('The admin area has no log out button.');
  }
  await tester.tap(adminLogout.first);
  await _waitFor(
    tester,
    _emailField,
    timeout: const Duration(seconds: 60),
    what: 'the login screen after the log out',
  );

  // The user signs in again and reads the answer.
  await _signIn(tester, testEmail, testPassword);
  await _waitFor(
    tester,
    find.text(_homeTitle),
    timeout: const Duration(seconds: 90),
    what: 'the home screen after the log in',
  );

  if (testRole == 'admin') {
    return;
  }

  await _openTheMessages(tester);

  final supportAgain = find.text('StayServe Support');
  await _waitFor(
    tester,
    supportAgain,
    timeout: const Duration(seconds: 20),
    what: 'the thread of the support in the Messages section',
  );
  await tester.tap(supportAgain.first);
  await _pumpFor(tester, const Duration(seconds: 8));

  if (!_has(_messageBubble(walkthroughAnswer))) {
    fail('The answer of the administrator did not arrive in the thread.');
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// The field with the given label.
Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

/// The field of the e-mail address.
final Finder _emailField = _field('Email');

/// The field of the password.
final Finder _passwordField = _field('Password');

/// The field of a chat — the thread of a conversation.
final Finder _chatField = find.byWidgetPredicate(
  (widget) =>
      widget is TextField && widget.decoration?.hintText == 'Type a message...',
);

/// A message in a thread.
///
/// It has to be a real message and not the text of a field — a field which
/// still holds the text of the walkthrough would look like a sent message.
Finder _messageBubble(String content) => find.byWidgetPredicate(
  (widget) => widget is Text && widget.data == content,
);

/// Whether the finder finds something.
bool _has(Finder finder) => finder.evaluate().isNotEmpty;

/// The texts which are on the screen — for the message of a failure.
List<String> _visibleTexts(WidgetTester tester) {
  final texts = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget;
    if (widget is Text && widget.data != null && widget.data!.isNotEmpty) {
      texts.add(widget.data!);
    }
  }
  return texts;
}

/// Scrolls the widget into the view.
///
/// The profile is a long list: the "Edit Profile" button and the entries
/// of the menu are below the fold of a phone, and a tap on them would hit
/// nothing.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  if (_has(finder)) {
    try {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 400));
      return;
    } catch (_) {
      // The widget is in a list which cannot be scrolled — the tap of the
      // caller is the attempt.
    }
  }

  // A widget which is far outside the viewport is not **built** at all, so
  // `ensureVisible` alone is not enough — the list has to be scrolled until
  // the widget appears.
  for (final delta in [150.0, -150.0]) {
    try {
      await tester.scrollUntilVisible(finder, delta, maxScrolls: 40);
      await tester.pump(const Duration(milliseconds: 400));
      if (_has(finder)) return;
    } catch (_) {
      // The widget is not in this list at all.
    }
  }
}

/// Lets the app run for the given duration — the clock of an integration
/// test is a real one, so the network calls get their time.
Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  final deadline = DateTime.now().add(duration);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Waits until the finder finds something.
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
  String? what,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (_has(finder)) return;
  }
  fail(
    '${what ?? finder.describeMatch(Plurality.one)} did not appear in '
    '${timeout.inSeconds}s.',
  );
}
