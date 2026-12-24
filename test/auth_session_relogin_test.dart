import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/features/auth/presentation/providers/auth_provider.dart';
import 'package:stayserve/firebase/auth/auth_service.dart';
import 'package:stayserve/firebase/messaging/messaging_service.dart';
import 'package:stayserve/models/user_model.dart';

/// A controllable auth repository used by the session tests.
class _ControllableAuthRepository implements AuthRepository {
  _ControllableAuthRepository(this.authStateChanges);

  @override
  final Stream<User?> authStateChanges;

  @override
  User? get currentUser => null;

  @override
  Future<void> refreshIdToken() async {}

  @override
  Future<bool> refreshIdTokenAndCheckAccount() async => true;

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signUpWithEmailAndPassword({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<void> sendPasswordResetEmail(String email) async {}

  @override
  Future<void> updateProfile({
    String? displayName,
    String? photoURL,
    bool removePhotoURL = false,
  }) async {}

  @override
  Future<UserModel?> getUserProfile(String uid) async => null;

  @override
  Future<void> updateUserProfile(String uid, Map<String, dynamic> data) async {}

  @override
  Future<void> updateFCMToken(String uid, String token) async {}

  @override
  Future<void> deleteAccount() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeFirebaseMessaging implements FirebaseMessaging {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Firebase Messaging is not used by this test');
}

class _FakeFirestore implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Firestore is not used by this test');
}

class _NoopRegistrar extends PushNotificationRegistrar {
  _NoopRegistrar()
    : super(
        MessagingService(
          messaging: _FakeFirebaseMessaging(),
          firestore: _FakeFirestore(),
        ),
      );

  @override
  Future<void> register(String uid) async {}

  @override
  Future<void> unregister(String uid) async {}
}

UserModel _profile(
  String uid, {
  UserRole role = UserRole.student,
  bool isActive = true,
}) {
  final now = DateTime.utc(2026, 1, 1);
  return UserModel(
    uid: uid,
    name: 'Test User',
    email: '$uid@example.com',
    role: role,
    isActive: isActive,
    createdAt: now,
    updatedAt: now,
  );
}

/// A profile stream whose callbacks can still be invoked after cancellation.
///
/// A real Firestore stream normally stops delivering events as soon as its
/// subscription is cancelled, but an event which already entered the event
/// queue models the race this regression test protects against.
class _InFlightProfileStream extends Stream<UserModel?> {
  final List<void Function(UserModel?)?> _dataListeners = [];
  final List<Function?> _errorListeners = [];

  @override
  StreamSubscription<UserModel?> listen(
    void Function(UserModel? event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _dataListeners.add(onData);
    _errorListeners.add(onError);
    return _IgnoringCancelSubscription();
  }

  void emitData(UserModel? profile) {
    for (final listener in List.of(_dataListeners)) {
      listener?.call(profile);
    }
  }

  void emitError(Object error, StackTrace stackTrace) {
    for (final listener in List.of(_errorListeners)) {
      listener?.call(error, stackTrace);
    }
  }
}

class _IgnoringCancelSubscription implements StreamSubscription<UserModel?> {
  @override
  Future<void> cancel() async {}

  @override
  void onData(void Function(UserModel? data)? handleData) {}

  @override
  void onError(Function? handleError) {}

  @override
  void onDone(void Function()? handleDone) {}

  @override
  void pause([Future<void>? resumeSignal]) {}

  @override
  void resume() {}

  @override
  bool get isPaused => false;

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    throw UnimplementedError('asFuture is not used by this test');
  }
}

void main() {
  test(
    'logout followed by an immediate sign-in keeps the same session provider alive',
    () async {
      final authEvents = StreamController<User?>.broadcast();
      final firstProfile = StreamController<UserModel?>.broadcast();
      final secondProfile = StreamController<UserModel?>.broadcast();
      final profiles = <String, Stream<UserModel?>>{
        'first-user': firstProfile.stream,
        'second-user': secondProfile.stream,
      };

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            _ControllableAuthRepository(authEvents.stream),
          ),
          userProfileStreamProvider.overrideWithValue(
            (uid) => profiles[uid] ?? const Stream<UserModel?>.empty(),
          ),
          // The token refresh and the FCM registration are not part of this
          // regression. They run behind the same callback in production.
          authSessionUserChangedProvider.overrideWithValue((_) async {}),
          pushNotificationRegistrarProvider.overrideWithValue(_NoopRegistrar()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await authEvents.close();
        await firstProfile.close();
        await secondProfile.close();
      });

      final observed = <AuthSession?>[];
      final subscription = container.listen(authSessionProvider, (
        previous,
        next,
      ) {
        if (next.hasValue) observed.add(next.value);
      }, fireImmediately: true);
      addTearDown(subscription.close);

      final firstUser = MockUser(
        uid: 'first-user',
        email: 'first-user@example.com',
      );

      authEvents.add(firstUser);
      await pumpEventQueue();
      firstProfile.add(_profile(firstUser.uid));
      await pumpEventQueue();

      expect(observed, hasLength(1));
      expect(observed.last?.user.uid, firstUser.uid);
      expect(observed.last?.profile?.uid, firstUser.uid);
      expect(firstProfile.hasListener, isTrue);

      // Signing out must be delivered even while the Firestore profile stream
      // is open. The old asyncExpand implementation waited for that stream to
      // finish and therefore never observed this event.
      authEvents.add(null);
      await pumpEventQueue();

      expect(observed, hasLength(2));
      expect(observed.last, isNull);
      expect(firstProfile.hasListener, isFalse);

      // The same provider instance must accept the next account immediately.
      // No provider is recreated and no container is replaced.
      final secondUser = MockUser(
        uid: 'second-user',
        email: 'second-user@example.com',
      );

      authEvents.add(secondUser);
      await pumpEventQueue();
      secondProfile.add(_profile(secondUser.uid, role: UserRole.owner));
      await pumpEventQueue();

      expect(observed, hasLength(3));
      expect(observed.last?.user.uid, secondUser.uid);
      expect(observed.last?.profile?.uid, secondUser.uid);
      expect(observed.last?.role, UserRole.owner);
      expect(secondProfile.hasListener, isTrue);
    },
  );

