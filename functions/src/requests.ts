import * as functions from 'firebase-functions/v1';
import { callableHttps } from './appCheck';
import * as firestore from 'firebase-admin/firestore';
import * as crypto from 'crypto';

// Creates the default Firebase app before this module opens Firestore —
// see the comment in `./firebase.ts`.
import './firebase';

import {
  areNotificationsEnabled,
  notificationsEnabledFromData,
  platformFeeFor,
  resolveAgreedTerms,
  resolveAgreedTermsFromData,
  PLATFORM_UPI_NAME,
  PLATFORM_UPI_VPA,
} from './platform';
import {
  canActAsRoomOwner,
  canBookAsStudent,
  canStudentCancelBooking,
  hasValidBookingParties,
  isRequestExpiredUnpaid,
  paymentAlreadyMade,
  paymentIsAwaitingSettlement,
} from './bookingAccess';
import { isActiveBookingStatus } from './bookings';
import {
  autoCloseRequestUpdates,
  notifyAutoClosedRequests,
} from './autoClose';
import {
  decideRoomBookingEligibility,
  isValidMonthlyRent,
  roomBookingRejectionMessage,
} from './roomValidation';
import {
  assertActiveAccount,
  assertLiveVerifiedPhone,
  canActAsAdmin,
} from './accounts';
import {
  assertPairIsNotBlocked,
  blockedUserRef,
  profileDisplayName,
  readPairBlockStateInTransaction,
  safeDisplayText,
  safeRoomTitle,
} from './interactions';
import {
  notificationRecipientAllows,
  notify as pushNotification,
  pushToDevice,
} from './notifications';
import {
  ADMIN_SUPPORT_CONVERSATION_OPERATIONS,
  ADMIN_SUPPORT_IDENTITY,
} from './adminSupport';

const db = firestore.getFirestore();

/** The normalized role stored in a user profile. */
function participantRole(snapshot: firestore.DocumentSnapshot): string {
  if (!snapshot.exists) return '';
  return String(snapshot.get('role') || '')
    .trim()
    .toLowerCase();
}

/**
 * Verifies the live phone of a student or owner participant.
 *
 * Administrators do not participate as tenants and remain exempt from the
 * phone requirement. An invalid role is left to the transaction-time
 * role/registration/activity checks, which fail closed.
 */
async function assertLiveParticipantPhone(
  uid: string,
  role: string,
): Promise<void> {
  if (role === 'student' || role === 'owner') {
    await assertLiveVerifiedPhone(uid);
  }
}

/**
 * Ensures that the participant still has the role which was checked against
 * live Firebase Auth before the transaction started.
 */
function assertParticipantRoleUnchanged(
  snapshot: firestore.DocumentSnapshot,
  expectedRole: string,
  message: string,
): void {
  if (participantRole(snapshot) !== expectedRole) {
    throw new functions.https.HttpsError('failed-precondition', message);
  }
}

/**
 * Booking requests (join requests).
 *
 * Everything in this file is written by the **server**, never by the client.
 *
 * The reason is simple: a join request carries the money terms
 * (`monthlyRentAtJoin`, `commissionPercentageAtJoin`) and the two parties
 * (`studentId`, `ownerId`). If the client were allowed to write those, a
 * student could:
 *
 *   * claim a rent of ₹1 and thereby pay a platform fee of ₹0,
 *   * claim a commission of 0 %,
 *   * set `ownerId` to their own uid and approve their own request.
 *
 * The Firestore rules pin those fields after creation, but the *initial*
 * values have to come from the server as well — which is what these
 * functions do.
 */

/** A request in one of these states is still "open". */
const OPEN_STATUSES = ['pending', 'studentConfirmed', 'ownerConfirmed'];

/**
 * The open request states which an administrator may cancel directly.
 *
 * The snake-case spellings are legacy documents which the Flutter model
 * already normalizes. Accepting them here keeps the server in step with the
 * cancellation button shown by the admin app.
 */
const ADMIN_CANCELLABLE_STATUSES = new Set([
  'pending',
  'ownerConfirmed',
  'owner_confirmed',
  'studentConfirmed',
  'student_confirmed',
]);

/**
 * The request states which may establish a booking conversation.
 *
 * A rejected or cancelled request is terminal: it proves that the two
 * accounts once interacted, but it must not authorize the owner to start a
 * new conversation with the student. Unknown states fail closed as well.
 * Legacy spellings remain accepted because old request documents are still
 * read by the client.
 */
const CONVERSATION_REQUEST_STATUSES = new Set([
  'pending',
  'ownerConfirmed',
  'owner_confirmed',
  'studentConfirmed',
  'student_confirmed',
  'adminReviewed',
  'admin_reviewed',
]);

/**
 * The states in which the student **already occupies** a slot of the room.
 *
 * `adminReviewed` is the state of an **active** booking — the payment has
 * been made and the room counts the student in its occupancy. A student who
 * already lives in a room cannot book it a second time: the room would
 * count the same person twice and a student could take every slot of a
 * room alone.
 */
const TENANT_STATUSES = ['adminReviewed', 'admin_reviewed'];

/**
 * Writes an in-app notification — unless the admin switched the
 * notifications off from Admin → Settings.
 *
 * The shared helper in `./notifications` also pushes the message to the
 * device, so the user is told even when the app is closed.
 */
async function notify(
  userId: string,
  title: string,
  body: string,
  type: string,
  data: Record<string, string> = {},
  options: { notificationsEnabled?: boolean } = {},
): Promise<void> {
  try {
    const enabled =
      options.notificationsEnabled ?? (await areNotificationsEnabled());
    if (!enabled) {
      console.log('Notifications are disabled — skipping notification', type);
      return;
    }
  } catch (error) {
    console.error('Could not read the notification setting:', error);
  }
  await pushNotification(userId, title, body, type, data);
}

/**
 * Creates a booking request for a room.
 *
 * The room is read on the server, so the owner and the rent are the ones the
 * owner actually published. The client cannot negotiate them.
 */
