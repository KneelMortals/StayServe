import * as firestore from 'firebase-admin/firestore';
import * as auth from 'firebase-admin/auth';

// Creates the default Firebase app before this module opens Firestore —
// see the comment in `./firebase.ts`.
import './firebase';

const db = firestore.getFirestore();

/**
 * The request statuses which represent an active, joined booking.
 *
 * These are the only requests which contribute to a room's occupancy and
 * the only requests which make a room appear in a student's joined rooms.
 */
export const ACTIVE_BOOKING_STATUSES = [
  'adminReviewed',
  // Legacy spelling of `adminReviewed`; old joined rooms must keep their
  // visit details and review access.
  'admin_reviewed',
];

/**
 * The states of a join request in which the **owner has accepted** it.
 *
 * The owner accepts a request by moving it to `ownerConfirmed`. The student
 * then confirms it (`studentConfirmed`) and payment verification activates
 * the booking (`adminReviewed`). All three mean the same thing for the two
 * features that are built on top of that acceptance:
 *
 *  - the student may **review** the room, and
 *  - the student may see **where** the room is.
 *
 * The check lives here — and only here — so that the two features can never
 * drift apart.
 */
export const OWNER_ACCEPTED_STATUSES = [
  'ownerConfirmed',
  'studentConfirmed',
  ...ACTIVE_BOOKING_STATUSES,
];

/**
 * Whether an account with the given live role may create a booking request.
 *
 * Bookings are for students. Owners and admins may manage listings or
 * review bookings, but they must never be able to become tenants themselves.
 */
export function canCreateBookingForRole(role: unknown): boolean {
  return String(role ?? '').trim().toLowerCase() === 'student';
}

/** The live profile fields which decide whether an account may be a tenant. */
export interface BookingAccountState {
  exists: boolean;
  registrationCompleted: unknown;
  isActive: unknown;
  role: unknown;
}

/**
 * Whether a live profile may act as the student in a booking.
 *
 * This is deliberately stricter than checking the role alone. The account
 * must also have completed registration and must still be active; otherwise
 * a banned or half-registered account could pass the student-role check.
 *
 * The live Firebase Auth phone is deliberately not part of this pure
 * Firestore-state decision. Callers authorize the phone separately before
 * entering a transaction, because the server-owned `phoneVerified` field is
 * only a rules-facing cache and a best-effort cache refresh must never
 * invalidate an otherwise valid live identity.
 */
export function canBookAsStudent<T extends BookingAccountState>(
  profile: T,
): boolean {
  return (
    profile.exists &&
    profile.registrationCompleted === true &&
    profile.isActive === true &&
    canCreateBookingForRole(profile.role)
  );
}

/**
 * Whether a live profile may act as the owner of a room booking.
 *
 * Owner approval and cancellation are owner-only operations. The role is
 * checked in Firestore (the live source of truth), together with the
 * registration and activation state, so a demoted or banned owner cannot
 * keep using an already-issued owner token. The verified phone is checked
 * separately against live Firebase Auth for the same reason described on
 * [canBookAsStudent].
 */
export function canActAsRoomOwner<T extends BookingAccountState>(
  profile: T,
): boolean {
  return (
    profile.exists &&
    profile.registrationCompleted === true &&
    profile.isActive === true &&
    String(profile.role ?? '').trim().toLowerCase() === 'owner'
  );
}

/**
 * Whether a booking has two distinct, identified parties.
 *
 * A tenant and the owner may never be the same account. Empty identities are
 * rejected as well: a malformed request must not be activated.
 */
export function hasValidBookingParties(value: Record<string, any>): boolean {
  const studentId = String(value.studentId || '').trim();
  const ownerId = String(value.ownerId || '').trim();
  return !!studentId && !!ownerId && studentId !== ownerId;
}

/**
 * Whether a payment record belongs to exactly the booking request which is
 * being verified.
 *
 * Every identity is compared: request id, tenant, owner and room. A payment
 * for another booking can therefore never activate this request.
 */
export function paymentMatchesBookingRequest(
  payment: Record<string, any>,
  request: Record<string, any>,
  requestId: string,
): boolean {
  const expectedRequestId = String(requestId || '').trim();
  if (!expectedRequestId) return false;

  const storedRequestId = String(request.requestId || '').trim();
  if (storedRequestId && storedRequestId !== expectedRequestId) return false;

  return (
    String(payment.requestId || '').trim() === expectedRequestId &&
    String(payment.studentId || '').trim() ===
      String(request.studentId || '').trim() &&
    String(payment.ownerId || '').trim() === String(request.ownerId || '').trim() &&
    String(payment.roomId || '').trim() === String(request.roomId || '').trim()
  );
}