  test(
    'a profile read error does not stop logout and re-login events',
    () async {
      final authEvents = StreamController<User?>.broadcast();
      final profile = StreamController<UserModel?>.broadcast();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            _ControllableAuthRepository(authEvents.stream),
          ),
          userProfileStreamProvider.overrideWithValue((_) => profile.stream),
          authSessionUserChangedProvider.overrideWithValue((_) async {}),
          pushNotificationRegistrarProvider.overrideWithValue(_NoopRegistrar()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await authEvents.close();
        await profile.close();
      });

      final observed = <AuthSession?>[];
      final subscription = container.listen(authSessionProvider, (
        previous,
        next,
      ) {
        if (next.hasValue) observed.add(next.value);
      }, fireImmediately: true);
      addTearDown(subscription.close);

      final user = MockUser(uid: 'user-1', email: 'user-1@example.com');
      authEvents.add(user);
      await pumpEventQueue();
      profile.add(_profile(user.uid));
      await pumpEventQueue();

      profile.addError(StateError('temporary profile read failure'));
      await pumpEventQueue();

      expect(container.read(authSessionProvider).hasError, isFalse);
      expect(observed.last?.user.uid, user.uid);

      authEvents.add(null);
      await pumpEventQueue();
      expect(observed.last, isNull);
    },
  );

  test(
    'profile events from the previous session of the same account are ignored',
    () async {
      final authEvents = StreamController<User?>.broadcast();
      final firstProfile = _InFlightProfileStream();
      final secondProfile = _InFlightProfileStream();
      var profileSubscriptions = 0;
      final removed = <String>[];

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            _ControllableAuthRepository(authEvents.stream),
          ),
          userProfileStreamProvider.overrideWithValue((uid) {
            profileSubscriptions++;
            return profileSubscriptions == 1 ? firstProfile : secondProfile;
          }),
          authSessionUserChangedProvider.overrideWithValue((_) async {}),
          pushNotificationRegistrarProvider.overrideWithValue(_NoopRegistrar()),
          authSessionRemovedProvider.overrideWithValue(
            (uid) async => removed.add(uid),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await authEvents.close();
      });

      final observed = <AuthSession?>[];
      final subscription = container.listen(authSessionProvider, (
        previous,
        next,
      ) {
        if (next.hasValue) observed.add(next.value);
      }, fireImmediately: true);
      addTearDown(subscription.close);

      final user = MockUser(uid: 'same-user', email: 'same-user@example.com');

      authEvents.add(user);
      await pumpEventQueue();
      firstProfile.emitData(_profile(user.uid));
      await pumpEventQueue();
      expect(observed.last?.role, UserRole.student);

      // Sign out and sign back in as the same account.
      authEvents.add(null);
      await pumpEventQueue();
      expect(observed.last, isNull);

      authEvents.add(user);
      await pumpEventQueue();
      secondProfile.emitData(_profile(user.uid, role: UserRole.owner));
      await pumpEventQueue();
      expect(profileSubscriptions, 2);
      expect(observed.last?.role, UserRole.owner);
      final countBeforeStaleEvents = observed.length;

      // An already in-flight event of the cancelled subscription arrives.
      // The uid is the same as the live session, so only the session
      // generation distinguishes it.
      firstProfile.emitData(_profile(user.uid, isActive: false));
      firstProfile.emitError(
        StateError('old profile read failed'),
        StackTrace.current,
      );
      await pumpEventQueue();

      expect(observed.length, countBeforeStaleEvents);
      expect(observed.last?.role, UserRole.owner);
      expect(observed.last?.profile?.isActive, isTrue);
      expect(removed, isEmpty);
    },
  );
}