export const createJoinRequest = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  // The live Auth phone is authoritative. This check also repairs a legacy
  // profile which predates the server-owned `phoneVerified` cache before the
  // transaction below evaluates the student's role.
  const accountCheck = assertActiveAccount(uid);
  const roomId = String(data?.roomId || '').trim();
  if (!roomId) {
    await accountCheck;
    throw new functions.https.HttpsError('invalid-argument', 'Missing room');
  }

  const roomRef = db.collection('rooms').doc(roomId);
  const studentRef = db.collection('users').doc(uid);

  // The duplicate queries, the room read and the live account check are
  // independent. Starting them together hides the Firestore round-trips
  // behind the live Auth lookup. The account error still wins, so the order
  // in which failures are reported does not change.
  const [accountOutcome, existingOutcome, tenancyOutcome, roomOutcome] =
    await Promise.allSettled([
      accountCheck,
      // Only one open request per student and room.
      db
        .collection('joinRequests')
        .where('roomId', '==', roomId)
        .where('studentId', '==', uid)
        .where('status', 'in', OPEN_STATUSES)
        .limit(1)
        .get(),
      // The student may not book a room they already live in.
      db
        .collection('joinRequests')
        .where('roomId', '==', roomId)
        .where('studentId', '==', uid)
        .where('status', 'in', TENANT_STATUSES)
        .limit(1)
        .get(),
      roomRef.get(),
    ]);
  if (accountOutcome.status === 'rejected') throw accountOutcome.reason;
  if (existingOutcome.status === 'rejected') throw existingOutcome.reason;
  if (tenancyOutcome.status === 'rejected') throw tenancyOutcome.reason;
  if (roomOutcome.status === 'rejected') throw roomOutcome.reason;

  const existing = existingOutcome.value;
  if (!existing.empty) {
    throw new functions.https.HttpsError(
      'already-exists',
      'You have already requested to join this room',
    );
  }

  const tenancy = tenancyOutcome.value;
  if (!tenancy.empty) {
    throw new functions.https.HttpsError(
      'already-exists',
      'You already live in this room',
    );
  }

  // The room owner is a participant in the new booking and therefore needs
  // a live verified Firebase phone. Firebase Auth cannot be read from a
  // Firestore transaction callback, so this preflight check is completed
  // before the transaction. The transaction below re-reads both the listing
  // and the owner profile and refuses a participant whose identity or role
  // changed after this check.
  const roomForOwner = roomOutcome.value;
  if (!roomForOwner.exists) {
    throw new functions.https.HttpsError(
      'not-found',
      'That room no longer exists',
    );
  }
  const expectedOwnerId = String(
    roomForOwner.get('ownerId') || '',
  ).trim();
  if (!expectedOwnerId) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'This listing has no owner and cannot be booked',
    );
  }
  if (expectedOwnerId === uid) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'You cannot request to join your own room',
    );
  }
  const expectedOwnerSnapshot = await db
    .collection('users')
    .doc(expectedOwnerId)
    .get();
  const expectedOwnerRole = participantRole(expectedOwnerSnapshot);
  await assertLiveParticipantPhone(expectedOwnerId, expectedOwnerRole);

  // ---------------------------------------------------------------------
  // The id of the request.
  //
  // The id used to be `JRQ-${Date.now()}` — two requests that were created
  // in the same millisecond got the **same** id, and the second one
  // overwrote the first one: the booking, the invoice and the notification
  // of the first request then pointed at the second one.
  //
  // The id is now drawn from the CSPRNG — it cannot collide, and it does
  // not tell anybody anything about the time of the request.
  // ---------------------------------------------------------------------
  const requestId = `JRQ-${crypto.randomBytes(8).toString('hex').toUpperCase()}`;

  // ---------------------------------------------------------------------
  // The **lock** of this student and this room.
  //
  // The duplicate check above is a query — and a query has a race: two
  // requests for the same room can both pass the check before either of
  // them is written, and the student ends up with two open requests (and
  // the owner with two notifications).
  //
  // The lock is a document whose id is derived from the student and the
  // room, and it is written inside the **same transaction** as the
  // request. Firestore lets exactly one transaction create a document with
  // a given id — the other one is retried, and then it finds the lock and
  // refuses the second request.
  // ---------------------------------------------------------------------
  const lockKey = crypto
    .createHash('sha256')
    .update(`${uid}:${roomId}`)
    .digest('hex');
  const lockRef = db.collection('joinRequestLocks').doc(lockKey);

  let createdOwnerId = '';
  let createdRoomTitle = '';
  let createdMonthlyRent = 0;
  let percentage = 0;
  let payer: 'student' | 'owner' = 'owner';
  let notificationsEnabled = true;

  await db.runTransaction(async (transaction) => {
    // The checks below all read documents before the first write. They are
    // fetched together in two batches (the owner id and the block pair are
    // only known after the room / listing snapshot is read), which keeps the
    // transaction to two read round-trips without relaxing any check.
    const [studentSnapshot, roomSnapshot, lockSnapshot, settingsSnapshot] =
      await transaction.getAll(
        studentRef,
        roomRef,
        lockRef,
        db.collection('settings').doc('platform'),
      );

    // The student's live profile is read in the same transaction as the
    // request. This is the authoritative student-only check: a role change
    // and a booking request cannot both commit from contradictory profile
    // versions.
    if (
      !canBookAsStudent({
        exists: studentSnapshot.exists,
        registrationCompleted: studentSnapshot.get('registrationCompleted'),
        isActive: studentSnapshot.get('isActive'),
        role: studentSnapshot.get('role'),
      })
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'Only active student accounts can book rooms.',
      );
    }

    // The room is read **inside** the transaction that creates the request.
    // A room deletion marks the listing inactive in the same way, so the two
    // operations cannot race: either the request is created first and the
    // deletion sees it, or the deletion marks the room first and this
    // transaction refuses the new request.
    if (!roomSnapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That room no longer exists',
      );
    }

    const room = roomSnapshot.data() as Record<string, any>;
    const ownerId = String(room.ownerId || '').trim();
    if (!ownerId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This listing has no owner and cannot be booked',
      );
    }
    if (ownerId === uid) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'You cannot request to join your own room',
      );
    }
    if (ownerId !== expectedOwnerId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The owner of this listing changed. Please try again.',
      );
    }

    // The owner profile, and both directions of the personal block, are read
    // in the same transaction as the request. A demoted, banned or deleting
    // owner therefore cannot gain a new request after their live authority
    // was removed, and a block and a new booking request cannot both commit
    // from contradictory states.
    const blockPair = [uid, ownerId].sort();
    const [ownerSnapshot, firstBlockSnapshot, secondBlockSnapshot] =
      await transaction.getAll(
        db.collection('users').doc(ownerId),
        blockedUserRef(blockPair[0], blockPair[1]),
        blockedUserRef(blockPair[1], blockPair[0]),
      );
    assertParticipantRoleUnchanged(
      ownerSnapshot,
      expectedOwnerRole,
      'The owner of this listing changed. Please try again.',
    );
    if (
      !canActAsRoomOwner({
        exists: ownerSnapshot.exists,
        registrationCompleted: ownerSnapshot.get('registrationCompleted'),
        isActive: ownerSnapshot.get('isActive'),
        role: ownerSnapshot.get('role'),
      })
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This room is not available for booking.',
      );
    }

    const blockState = {
      firstBlockedSecond: firstBlockSnapshot.exists,
      secondBlockedFirst: secondBlockSnapshot.exists,
    };
    assertPairIsNotBlocked(blockState);

    const eligibility = decideRoomBookingEligibility(room, ownerId);
    if (!eligibility.allowed) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        roomBookingRejectionMessage(eligibility.reason),
      );
    }

    const monthlyRent = room.monthlyRent;
    if (!isValidMonthlyRent(monthlyRent)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The rent for this room is not valid',
      );
    }

    // Both fee terms come from one settings snapshot. A percentage and a
    // payer from two different configuration versions can never be written
    // to the same request. The same snapshot also carries the notification
    // switch, so the notification phase does not read the settings again.
    const settingsData = settingsSnapshot.data() as
      | Record<string, any>
      | undefined;
    const agreedTerms = resolveAgreedTermsFromData({}, settingsData);
    percentage = agreedTerms.percentage;
    payer = agreedTerms.payer;
    notificationsEnabled = notificationsEnabledFromData(settingsData);

    if (lockSnapshot.exists) {
      const lockedRequestId = String(lockSnapshot.get('requestId') || '');
      if (lockedRequestId) {
        const lockedRequest = await transaction.get(
          db.collection('joinRequests').doc(lockedRequestId),
        );
        const lockedStatus = lockedRequest.exists
          ? String(lockedRequest.get('status') || '')
          : '';

        if (OPEN_STATUSES.indexOf(lockedStatus) >= 0) {
          throw new functions.https.HttpsError(
            'already-exists',
            'You have already requested to join this room',
          );
        }
        if (TENANT_STATUSES.indexOf(lockedStatus) >= 0) {
          throw new functions.https.HttpsError(
            'already-exists',
            'You already live in this room',
          );
        }
      }
    }

    const studentName = profileDisplayName(studentSnapshot) || uid;
    const ownerName = profileDisplayName(ownerSnapshot) || ownerId;
    const roomTitle = safeRoomTitle(room.title || '');

    transaction.set(lockRef, {
      studentId: uid,
      roomId,
      requestId,
      updatedAt: firestore.FieldValue.serverTimestamp(),
    });

    transaction.create(db.collection('joinRequests').doc(requestId), {
      requestId,
      roomId,
      studentId: uid,
      ownerId,
      // Server-resolved display metadata. The participants' private profile
      // documents remain unreadable to the other side.
      studentName,
      ownerName,
      roomTitle,
      studentNameAtRequest: studentName,
      ownerNameAtRequest: ownerName,
      roomTitleAtRequest: roomTitle,
      status: 'pending',
      createdAt: firestore.FieldValue.serverTimestamp(),
      updatedAt: firestore.FieldValue.serverTimestamp(),
      monthlyRentAtJoin: monthlyRent,
      commissionPercentageAtJoin: percentage,
      // The platform takes its cut **once**, on the first payment of this
      // booking. Until it has been taken the fee is due; afterwards every
      // payment goes straight from the student to the owner.
      platformCutTaken: false,
      platformFeePayer: payer,
      // Explicitly empty payment state — the client may not create a request
      // that pretends the fee was already paid.
      advancePaid: false,
      advanceAmount: null,
      advancePaymentReference: null,
      advancePaymentMethod: null,
      advanceUpiTransactionId: null,
      advancePaidAt: null,
      advancePaymentStatus: null,
    });

    createdOwnerId = ownerId;
    createdRoomTitle = String(room.title || '');
    createdMonthlyRent = monthlyRent;
  });

  const feeAmount = platformFeeFor(createdMonthlyRent, percentage);

  // ---------------------------------------------------------------------
  // The owner is told right away that a student booked their room and what
  // the platform fee is.
  //
  // The owner never has to upload a UPI: the fee is settled with the
  // platform on the platform's own UPI, and it is charged only once — on
  // the first payment of the booking.
  // ---------------------------------------------------------------------
  // Both notifications are independent, so they are written and pushed in
  // parallel. The request transaction has already committed; the caller only
  // waits for the notification documents to exist.
  await Promise.all([
    notify(
      createdOwnerId,
      'New Join Request',
      payer === 'owner'
        ? `A student wants to join your room. After the student confirms the ` +
          `request, please pay the ${percentage}% StayServe platform fee ` +
          `(₹${feeAmount}) to our UPI ${PLATFORM_UPI_VPA} ` +
          `(${PLATFORM_UPI_NAME}). It is charged only once — on the first ` +
          'payment of the booking.'
        : `A student wants to join your room. After the student confirms the ` +
          `request, the ${percentage}% StayServe platform fee (₹${feeAmount}) ` +
          `is paid by the student to our UPI ${PLATFORM_UPI_VPA} ` +
          `(${PLATFORM_UPI_NAME}).`,
      'joinRequest',
      { requestId, roomId },
      { notificationsEnabled },
    ),
    // The student gets the confirmation as well. Without it the request
    // simply disappeared into the void until the owner happened to look at
    // their phone.
    notify(
      uid,
      'Booking requested',
      `Your request for "${String(createdRoomTitle || 'the room')}" was sent to the ` +
        'owner. You will be notified as soon as they approve it.',
      'joinRequest',
      { requestId, roomId },
      { notificationsEnabled },
    ),
  ]);

  return {
    success: true,
    requestId,
    monthlyRentAtJoin: createdMonthlyRent,
    commissionPercentageAtJoin: percentage,
    platformFeeAmount: feeAmount,
    platformFeePayer: payer,
    platformUpiVpa: PLATFORM_UPI_VPA,
  };
});