/**
 * Whether the owner has accepted a request that is in the given state.
 */
export function ownerHasAccepted(status: string): boolean {
  return OWNER_ACCEPTED_STATUSES.indexOf(status) >= 0;
}

/**
 * Whether a booking has reached a payment state that must be settled by an
 * admin instead of being cancelled by one of the two parties.
 *
 * A submitted reference is not proof that the money arrived, but it is a
 * live payment attempt. The request therefore cannot be cancelled underneath
 * the admin: verification activates it, while rejection restores the payable
 * state.
 *
 * The status alone is not enough: the payment fields are what really matter,
 * and the status is only the summary of them.
 */
export function paymentAlreadyMade(request: Record<string, any>): boolean {
  if (request.advancePaid === true) return true;
  if (request.platformCutTaken === true) return true;

  const status = String(request.advancePaymentStatus || '');
  return status === 'submitted' || status === 'verified';
}

/**
 * How long a booking request may stay unpaid after the owner accepted it.
 *
 * The platform-fee payment window starts when the owner accepts the request
 * (`ownerConfirmedAt`). If an older document has no acceptance timestamp,
 * its creation time is used, so the clock can never be skipped forever.
 */
export const BOOKING_PAYMENT_WINDOW_MS = 24 * 60 * 60 * 1000;

/**
 * The accepted request states in which the platform-fee payment is due.
 *
 * The legacy snake-case spellings are included because old documents may
 * still carry them.
 */
export const AWAITING_PAYMENT_STATUSES = [
  'ownerConfirmed',
  'owner_confirmed',
  'studentConfirmed',
  'student_confirmed',
];

/**
 * The request states in which a booking is over for good.
 *
 * A cancelled, declined or automatically closed request can never become a
 * live booking again. The records which belong to it are therefore
 * **history**, not live booking data — as long as no money is still waiting
 * for its settlement.
 */
export const TERMINAL_BOOKING_STATUSES = ['cancelled', 'rejected', 'autoClosed'];

/** Reads a Firestore timestamp-like value into epoch milliseconds. */
export function timestampMillis(value: unknown): number | null {
  if (value === null || value === undefined) return null;
  if (typeof value === 'number') {
    return Number.isFinite(value) ? value : null;
  }
  if (value instanceof Date) {
    const time = value.getTime();
    return Number.isFinite(time) ? time : null;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!trimmed) return null;
    const numeric = Number(trimmed);
    if (Number.isFinite(numeric)) return numeric;
    const parsed = Date.parse(trimmed);
    return Number.isFinite(parsed) ? parsed : null;
  }
  if (typeof value === 'object') {
    const candidate = value as Record<string, any>;
    if (typeof candidate.toMillis === 'function') {
      const millis = Number(candidate.toMillis());
      if (Number.isFinite(millis)) return millis;
    }
    const seconds = Number(candidate.seconds ?? candidate._seconds);
    if (Number.isFinite(seconds)) {
      const nanos = Number(candidate.nanoseconds ?? candidate._nanoseconds ?? 0);
      return (
        seconds * 1000 +
        Math.floor((Number.isFinite(nanos) ? nanos : 0) / 1e6)
      );
    }
  }
  return null;
}

/**
 * The moment the 24-hour payment window starts.
 *
 * The owner's acceptance is the anchor. A legacy document without
 * `ownerConfirmedAt` falls back to its creation time.
 */
export function paymentDeadlineAnchorMs(
  request: Record<string, any>,
): number | null {
  return (
    timestampMillis(request.ownerConfirmedAt) ??
    timestampMillis(request.createdAt)
  );
}

/**
 * Whether a booking request is past its 24-hour payment window and still
 * unpaid.
 *
 * Only accepted, not-yet-active requests with no payment activity qualify.
 * A submitted or verified payment is handled by the administrator and must
 * never be auto-closed by the payment timeout.
 */
export function isRequestExpiredUnpaid(
  request: Record<string, any>,
  nowMs: number,
): boolean {
  const status = String(request.status || '').trim();
  if (AWAITING_PAYMENT_STATUSES.indexOf(status) < 0) return false;
  if (paymentAlreadyMade(request)) return false;

  const anchor = paymentDeadlineAnchorMs(request);
  if (anchor === null) return false;
  return nowMs >= anchor + BOOKING_PAYMENT_WINDOW_MS;
}

