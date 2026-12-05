// A walkthrough of the app on a real device.
//
// It is used by `tools/run_ios_simulator.sh` to check the app on the iOS
// simulator: the app has to start, get past the location gate, sign in and
// open the shared screens (Messages, Help & Support, the profile).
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
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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

    await _passTheLocationGate(tester);
    await _signIn(tester);

    // The home screen of the role.
    await _waitFor(
      tester,
      find.text(testRole == 'student' ? 'Nearby Rooms' : 'StayServe'),
      timeout: const Duration(seconds: 90),
      what: 'the home screen',
    );

    await _openTheMessages(tester);
    await _openTheProfile(tester);
    await _openTheSupport(tester);

    // Nothing may be broken at the end of the walkthrough.
    expect(tester.takeException(), isNull);
  });
}

/// The location gate of the start-up.
///
/// On a simulator there is no GPS fix, so the app asks for the pincode. The
/// dialog may appear more than once (the gate retries itself), so the loop
/// below waits for the login screen instead of assuming a single dialog.
Future<void> _passTheLocationGate(WidgetTester tester) async {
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

/// Signs in with the disposable account.
Future<void> _signIn(WidgetTester tester) async {
  await _waitFor(
    tester,
    _emailField,
    timeout: const Duration(seconds: 60),
    what: 'the e-mail field',
  );

  await tester.enterText(_emailField, testEmail);
  await tester.enterText(_passwordField, testPassword);
  await tester.tap(find.text('Sign In'));

  // The form may complain about the values; the wait gives it the time to
  // answer.
  await _pumpFor(tester, const Duration(seconds: 10));
}

/// Opens the Messages section of the app bar.
Future<void> _openTheMessages(WidgetTester tester) async {
  final messages = find.byTooltip('Messages');
  if (_has(messages)) {
    await tester.tap(messages.first);
  } else {
    final byIcon = find.byIcon(Icons.chat_bubble_outline);
    if (!_has(byIcon)) return;
    await tester.tap(byIcon.first);
  }

  await _pumpFor(tester, const Duration(seconds: 8));

  // The list of the conversations has a title of its own.
  if (!_has(find.text('Messages'))) {
    fail('The Messages section did not open.');
  }

  // Go back to the home screen.
  final back = find.byType(BackButton);
  if (_has(back)) {
    await tester.tap(back.first);
    await _pumpFor(tester, const Duration(seconds: 3));
  }
}

/// Opens the profile of the account.
Future<void> _openTheProfile(WidgetTester tester) async {
  final profile = find.byTooltip('Profile');
  if (_has(profile)) {
    await tester.tap(profile.first);
  } else {
    final byIcon = find.byIcon(Icons.person_outline);
    if (!_has(byIcon)) {
      fail('The profile could not be opened.');
    }
    await tester.tap(byIcon.first);
  }

  await _waitFor(
    tester,
    find.text('Profile'),
    timeout: const Duration(seconds: 30),
    what: 'the profile screen',
  );
}

/// Opens Help & Support and sends a message.
Future<void> _openTheSupport(WidgetTester tester) async {
  final tile = find.text('Help & Support');
  if (!_has(tile)) {
    fail('The profile has no Help & Support entry.');
  }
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

  await tester.enterText(
    messageField,
    'iOS simulator walkthrough — please ignore this message.',
  );
  await tester.tap(find.text('Send message'));
  await _pumpFor(tester, const Duration(seconds: 8));

  // The message has to be in the thread.
  final sent = find.textContaining('iOS simulator walkthrough');
  if (!_has(sent)) {
    fail('The support message was not sent.');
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

/// Whether the finder finds something.
bool _has(Finder finder) => finder.evaluate().isNotEmpty;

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