/**
 * The owner approves or rejects a booking request.
 *
 * The status transition is validated on the server, and the student is
 * notified by the server — a client may not push notifications into somebody
 * else's list.
 *
 * ### The race with the cancellation
 *
 * The status change happens inside a **transaction** that re-reads the
 * request. Without that the approval could overwrite a cancellation that
 * happened in the meantime: the student cancelled, the owner pressed
 * "approve" at the very same moment, and the request ended up approved even
 * though the student had walked away. With the transaction one of the two
 * wins and the other one is refused.
 */
export const respondToJoinRequest = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  const requestId = String(data?.requestId || '').trim();
  const approve = data?.approve === true;
  const reason = data?.reason ? String(data.reason).trim() : null;

  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing booking request');
  }

  const accountCheck = assertActiveAccount(uid);

  const ref = db.collection('joinRequests').doc(requestId);

  // The live account check and the preliminary request read are independent.
  // Starting them together hides the Firestore read behind the live Auth
  // lookup; the account error still takes precedence if both fail.
  const [accountOutcome, preliminaryOutcome] = await Promise.allSettled([
    accountCheck,
    ref.get(),
  ]);
  if (accountOutcome.status === 'rejected') throw accountOutcome.reason;
  if (preliminaryOutcome.status === 'rejected') throw preliminaryOutcome.reason;

  // Approval advances the request with a student as the other participant.
  // Read that participant before the transaction and verify the student's
  // live Firebase phone. The transaction still re-reads the request and the
  // student profile and verifies the role, registration and active state.
  let expectedStudentId = '';
  let expectedStudentRole = '';
  const preliminaryRequest = preliminaryOutcome.value;
  if (preliminaryRequest.exists) {
    const preliminaryData = preliminaryRequest.data() as Record<string, any>;
    if (approve && preliminaryData.ownerId === uid) {
      expectedStudentId = String(preliminaryData.studentId || '').trim();
      if (expectedStudentId) {
        const preliminaryStudent = await db
          .collection('users')
          .doc(expectedStudentId)
          .get();
        expectedStudentRole = participantRole(preliminaryStudent);
        await assertLiveParticipantPhone(
          expectedStudentId,
          expectedStudentRole,
        );
      }
    }
  }

  // The request is read inside the transaction, so the state that is
  // checked is the state the write is based on.
  const outcome = await db.runTransaction(async (transaction) => {
    // The request and the caller's live owner profile are read together in
    // one round-trip. A role change therefore still cannot race with an
    // approval: either the approval sees the old owner role and commits
    // first, or the role change commits first and the approval is refused.
    const [snapshot, ownerSnapshot] = await transaction.getAll(
      ref,
      db.collection('users').doc(uid),
    );
    if (!snapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That booking request no longer exists',
      );
    }

    const request = snapshot.data() as Record<string, any>;

    if (request.ownerId !== uid) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This booking request belongs to somebody else',
      );
    }

    if (
      !canActAsRoomOwner({
        exists: ownerSnapshot.exists,
        registrationCompleted: ownerSnapshot.get('registrationCompleted'),
        isActive: ownerSnapshot.get('isActive'),
        role: ownerSnapshot.get('role'),
      })
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'Only a live owner account can approve or decline this request.',
      );
    }

    // Rejecting a request is a protective action and remains available while
    // the pair is blocked. Approving it would advance a new interaction, so
    // an effective block refuses that transition. The parties are validated
    // first: a malformed legacy request must produce the intended
    // precondition error, not an invalid Firestore document path while the
    // block documents are read.
    let tenantSnapshot: firestore.DocumentSnapshot | null = null;
    let roomSnapshot: firestore.DocumentSnapshot | null = null;
    if (approve) {
      if (!hasValidBookingParties(request)) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'This request does not have a valid student tenant.',
        );
      }
      const studentId = String(request.studentId || '').trim();
      if (studentId !== expectedStudentId) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'The student on this request changed. Please try again.',
        );
      }
      // The student, the listing and both block documents are read in one
      // batch before the status checks below. Reads have no side effects,
      // so the error precedence of the checks stays exactly the same while
      // the transaction needs only two read round-trips in total.
      const roomId = String(request.roomId || '').trim();
      const blockPair = [studentId, uid].sort();
      const refs: firestore.DocumentReference[] = [
        db.collection('users').doc(studentId),
        blockedUserRef(blockPair[0], blockPair[1]),
        blockedUserRef(blockPair[1], blockPair[0]),
      ];
      if (roomId) refs.push(db.collection('rooms').doc(roomId));
      const snapshots = await transaction.getAll(...refs);
      tenantSnapshot = snapshots[0];
      const blockState = {
        firstBlockedSecond: snapshots[1].exists,
        secondBlockedFirst: snapshots[2].exists,
      };
      roomSnapshot = roomId ? snapshots[3] : null;
      assertPairIsNotBlocked(blockState);
    }

    const status = String(request.status || '');
    if (status === 'autoClosed') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request was closed automatically',
      );
    }
    if (approve) {
      if (status !== 'pending') {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'This request cannot be confirmed',
        );
      }
    } else if (status !== 'pending' && status !== 'ownerConfirmed') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request cannot be rejected',
      );
    }

    // A request that was paid for may not be declined any more — the money
    // has to be given back first (the admin does that by rejecting the
    // payment).
    if (!approve && paymentAlreadyMade(request)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request cannot be declined because a payment has already been made',
      );
    }

    // Declining a request whose payment window already expired closes it as
    // an automatic closure instead of rewriting the reason to a decline.
    let autoClosed = false;
    if (
      !approve &&
      status === 'ownerConfirmed' &&
      isRequestExpiredUnpaid(request, Date.now())
    ) {
      const paymentSnapshot = await transaction.get(
        db.collection('payments').doc(requestId),
      );
      const payment = paymentSnapshot.exists
        ? (paymentSnapshot.data() as Record<string, any>)
        : null;
      if (!paymentIsAwaitingSettlement(payment)) {
        transaction.update(ref, autoCloseRequestUpdates('timeout'));
        autoClosed = true;
      }
    }

    if (approve) {
      const roomId = String(request.roomId || '').trim();
      if (!isValidMonthlyRent(request.monthlyRentAtJoin)) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'The agreed rent for this request is not valid.',
        );
      }

      assertParticipantRoleUnchanged(
        tenantSnapshot!,
        expectedStudentRole,
        'The student on this request changed. Please try again.',
      );
      if (
        !canBookAsStudent({
          exists: tenantSnapshot!.exists,
          registrationCompleted: tenantSnapshot!.get('registrationCompleted'),
          isActive: tenantSnapshot!.get('isActive'),
          role: tenantSnapshot!.get('role'),
        })
      ) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'The student can no longer book this room.',
        );
      }

      // The listing is revalidated in the approval transaction. A request
      // which was created while the room was available cannot be approved
      // after the owner took it off the market or filled its last slot.
      if (!roomId) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'This request does not identify a room.',
        );
      }
      if (!roomSnapshot || !roomSnapshot.exists) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'That room no longer exists',
        );
      }
      const eligibility = decideRoomBookingEligibility(
        roomSnapshot.data() as Record<string, any>,
        String(request.ownerId || '').trim(),
      );
      if (!eligibility.allowed) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          roomBookingRejectionMessage(eligibility.reason),
        );
      }
    }

    if (!autoClosed) {
      const updates: Record<string, any> = {
        status: approve ? 'ownerConfirmed' : 'rejected',
        updatedAt: firestore.FieldValue.serverTimestamp(),
      };

      if (approve) {
        updates.ownerConfirmedAt = firestore.FieldValue.serverTimestamp();
      } else {
        updates.rejectionReason = reason;
        updates.rejectedAt = firestore.FieldValue.serverTimestamp();
      }

      transaction.update(ref, updates);
    }

    return { request, autoClosed };
  });

  // The request expired before the owner's decline could be recorded: the
  // transaction already committed its automatic closure, so the caller is
  // told why the decline did not happen.
  if (outcome.autoClosed) {
    await notifyAutoClosedRequests(
      [{ ...outcome.request, requestId }],
      'timeout',
    );
    throw new functions.https.HttpsError(
      'failed-precondition',
      'This booking request was closed automatically because the platform fee was not paid within 24 hours.',
    );
  }
  const request = outcome.request;

  // The notification switch and the agreed terms are independent of each
  // other, and both notifications are independent of the order in which they
  // are written. Reading the switch once and writing the notifications in
  // parallel removes the sequential waits from the response path.
  const [notificationsEnabled, terms] = await Promise.all([
    areNotificationsEnabled(),
    approve ? resolveAgreedTerms(request) : Promise.resolve(null),
  ]);

  const notifications: Promise<void>[] = [
    notify(
      request.studentId,
      approve ? 'Your request was approved' : 'Request declined',
      approve
        ? 'The owner accepted your request. Please confirm it; the platform-fee ' +
          'payment can be submitted after both parties confirm.'
        : reason || 'The owner could not accept your request.',
      approve ? 'joinConfirmed' : 'joinRequest',
      { requestId, roomId: String(request.roomId || '') },
      { notificationsEnabled },
    ),
  ];

  // ---------------------------------------------------------------------
  // The owner accepted the request, but the booking is not active yet. The
  // student still has to confirm it. The owner is told that the platform fee
  // becomes payable only after that confirmation.
  // ---------------------------------------------------------------------
  if (approve && terms) {
    // The terms that were agreed when the request was made — the owner is
    // told the amount that will really be charged.
    const { percentage, payer } = terms;
    const monthlyRent = Number(request.monthlyRentAtJoin || 0);
    const feeAmount = platformFeeFor(monthlyRent, percentage);

    notifications.push(
      notify(
        request.ownerId,
        'Request accepted — waiting for the student',
        payer === 'owner'
          ? `The student wants to join your room. After the student confirms, ` +
            `please pay the ${percentage}% StayServe platform fee ` +
            `(₹${feeAmount}) to our UPI ${PLATFORM_UPI_VPA} ` +
            `(${PLATFORM_UPI_NAME}). It is charged only once — after that the ` +
            'rent is settled directly with the student.'
          : `The student wants to join your room. After the student confirms, ` +
            `the ${percentage}% StayServe platform fee (₹${feeAmount}) is paid ` +
            `by the student to our UPI ${PLATFORM_UPI_VPA} ` +
            `(${PLATFORM_UPI_NAME}).`,
        'joinConfirmed',
        { requestId, roomId: String(request.roomId || '') },
        { notificationsEnabled },
      ),
    );
  }

  await Promise.all(notifications);

  return { success: true, status: approve ? 'ownerConfirmed' : 'rejected' };
});