/**
 * Whether a payment document is still waiting for the administrator (or has
 * already been settled). Such a payment must not be closed by the timeout
 * sweep or by a lazy expiry guard.
 */
export function paymentIsAwaitingSettlement(
  payment: Record<string, any> | null | undefined,
): boolean {
  if (!payment) return false;
  const status = String(payment.status || '').trim();
  return status === 'submitted' || status === 'verified';
}

/**
 * Whether a booking request still keeps an account from being deleted.
 *
 * The rule distinguishes **live** booking data from **historical** data:
 *
 *  - An active booking (`adminReviewed`) still occupies a room. It blocks the
 *    deletion until the booking is released.
 *  - A request which is still open (`pending`, `ownerConfirmed`,
 *    `studentConfirmed`) and which carries payment activity still needs an
 *    administrator to settle it. The documents have to survive that decision.
 *  - A **cancelled** or **declined** request whose payment was already
 *    settled is history. The money changed hands, the platform cut was taken
 *    and the booking itself is over — there is nothing left to settle and
 *    nothing live to protect. Such a request must not block the deletion of
 *    the account forever; the deletion removes the request and its payment
 *    record together with the rest of the personal data.
 *  - A cancelled request whose payment is still **submitted** is different:
 *    the administrator has not decided what to do with that money yet, so the
 *    payment still has to be settled before the data may disappear.
 */
export function requestBlocksAccountDeletion(
  request: Record<string, any>,
): boolean {
  const status = String(request.status || '').trim();

  // An active booking is live data, whatever the payment state says.
  // `ACTIVE_BOOKING_STATUSES` is used directly because `./bookings` imports
  // this module — importing it back would create a cycle.
  if (ACTIVE_BOOKING_STATUSES.indexOf(status) >= 0) return true;

  const terminal = TERMINAL_BOOKING_STATUSES.indexOf(status) >= 0;
  if (terminal) {
    // Only a payment which is still waiting for its settlement blocks the
    // deletion of a finished booking.
    return String(request.advancePaymentStatus || '').trim() === 'submitted';
  }

  // An open request with payment activity still needs a decision.
  return paymentAlreadyMade(request);
}

/**
 * Whether a payment record still keeps an account from being deleted.
 *
 * A `submitted` payment is waiting for the administrator: it has to be
 * verified or rejected before the booking data may disappear. A `verified`
 * payment is already settled — it is part of the history of a booking which
 * the account deletion removes together with the rest of the personal data.
 * The booking itself is protected by [requestBlocksAccountDeletion], which
 * blocks an account which still owns a live room.
 */
export function paymentBlocksAccountDeletion(
  payment: Record<string, any>,
): boolean {
  return String(payment.status || '').trim() === 'submitted';
}

/**
 * The request states in which a student may still withdraw their request.
 *
 * The snake-case spellings are legacy documents which the Flutter model
 * already normalizes to their canonical enum values. Accepting them here
 * keeps the server in step with the action shown by the app.
 */
const STUDENT_CANCELLABLE_STATUSES = [
  'pending',
  'ownerConfirmed',
  'owner_confirmed',
  'studentConfirmed',
  'student_confirmed',
];

/**
 * Whether a student may withdraw their own request before joining a room.
 *
 * A student may cancel a request which is still pending, or one which has
 * been confirmed by both sides but has not become an active booking yet.
 * Once the booking is active (`adminReviewed`) the student has joined the
 * room: only the room owner or an administrator may end it, and doing so must
 * go through the room-status release path.
 *
 * A payment attempt always blocks a direct cancellation, even in one of the
 * pre-join states above.
 */
export function canStudentCancelBooking(
  status: string,
  request: Record<string, any>,
): boolean {
  if (!STUDENT_CANCELLABLE_STATUSES.includes(status)) {
    return false;
  }
  return !paymentAlreadyMade(request);
}

/**
 * The name of a user — used to show who wrote a review.
 */
export async function displayNameOf(uid: string): Promise<string> {
  try {
    const snapshot = await db.collection('users').doc(uid).get();
    const name = String(snapshot.get('name') || '').trim();
    if (name) return name;

    const email = String(snapshot.get('email') || '').trim();
    if (email) return email.split('@')[0];

    const user = await auth.getAuth().getUser(uid);
    return String(user.displayName || user.email || '').split('@')[0];
  } catch (error) {
    console.error('Could not read the name of a user:', error);
    return '';
  }
}