/**
 * The student confirms the booking after the owner approved it.
 *
 * The request then waits for the platform fee to be paid and verified.
 *
 * The status change happens inside a **transaction** that re-reads the
 * request — so a cancellation that happens at the same moment cannot be
 * overwritten by this confirmation.
 */
export const confirmJoinAsStudent = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  const requestId = String(data?.requestId || '').trim();
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing booking request');
  }

  await assertActiveAccount(uid);

  const ref = db.collection('joinRequests').doc(requestId);

  // The owner is the other participant in this confirmation. Verify the
  // owner's live Firebase phone before the transaction, then re-check the
  // owner identity, role, registration and active state in the transaction.
  let expectedOwnerId = '';
  let expectedOwnerRole = '';
  const preliminaryRequest = await ref.get();
  if (preliminaryRequest.exists) {
    const preliminaryData = preliminaryRequest.data() as Record<string, any>;
    if (preliminaryData.studentId === uid) {
      expectedOwnerId = String(preliminaryData.ownerId || '').trim();
      if (expectedOwnerId) {
        const preliminaryOwner = await db
          .collection('users')
          .doc(expectedOwnerId)
          .get();
        expectedOwnerRole = participantRole(preliminaryOwner);
        await assertLiveParticipantPhone(
          expectedOwnerId,
          expectedOwnerRole,
        );
      }
    }
  }

  const outcome = await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That booking request no longer exists',
      );
    }

    const request = snapshot.data() as Record<string, any>;

    if (request.studentId !== uid) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This booking request belongs to somebody else',
      );
    }

    if (!hasValidBookingParties(request)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request does not have a valid student tenant.',
      );
    }

    const tenantSnapshot = await transaction.get(
      db.collection('users').doc(uid),
    );
    if (
      !canBookAsStudent({
        exists: tenantSnapshot.exists,
        registrationCompleted: tenantSnapshot.get('registrationCompleted'),
        isActive: tenantSnapshot.get('isActive'),
        role: tenantSnapshot.get('role'),
      })
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'Only active student accounts can confirm bookings.',
      );
    }

    const requestStatus = String(request.status || '');
    if (requestStatus === 'autoClosed') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request was closed automatically',
      );
    }

    // The payment window runs from the owner's acceptance. An expired unpaid
    // request is closed here (and the caller is told after the commit)
    // instead of moving further into the payment flow.
    const paymentSnapshot = await transaction.get(
      db.collection('payments').doc(requestId),
    );
    const payment = paymentSnapshot.exists
      ? (paymentSnapshot.data() as Record<string, any>)
      : null;
    if (
      isRequestExpiredUnpaid(request, Date.now()) &&
      !paymentIsAwaitingSettlement(payment)
    ) {
      transaction.update(ref, autoCloseRequestUpdates('timeout'));
      return { autoClosed: true, request: { ...request, requestId } };
    }

    if (requestStatus !== 'ownerConfirmed') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The owner has to approve your request first',
      );
    }

    const ownerId = String(request.ownerId || '').trim();
    const roomId = String(request.roomId || '').trim();
    if (!ownerId || !roomId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request does not identify a complete booking.',
      );
    }
    if (ownerId !== expectedOwnerId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The room owner on this request changed. Please try again.',
      );
    }

    // Both the owner profile and the listing are checked in the same
    // transaction as the confirmation. A deleted owner, a demoted owner or
    // an unavailable room cannot become payable through a stale request.
    const ownerSnapshot = await transaction.get(
      db.collection('users').doc(ownerId),
    );
    assertParticipantRoleUnchanged(
      ownerSnapshot,
      expectedOwnerRole,
      'The room owner on this request changed. Please try again.',
    );
    if (
      !canActAsRoomOwner({
        exists: ownerSnapshot.exists,
        registrationCompleted: ownerSnapshot.get('registrationCompleted'),
        isActive: ownerSnapshot.get('isActive'),
        role: ownerSnapshot.get('role'),
      })
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'The room owner can no longer accept this booking.',
      );
    }

    const blockState = await readPairBlockStateInTransaction(
      transaction,
      uid,
      ownerId,
    );
    assertPairIsNotBlocked(blockState);

    const roomSnapshot = await transaction.get(
      db.collection('rooms').doc(roomId),
    );
    if (!roomSnapshot.exists) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'That room no longer exists',
      );
    }
    const eligibility = decideRoomBookingEligibility(
      roomSnapshot.data() as Record<string, any>,
      ownerId,
    );
    if (!eligibility.allowed) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        roomBookingRejectionMessage(eligibility.reason),
      );
    }

    transaction.update(ref, {
      status: 'studentConfirmed',
      studentConfirmedAt: firestore.FieldValue.serverTimestamp(),
      updatedAt: firestore.FieldValue.serverTimestamp(),
    });

    return { autoClosed: false, request };
  });

  if (outcome.autoClosed) {
    await notifyAutoClosedRequests(
      [{ ...outcome.request, requestId }],
      'timeout',
    );
    throw new functions.https.HttpsError(
      'failed-precondition',
      'This booking request was closed automatically because the platform fee was not paid within 24 hours.',
    );
  }
  const request = outcome.request;

  const percentage = Number(request.commissionPercentageAtJoin || 0);
  await notify(
    request.ownerId,
    'Student confirmed — platform fee pending',
    `The student confirmed the request. The booking is waiting for the ` +
      `${percentage.toFixed(0)}% platform fee to be submitted and verified.`,
    'joinRequest',
    { requestId, roomId: String(request.roomId || '') },
  );

  return { success: true, status: 'studentConfirmed' };
});

/**
 * Cancels a booking request.
 *
 * Either party may walk away — **also after the owner has accepted** the
 * request, as long as nothing was paid for it yet. That is the whole point
 * of the rule: the owner approves a request, the student has not paid the
 * platform fee yet, and one of the two changes their mind. The booking is
 * then simply gone, and the room slot (which was never taken) stays free.
 *
 * A live administrator may cancel an open request as well. The
 * administrator is not a booking party, so their authority is checked from
 * the live profile inside the same transaction as the request update.
 *
 * Once money has changed hands the booking can no longer be cancelled this
 * way — the platform would have to give the money back, and the room would
 * have to give the slot back. That case is handled by the admin (the
 * payment is rejected and the booking is rolled back).
 *
 * ### The race with the payment
 *
 * The cancel runs inside a **transaction** and re-reads the request inside
 * it. Without that, a student who pressed "cancel" at the very same moment
 * as "pay" could end up with a booking that was cancelled *and* a payment
 * that was recorded — the room would keep the slot and the platform would
 * have taken the money for a booking that does not exist.
 */
export const cancelJoinRequest = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  const requestId = String(data?.requestId || '').trim();
  const reason = data?.reason ? String(data.reason).trim().slice(0, 300) : null;

  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing booking request');
  }

  await assertActiveAccount(uid);

  const ref = db.collection('joinRequests').doc(requestId);

  // The request is read inside the transaction, so the state that is
  // checked is the state the write is based on.
  const cancellation = await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That booking request no longer exists',
      );
    }

    const data = snapshot.data() as Record<string, any>;

    // The caller is either one of the two booking parties or a live
    // administrator. The live administrator profile is read in this
    // transaction so a demotion or ban is serialized with the cancellation.
    const callerSnapshot = await transaction.get(
      db.collection('users').doc(uid),
    );
    const callerIsOwner = data.ownerId === uid;
    const callerIsStudent = data.studentId === uid;
    const callerIsAdmin = canActAsAdmin({
      exists: callerSnapshot.exists,
      registrationCompleted: callerSnapshot.get('registrationCompleted'),
      isActive: callerSnapshot.get('isActive'),
      role: callerSnapshot.get('role'),
    });

    if (!callerIsOwner && !callerIsStudent && !callerIsAdmin) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This booking request belongs to somebody else',
      );
    }

    // Each party has to keep the live role for the side of the booking it
    // is cancelling. In particular, an owner whose role was changed may not
    // cancel an owner-side request with an old token. Administrators are
    // authorized by their live platform role instead of a tenant role.
    const callerMayCancel = callerIsAdmin
      ? true
      : callerIsOwner
      ? canActAsRoomOwner({
          exists: callerSnapshot.exists,
          registrationCompleted: callerSnapshot.get('registrationCompleted'),
          isActive: callerSnapshot.get('isActive'),
          role: callerSnapshot.get('role'),
        })
      : canBookAsStudent({
          exists: callerSnapshot.exists,
          registrationCompleted: callerSnapshot.get('registrationCompleted'),
          isActive: callerSnapshot.get('isActive'),
          role: callerSnapshot.get('role'),
        });
    if (!callerMayCancel) {
      throw new functions.https.HttpsError(
        'permission-denied',
        callerIsOwner
          ? 'Only a live owner account can cancel an owner-side booking.'
          : 'Only a live student account can cancel a student-side booking.',
      );
    }

    const status = String(data.status || '');
    if (status === 'cancelled') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking has already been cancelled',
      );
    }

    // -------------------------------------------------------------------
    // A **rejected** request is over — it cannot be cancelled.
    //
    // The old code only refused a cancelled request, so a declined request
    // could be "cancelled" afterwards: the status changed from `rejected`
    // to `cancelled` and the owner saw "The student withdrew the request"
    // in their dashboard — although the owner had declined it themselves.
    // -------------------------------------------------------------------
    if (status === 'rejected') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request was declined and cannot be cancelled',
      );
    }

    if (status === 'autoClosed') {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This request was closed automatically and cannot be cancelled',
      );
    }

    // -------------------------------------------------------------------
    // An administrator may only close an open request. An active booking
    // has to be released through the room-availability path so occupancy
    // and every joined-room subscription stay consistent.
    if (callerIsAdmin && !ADMIN_CANCELLABLE_STATUSES.has(status)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request is not open and cannot be cancelled directly.',
      );
    }

    // A student may withdraw only before the booking becomes active.
    //
    // After the booking is activated, the student has joined the room until
    // the owner or an administrator explicitly makes the room available
    // again. That server-owned release path removes the joined-room
    // subscription immediately and keeps every other booking of the same
    // student untouched.
    // -------------------------------------------------------------------
    const bookingIsActive = isActiveBookingStatus(status);
    if (!callerIsOwner && bookingIsActive) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking is already joined and can no longer be cancelled by the student. ' +
          'The room owner or an administrator must make the room available again.',
      );
    }

    // -------------------------------------------------------------------
    // Money has already changed hands — the booking can no longer simply be
    // walked away from.
    //
    // The request fields and the payment document are both checked in this
    // transaction. A legacy request can have stale payment fields, while a
    // newly submitted payment always has a matching payment document. Both
    // sources therefore have to agree before a cancellation is allowed.
    // -------------------------------------------------------------------
    const paymentSnapshot = await transaction.get(
      db.collection('payments').doc(requestId),
    );
    const paymentStatus = paymentSnapshot.exists
      ? String(paymentSnapshot.get('status') || '')
      : '';
    if (
      bookingIsActive ||
      paymentAlreadyMade(data) ||
      paymentStatus === 'submitted' ||
      paymentStatus === 'verified'
    ) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking can no longer be cancelled because a payment has already ' +
          'been made. Please contact support.',
      );
    }

    if (callerIsStudent && !canStudentCancelBooking(status, data)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request cannot be cancelled by the student.',
      );
    }

    const cancelledByRole = callerIsAdmin
      ? 'admin'
      : callerIsOwner
      ? 'owner'
      : 'student';

    transaction.update(ref, {
      status: 'cancelled',
      cancelledAt: firestore.FieldValue.serverTimestamp(),
      cancelledBy: uid,
      cancelledByRole,
      cancellationReason: reason,
      updatedAt: firestore.FieldValue.serverTimestamp(),
    });

    return { request: data, cancelledByRole };
  });

  const request = cancellation.request;
  const cancelledByRole = cancellation.cancelledByRole;

  // ---------------------------------------------------------------------
  // The affected people are told.
  //
  // The cancel used to be completely silent: the owner approved a request,
  // the student cancelled it, and the owner kept waiting for a payment
  // that was never going to arrive. An administrator cancellation tells
  // **both** parties, because neither of them performed the action.
  // ---------------------------------------------------------------------
  if (cancelledByRole === 'admin') {
    const body =
      'A StayServe administrator cancelled the booking request' +
      (reason ? `: ${reason}` : '.') +
      ' The room is available again.';
    const notificationData = {
      requestId,
      roomId: String(request.roomId || ''),
    };
    await Promise.all([
      notify(
        String(request.studentId || ''),
        'Booking cancelled by StayServe',
        body,
        'joinRequest',
        notificationData,
      ),
      notify(
        String(request.ownerId || ''),
        'Booking cancelled by StayServe',
        body,
        'joinRequest',
        notificationData,
      ),
    ]);
  } else {
    const cancelledByOwner = cancelledByRole === 'owner';
    const other = cancelledByOwner ? request.studentId : request.ownerId;

    if (other && other !== uid) {
      await notify(
        other,
        'Booking cancelled',
        cancelledByOwner
          ? 'The owner cancelled the booking request' +
            (reason ? `: ${reason}` : '.') +
            ' The room is available again.'
          : 'The student cancelled the booking request. The room is available ' +
            'again.',
        'joinRequest',
        { requestId, roomId: String(request.roomId || '') },
      );
    }
  }

  return { success: true, status: 'cancelled', cancelledByRole };
});

/**
 * Whether two users are the two parties of a booking inside a transaction.
 */
async function hasBookingRelationshipInTransaction(
  transaction: firestore.Transaction,
  a: string,
  b: string,
): Promise<boolean> {
  const asStudent = await transaction.get(
    db
      .collection('joinRequests')
      .where('studentId', '==', a)
      .where('ownerId', '==', b)
      .limit(1),
  );
  if (!asStudent.empty) return true;

  const asOwner = await transaction.get(
    db
      .collection('joinRequests')
      .where('studentId', '==', b)
      .where('ownerId', '==', a)
      .limit(1),
  );
  return !asOwner.empty;
}

/**
 * Opens a verified student-to-owner conversation for a room.
 *
 * Conversation creation is server-owned. The client cannot put an arbitrary
 * uid into a new participant list and start a conversation with it. The
 * other participant must really be the owner of the room which the student
 * is viewing.
 */
export const openConversation = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  const otherUserId = String(data?.otherUserId || '').trim();
  const requestedRoomId = String(data?.roomId || '').trim();
  const requestId = String(data?.requestId || '').trim();
  if (!otherUserId || (!requestedRoomId && !requestId)) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Missing conversation participant, room or booking request',
    );
  }
  if (otherUserId === uid) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'You cannot start a conversation with yourself',
    );
  }

  await assertActiveAccount(uid);

  const requestRef = requestId
    ? db.collection('joinRequests').doc(requestId)
    : null;

  // Resolve the caller/peer relationship before checking the peer's live
  // phone. `otherUserId` is client supplied, so probing Firebase Auth first
  // would let a tenant use this callable as an oracle for an arbitrary
  // account's phone-verification state.
  let expectedPeerRole = '';
  let expectedRoomId = requestedRoomId;
  let expectedRoomOwnerId = '';
  let requestCallerIsStudent = false;
  if (requestRef) {
    const preliminaryRequest = await requestRef.get();
    if (!preliminaryRequest.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That booking request no longer exists',
      );
    }
    const preliminaryData =
      preliminaryRequest.data() as Record<string, any>;
    const studentId = String(preliminaryData.studentId || '').trim();
    const ownerId = String(preliminaryData.ownerId || '').trim();
    const requestRoomId = String(preliminaryData.roomId || '').trim();
    const callerIsStudent = studentId === uid;
    const callerIsOwner = ownerId === uid;
    requestCallerIsStudent = callerIsStudent;
    if (!callerIsStudent && !callerIsOwner) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This booking request belongs to somebody else',
      );
    }
    const relationshipPeerId = callerIsStudent ? ownerId : studentId;
    if (!relationshipPeerId || relationshipPeerId !== otherUserId) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        'The conversation participant does not match this booking request',
      );
    }
    if (!requestRoomId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request does not identify a room',
      );
    }
    if (requestedRoomId && requestedRoomId !== requestRoomId) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        'The room does not match this booking request',
      );
    }
    expectedRoomId = requestRoomId;
    expectedRoomOwnerId = ownerId;
  } else {
    expectedRoomOwnerId = otherUserId;
  }

  const preliminaryRoom = await db
    .collection('rooms')
    .doc(expectedRoomId)
    .get();
  if (!preliminaryRoom.exists) {
    throw new functions.https.HttpsError(
      'not-found',
      'That room no longer exists',
    );
  }
  const preliminaryRoomOwnerId = String(
    preliminaryRoom.get('ownerId') || '',
  ).trim();
  if (!preliminaryRoomOwnerId) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'This listing has no owner',
    );
  }
  if (preliminaryRoomOwnerId !== expectedRoomOwnerId) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'The room owner does not match this conversation participant.',
    );
  }

  const [preliminaryCaller, preliminaryPeer] = await Promise.all([
    db.collection('users').doc(uid).get(),
    db.collection('users').doc(otherUserId).get(),
  ]);
  const callerIsStudent = canBookAsStudent({
    exists: preliminaryCaller.exists,
    registrationCompleted: preliminaryCaller.get('registrationCompleted'),
    isActive: preliminaryCaller.get('isActive'),
    role: preliminaryCaller.get('role'),
  });
  const callerIsOwner = canActAsRoomOwner({
    exists: preliminaryCaller.exists,
    registrationCompleted: preliminaryCaller.get('registrationCompleted'),
    isActive: preliminaryCaller.get('isActive'),
    role: preliminaryCaller.get('role'),
  });
  const peerIsStudent = canBookAsStudent({
    exists: preliminaryPeer.exists,
    registrationCompleted: preliminaryPeer.get('registrationCompleted'),
    isActive: preliminaryPeer.get('isActive'),
    role: preliminaryPeer.get('role'),
  });
  const peerIsOwner = canActAsRoomOwner({
    exists: preliminaryPeer.exists,
    registrationCompleted: preliminaryPeer.get('registrationCompleted'),
    isActive: preliminaryPeer.get('isActive'),
    role: preliminaryPeer.get('role'),
  });
  if (!callerIsStudent && !callerIsOwner) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'This account cannot start a conversation.',
    );
  }
  if (requestRef) {
    if (
      (requestCallerIsStudent && !callerIsStudent) ||
      (!requestCallerIsStudent && !callerIsOwner)
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This account cannot open this booking conversation.',
      );
    }
    if (
      (requestCallerIsStudent && !peerIsOwner) ||
      (!requestCallerIsStudent && !peerIsStudent)
    ) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The other participant is no longer available for this conversation.',
      );
    }
  } else if (!callerIsStudent || !peerIsOwner) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'A room conversation may only be opened with the owner of that room.',
    );
  }

  // The peer is now proven to be the other party in this exact booking or
  // room interaction. Only then is its live Firebase phone checked. The
  // transaction below re-reads the peer and refuses any changed identity or
  // role.
  expectedPeerRole = participantRole(preliminaryPeer);
  await assertLiveParticipantPhone(otherUserId, expectedPeerRole);

  const participants = [uid, otherUserId].sort();
  const conversationId = participants.join('_');
  const conversationRef = db.collection('conversations').doc(conversationId);
  let result: Record<string, any> = {};

  await db.runTransaction(async (transaction) => {
    let effectiveRoomId = requestedRoomId;
    let requestSnapshot: firestore.DocumentSnapshot | null = null;
    let requestStatus = '';

    // A booking request is the owner-side route into a conversation. The
    // request itself proves that the two accounts may talk, and its room is
    // the listing shown in the chat.
    if (requestRef) {
      requestSnapshot = await transaction.get(requestRef);
      if (!requestSnapshot.exists) {
        throw new functions.https.HttpsError(
          'not-found',
          'That booking request no longer exists',
        );
      }
      const request = requestSnapshot.data() as Record<string, any>;
      const studentId = String(request.studentId || '').trim();
      const ownerId = String(request.ownerId || '').trim();
      const requestRoomId = String(request.roomId || '').trim();
      requestStatus = String(request.status || '').trim();
      const callerIsStudent = studentId === uid;
      const callerIsOwner = ownerId === uid;
      if (!callerIsStudent && !callerIsOwner) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'This booking request belongs to somebody else',
        );
      }
      const expectedPeerId = callerIsStudent ? ownerId : studentId;
      if (!expectedPeerId || expectedPeerId !== otherUserId) {
        throw new functions.https.HttpsError(
          'invalid-argument',
          'The conversation participant does not match this booking request',
        );
      }
      if (!requestRoomId) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'This booking request does not identify a room',
        );
      }
      if (requestedRoomId && requestedRoomId !== requestRoomId) {
        throw new functions.https.HttpsError(
          'invalid-argument',
          'The room does not match this booking request',
        );
      }
      effectiveRoomId = requestRoomId;
    }

    const roomRef = db.collection('rooms').doc(effectiveRoomId);
    const roomSnapshot = await transaction.get(roomRef);
    const callerSnapshot = await transaction.get(
      db.collection('users').doc(uid),
    );
    const peerSnapshot = await transaction.get(
      db.collection('users').doc(otherUserId),
    );
    assertParticipantRoleUnchanged(
      peerSnapshot,
      expectedPeerRole,
      'The other participant is no longer available for this conversation.',
    );

    if (!roomSnapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That room no longer exists',
      );
    }

    const roomOwnerId = String(roomSnapshot.get('ownerId') || '').trim();
    if (!roomOwnerId) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This listing has no owner',
      );
    }

    const callerIsStudent = canBookAsStudent({
      exists: callerSnapshot.exists,
      registrationCompleted: callerSnapshot.get('registrationCompleted'),
      isActive: callerSnapshot.get('isActive'),
      role: callerSnapshot.get('role'),
    });
    const callerIsOwner = canActAsRoomOwner({
      exists: callerSnapshot.exists,
      registrationCompleted: callerSnapshot.get('registrationCompleted'),
      isActive: callerSnapshot.get('isActive'),
      role: callerSnapshot.get('role'),
    });
    const peerIsStudent = canBookAsStudent({
      exists: peerSnapshot.exists,
      registrationCompleted: peerSnapshot.get('registrationCompleted'),
      isActive: peerSnapshot.get('isActive'),
      role: peerSnapshot.get('role'),
    });
    const peerIsOwner = canActAsRoomOwner({
      exists: peerSnapshot.exists,
      registrationCompleted: peerSnapshot.get('registrationCompleted'),
      isActive: peerSnapshot.get('isActive'),
      role: peerSnapshot.get('role'),
    });

    if (requestSnapshot) {
      // The request route is symmetric: either the student or the owner may
      // open the conversation, provided both live roles are still intact.
      if (
        !((callerIsStudent && peerIsOwner) ||
          (callerIsOwner && peerIsStudent))
      ) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'One of the booking accounts is no longer available.',
        );
      }
      if (roomOwnerId !== (callerIsOwner ? uid : otherUserId)) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'The room owner does not match this booking request.',
        );
      }
    } else {
      // The room route remains the verified student-to-owner flow.
      if (!callerIsStudent) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'Only a live student account can start a room conversation.',
        );
      }
      if (!peerIsOwner || roomOwnerId !== otherUserId) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'A room conversation may only be opened with the owner of that room.',
        );
      }
    }

    const blockState = await readPairBlockStateInTransaction(
      transaction,
      uid,
      otherUserId,
    );
    const conversationSnapshot = await transaction.get(conversationRef);
    if (conversationSnapshot.get('deletionInProgress') === true) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This conversation is being closed.',
      );
    }

    // A terminal request must not authorize a **new** conversation. An
    // already-existing conversation remains available so its history is not
    // lost when a booking is declined or cancelled. The room-only inquiry
    // route remains available to a live student and is verified separately.
    if (
      !conversationSnapshot.exists &&
      requestSnapshot &&
      !CONVERSATION_REQUEST_STATUSES.has(requestStatus)
    ) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This booking request is closed and cannot start a conversation.',
      );
    }

    const requestStudentId = String(
      requestSnapshot?.get('studentId') || '',
    ).trim();
    const requestOwnerId = String(
      requestSnapshot?.get('ownerId') || '',
    ).trim();
    const requestCurrentNameFor = (participantId: string): string =>
      participantId === requestStudentId
        ? safeDisplayText(requestSnapshot?.get('studentName'), 80)
        : participantId === requestOwnerId
        ? safeDisplayText(requestSnapshot?.get('ownerName'), 80)
        : '';
    const requestSnapshotNameFor = (participantId: string): string =>
      participantId === requestStudentId
        ? safeDisplayText(requestSnapshot?.get('studentNameAtRequest'), 80)
        : participantId === requestOwnerId
        ? safeDisplayText(requestSnapshot?.get('ownerNameAtRequest'), 80)
        : '';
    const participantNames = {
      [uid]:
        profileDisplayName(callerSnapshot) ||
        requestCurrentNameFor(uid) ||
        requestSnapshotNameFor(uid) ||
        uid,
      [otherUserId]:
        profileDisplayName(peerSnapshot) ||
        requestCurrentNameFor(otherUserId) ||
        requestSnapshotNameFor(otherUserId) ||
        otherUserId,
    };
    const roomTitle =
      safeRoomTitle(roomSnapshot.get('title') || '') ||
      safeRoomTitle(requestSnapshot?.get('roomTitle')) ||
      safeRoomTitle(requestSnapshot?.get('roomTitleAtRequest'));
    const contextId = requestId || effectiveRoomId;
    const contextRef = conversationRef
      .collection('contexts')
      .doc(contextId);
    // Context documents are create-once. The captured listing title and the
    // original capture time describe the context which opened this chat and
    // must not be reset merely because the conversation is opened again.
    // The context is read before either parent or child is written because a
    // Firestore transaction cannot read a document after writing it.
    const contextSnapshot = await transaction.get(contextRef);

    if (conversationSnapshot.exists) {
      const existing = Array.from(
        new Set(
          (conversationSnapshot.get('participantIds') || []) as string[],
        ),
      ).sort();
      if (
        existing.length !== 2 ||
        existing[0] !== participants[0] ||
        existing[1] !== participants[1]
      ) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'This conversation belongs to different participants.',
        );
      }

      // Keep the listing context stable even when the same student and
      // owner discuss more than one room. The parent keeps the most recent
      // convenience fields; the context document keeps the exact room title
      // for the request or room which opened this chat. It is never
      // overwritten, so `capturedAt` remains the original capture time.
      if (!contextSnapshot.exists) {
        transaction.set(contextRef, {
          contextId,
          roomId: effectiveRoomId,
          roomTitle,
          requestId: requestId || null,
          capturedAt: firestore.FieldValue.serverTimestamp(),
        });
      }

      // An existing conversation stays readable after a block, but the
      // Firestore rules refuse every new message in either direction.
      transaction.update(conversationRef, {
        participantNames,
        roomId: effectiveRoomId,
        roomTitle,
      });
      result = {
        success: true,
        conversationId,
        peerId: otherUserId,
        peerName: participantNames[otherUserId],
        peerRole: peerIsOwner ? 'owner' : 'student',
        roomId: effectiveRoomId,
        roomTitle,
        requestId: requestId || null,
        blockedByMe: blockState.firstBlockedSecond,
        blockedMe: blockState.secondBlockedFirst,
        blockedByCaller: blockState.firstBlockedSecond,
        callerBlockedByPeer: blockState.secondBlockedFirst,
        canSend: !blockState.firstBlockedSecond && !blockState.secondBlockedFirst,
      };
      return;
    }

    // A block prevents a new conversation. It does not hide an existing
    // conversation, so the user can still see the history and unblock later.
    assertPairIsNotBlocked(blockState);

    transaction.set(conversationRef, {
      conversationId,
      participantIds: participants,
      participantNames,
      roomId: effectiveRoomId,
      roomTitle,
      createdByServer: true,
      lastMessage: '',
      lastMessageAt: firestore.FieldValue.serverTimestamp(),
      createdAt: firestore.FieldValue.serverTimestamp(),
      updatedAt: firestore.FieldValue.serverTimestamp(),
      unreadCount: {},
    });
    if (!contextSnapshot.exists) {
      transaction.set(contextRef, {
        contextId,
        roomId: effectiveRoomId,
        roomTitle,
        requestId: requestId || null,
        capturedAt: firestore.FieldValue.serverTimestamp(),
      });
    }

    result = {
      success: true,
      conversationId,
      peerId: otherUserId,
      peerName: participantNames[otherUserId],
      peerRole: peerIsOwner ? 'owner' : 'student',
      roomId: effectiveRoomId,
      roomTitle,
      requestId: requestId || null,
      blockedByMe: false,
      blockedMe: false,
      blockedByCaller: false,
      callerBlockedByPeer: false,
      canSend: true,
    };
  });

  return result;
});

/**
 * Writes the notification for one chat message.
 *
 * A client may not choose notification text or create an arbitrary number
 * of notifications. It names the exact message which it just sent; the
 * server reads that message, verifies its sender and recipient, derives the
 * title and body from the stored content, and writes one deterministic
 * notification. Calling the function again for the same message is
 * idempotent.
 */
export const notifyUser = callableHttps.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Please sign in first');
  }

  const uid = context.auth.uid;
  await assertActiveAccount(uid);
  const recipientId = String(data?.userId || '').trim();
  const type = String(data?.type || '').trim();
  const payload = (data?.data && typeof data.data === 'object'
    ? data.data
    : {}) as Record<string, unknown>;

  if (!recipientId) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing recipient');
  }
  if (recipientId === uid) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'You cannot send a notification to yourself',
    );
  }
  if (type !== 'newMessage') {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Only chat notifications may be sent by a client',
    );
  }

  const conversationId = String(payload.conversationId || '').trim();
  const messageId = String(payload.messageId || '').trim();
  if (!conversationId || !messageId) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Missing chat message',
    );
  }
  if (conversationId.length > 512 || messageId.length > 512) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid chat message');
  }

  // Prove the caller/recipient relationship before looking up the recipient's
  // live phone. Both ids are client supplied; checking Firebase Auth first
  // would expose an arbitrary account's phone-verification state.
  const preliminaryConversation = await db
    .collection('conversations')
    .doc(conversationId)
    .get();
  if (!preliminaryConversation.exists) {
    throw new functions.https.HttpsError('not-found', 'Unknown conversation');
  }
  const preliminaryParticipants = Array.from(
    new Set(
      ((preliminaryConversation.get('participantIds') || []) as string[]).filter(
        (participantId) =>
          typeof participantId === 'string' && participantId.trim().length > 0,
      ),
    ),
  );
  const preliminaryOtherParticipant =
    preliminaryParticipants.length === 2
      ? preliminaryParticipants.find((participantId) => participantId !== uid)
      : undefined;
  if (
    preliminaryParticipants.length !== 2 ||
    !preliminaryParticipants.includes(uid) ||
    preliminaryOtherParticipant !== recipientId
  ) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'You can only notify the other participant of a conversation',
    );
  }

  const preliminaryMessage = await db
    .collection('conversations')
    .doc(conversationId)
    .collection('messages')
    .doc(messageId)
    .get();
  if (!preliminaryMessage.exists) {
    throw new functions.https.HttpsError(
      'not-found',
      'That chat message no longer exists',
    );
  }
  const preliminaryMessageData =
    preliminaryMessage.data() as Record<string, any>;
  if (
    String(preliminaryMessageData.senderId || '') !== uid ||
    String(preliminaryMessageData.receiverId || '') !== recipientId ||
    String(preliminaryMessageData.conversationId || '') !== conversationId
  ) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'You can only notify somebody about a message which you sent to them.',
    );
  }

  // An opaque administrator support identity is only a routing label. Resolve
  // it through the server-only conversation operation so the notification is
  // delivered to the real administrator instead of the synthetic profile.
  const preliminarySupportOperation = await db
    .collection(ADMIN_SUPPORT_CONVERSATION_OPERATIONS)
    .doc(conversationId)
    .get();
  let notificationRecipientId = recipientId;
  if (
    preliminaryConversation.exists &&
    preliminaryConversation.get('conversationType') === 'adminSupport'
  ) {
    const conversationAdminId = String(
      preliminaryConversation.get('adminId') || '',
    ).trim();
    const operation = preliminarySupportOperation.exists
      ? (preliminarySupportOperation.data() as Record<string, any>)
      : null;
    if (conversationAdminId === ADMIN_SUPPORT_IDENTITY) {
      if (
        !operation ||
        String(operation.conversationId || '').trim() !== conversationId ||
        String(operation.adminIdentity || '').trim() !== conversationAdminId ||
        String(operation.targetUid || '').trim() !== uid ||
        recipientId !== conversationAdminId
      ) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'You can only notify the other participant of a conversation',
        );
      }
      notificationRecipientId = String(operation.adminUid || '').trim();
    } else if (
      !conversationAdminId ||
      recipientId !== conversationAdminId ||
      (operation && String(operation.adminUid || '').trim() !== conversationAdminId)
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'You can only notify the other participant of a conversation',
      );
    }
    if (!notificationRecipientId) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'The administrator for this conversation is no longer available.',
      );
    }
  }

  // A student or owner recipient is a participant in the conversation and
  // therefore needs a live verified Firebase phone. Administrators remain
  // exempt. The transaction below re-reads the recipient and checks the same
  // role, registration and active state before writing the notification.
  const preliminaryRecipient = await db
    .collection('users')
    .doc(notificationRecipientId)
    .get();
  const expectedRecipientRole = participantRole(preliminaryRecipient);
  await assertLiveParticipantPhone(
    notificationRecipientId,
    expectedRecipientRole,
  );

  // The deterministic id makes the notification idempotent. One sent
  // message can therefore create at most one notification, no matter how
  // often the client retries the callable.
  const notificationId = `chat-${crypto
    .createHash('sha256')
    .update(`${conversationId}:${messageId}`)
    .digest('hex')}`;
  const notificationRef = db.collection('notifications').doc(notificationId);

  const notification = await db.runTransaction(async (transaction) => {
    // The live actor, recipient, conversation, exact message and existing
    // notification are checked in one transaction. A ban, deletion fence or
    // conversation cleanup which commits first therefore rejects the late
    // notification.
    const actorSnapshot = await transaction.get(
      db.collection('users').doc(uid),
    );
    const actorState = {
      exists: actorSnapshot.exists,
      registrationCompleted: actorSnapshot.get('registrationCompleted'),
      isActive: actorSnapshot.get('isActive'),
      role: actorSnapshot.get('role'),
    };
    const actorIsAdmin = canActAsAdmin(actorState);
    const actorIsTenant =
      canBookAsStudent(actorState) || canActAsRoomOwner(actorState);
    if (!actorIsAdmin && !actorIsTenant) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'This account is not allowed to send notifications.',
      );
    }

    const recipientSnapshot = await transaction.get(
      db.collection('users').doc(notificationRecipientId),
    );
    if (!notificationRecipientAllows(recipientSnapshot, type)) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The recipient is no longer available for notifications.',
      );
    }
    assertParticipantRoleUnchanged(
      recipientSnapshot,
      expectedRecipientRole,
      'The recipient is no longer available for notifications.',
    );
    if (
      (expectedRecipientRole === 'student' ||
        expectedRecipientRole === 'owner') &&
      recipientSnapshot.get('registrationCompleted') !== true
    ) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'The recipient is no longer available for notifications.',
      );
    }

    const [conversationSnapshot, supportOperationSnapshot] =
      await Promise.all([
        transaction.get(
          db.collection('conversations').doc(conversationId),
        ),
        transaction.get(
          db
            .collection(ADMIN_SUPPORT_CONVERSATION_OPERATIONS)
            .doc(conversationId),
        ),
      ]);
    if (!conversationSnapshot.exists) {
      throw new functions.https.HttpsError('not-found', 'Unknown conversation');
    }
    if (conversationSnapshot.get('deletionInProgress') === true) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'This conversation is being closed.',
      );
    }

    if (conversationSnapshot.get('conversationType') === 'adminSupport') {
      const conversationAdminId = String(
        conversationSnapshot.get('adminId') || '',
      ).trim();
      const operation = supportOperationSnapshot.exists
        ? (supportOperationSnapshot.data() as Record<string, any>)
        : null;
      if (conversationAdminId === ADMIN_SUPPORT_IDENTITY) {
        if (
          !operation ||
          String(operation.conversationId || '').trim() !== conversationId ||
          String(operation.adminIdentity || '').trim() !== conversationAdminId ||
          String(operation.targetUid || '').trim() !== uid ||
          String(operation.adminUid || '').trim() !== notificationRecipientId
        ) {
          throw new functions.https.HttpsError(
            'permission-denied',
            'You can only notify the other participant of a conversation',
          );
        }
      } else if (
        !conversationAdminId ||
        recipientId !== conversationAdminId ||
        (operation &&
          String(operation.adminUid || '').trim() !== conversationAdminId)
      ) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'You can only notify the other participant of a conversation',
        );
      }
      if (
        !canActAsAdmin({
          exists: recipientSnapshot.exists,
          registrationCompleted: recipientSnapshot.get('registrationCompleted'),
          isActive: recipientSnapshot.get('isActive'),
          role: recipientSnapshot.get('role'),
        })
      ) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'The administrator for this conversation is no longer available.',
        );
      }
    }

    const participants = (conversationSnapshot.get('participantIds') ||
      []) as string[];
    const uniqueParticipants = Array.from(new Set(participants));
    const otherParticipant =
      uniqueParticipants.length === 2
        ? uniqueParticipants.find((participant) => participant !== uid)
        : undefined;

    if (
      uniqueParticipants.length !== 2 ||
      !uniqueParticipants.includes(uid) ||
      otherParticipant !== recipientId
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'You can only notify the other participant of a conversation',
      );
    }

    // New conversations are created by the server after it verifies the room
    // and its owner. Legacy conversations do not carry that marker, so their
    // parties still have to be the two sides of a real booking.
    const serverVerifiedConversation =
      conversationSnapshot.get('createdByServer') === true;
    if (
      !serverVerifiedConversation &&
      !(await hasBookingRelationshipInTransaction(
        transaction,
        uid,
        recipientId,
      ))
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'You can only message the other participant of an authorized conversation.',
      );
    }

    const blockState = await readPairBlockStateInTransaction(
      transaction,
      uid,
      recipientId,
    );
    assertPairIsNotBlocked(blockState);

    const messageSnapshot = await transaction.get(
      db
        .collection('conversations')
        .doc(conversationId)
        .collection('messages')
        .doc(messageId),
    );
    if (!messageSnapshot.exists) {
      throw new functions.https.HttpsError(
        'not-found',
        'That chat message no longer exists',
      );
    }

    const message = messageSnapshot.data() as Record<string, any>;
    if (
      String(message.senderId || '') !== uid ||
      String(message.receiverId || '') !== recipientId ||
      String(message.conversationId || '') !== conversationId
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'You can only notify somebody about a message which you sent to them.',
      );
    }

    const existingNotification = await transaction.get(notificationRef);
    if (existingNotification.exists) {
      return { created: false, title: '', body: '' };
    }

    // The notification text is derived from the stored message. The client
    // cannot replace it with arbitrary text or use the callable as a general
    // notification sender.
    //
    // A support reply is the one exception: its text is private to the
    // support conversation. Copying it into the administrator's in-app or
    // push notification would expose it on a lock screen and outside the
    // conversation. The administrator receives a generic prompt and opens
    // the conversation to read the reply.
    const isAdminSupportConversation =
      conversationSnapshot.get('conversationType') === 'adminSupport';
    const messageType = String(message.type || 'text').trim().toLowerCase();
    const storedContent = String(message.content || '').trim();
    let title = 'New message';
    let body = storedContent;
    if (isAdminSupportConversation) {
      title = 'New support reply';
      body = 'You have a new support reply.';
    } else if (messageType === 'image') {
      title = 'New photo';
      if (!body) body = 'A photo was sent.';
    } else if (messageType === 'contactshare') {
      title = 'New contact';
      if (!body) body = 'A contact was shared.';
    }
    if (!body) body = 'A new message was sent.';
    if (body.length > 1000) body = `${body.substring(0, 999)}…`;

    transaction.set(notificationRef, {
      userId: notificationRecipientId,
      title,
      body,
      type,
      data: { conversationId, messageId },
      read: false,
      createdAt: firestore.FieldValue.serverTimestamp(),
    });

    return { created: true, title, body };
  });

  // The message is also **pushed** to the device. The push happens only
  // when the one deterministic in-app notification was really created.
  if (notification.created) {
    await pushToDevice(
      notificationRecipientId,
      notification.title,
      notification.body,
      { conversationId, messageId, type },
    );
  }

  return { success: true, created: notification.created };
});
