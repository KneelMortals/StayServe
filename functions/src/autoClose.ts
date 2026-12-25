import * as functions from 'firebase-functions/v1';
import * as firestore from 'firebase-admin/firestore';

// Creates the default Firebase app before this module opens Firestore —
// see the comment in `./firebase.ts`.
import './firebase';

import {
  AWAITING_PAYMENT_STATUSES,
  BOOKING_PAYMENT_WINDOW_MS,
  isRequestExpiredUnpaid,
  paymentIsAwaitingSettlement,
} from './bookingAccess';
import { areNotificationsEnabled } from './platform';
import { notify } from './notifications';

const db = firestore.getFirestore();

/** Why the server closed a booking request automatically. */
export type AutoCloseReason = 'timeout' | 'roomTaken';

/**
 * The server-owned fields which close a request automatically.
 *
 * The request stays in the history with its payment fields untouched — the
 * administrator may still need to reject a payment which was submitted before
 * the request closed.
 */
export function autoCloseRequestUpdates(
  reason: AutoCloseReason,
): Record<string, any> {
  return {
    status: 'autoClosed',
    autoClosedAt: firestore.FieldValue.serverTimestamp(),
    autoCloseReason: reason,
    updatedAt: firestore.FieldValue.serverTimestamp(),
  };
}

/** The notification body shown to one side of an auto-closed request. */
export function autoCloseNotificationBody(
  reason: AutoCloseReason,
  isStudent: boolean,
): string {
  if (reason === 'roomTaken') {
    return isStudent
      ? 'Your booking request was closed because another student paid for the same room.'
      : 'A booking request for your room was closed because another student paid for the room.';
  }
  return isStudent
    ? 'Your booking request was automatically closed because the platform fee was not paid within 24 hours.'
    : 'A booking request for your room was automatically closed because the platform fee was not paid within 24 hours.';
}

/**
 * Tells both sides of an automatically closed request what happened.
 *
 * Honours the admin notification switch exactly like every other booking
 * notification. The notification helper itself never throws, so a failed
 * delivery can never undo the committed closure.
 */
export async function notifyAutoClosedRequests(
  requests: readonly Record<string, any>[],
  reason: AutoCloseReason,
  notificationsEnabled?: boolean,
): Promise<void> {
  if (requests.length === 0) return;

  let enabled = notificationsEnabled;
  if (enabled === undefined) {
    try {
      enabled = await areNotificationsEnabled();
    } catch (error) {
      console.error('Could not read the notification setting:', error);
      enabled = true;
    }
  }
  if (!enabled) {
    console.log('Notifications are disabled — skipping auto-close notification');
    return;
  }

  const notifications: Promise<boolean>[] = [];
  const send = (
    userId: string,
    body: string,
    data: Record<string, string>,
  ): void => {
    notifications.push(
      notify(userId, 'Booking request closed', body, 'joinRequest', data).catch(
        (error) => {
          // A notification must never fail the sweep or the booking callable.
          console.error('Could not notify about the auto-closed request:', error);
          return false;
        },
      ),
    );
  };
  for (const request of requests) {
    const requestId = String(request.requestId || '').trim();
    const roomId = String(request.roomId || '').trim();
    const studentId = String(request.studentId || '').trim();
    const ownerId = String(request.ownerId || '').trim();
    const data = { requestId, roomId };
    if (studentId) {
      send(studentId, autoCloseNotificationBody(reason, true), data);
    }
    if (ownerId && ownerId !== studentId) {
      send(ownerId, autoCloseNotificationBody(reason, false), data);
    }
  }
  await Promise.all(notifications);
}

/** How many candidate requests one sweep page reads. */
const SWEEP_PAGE_SIZE = 100;

/**
 * Closes every accepted request whose 24-hour payment window has passed
 * without a payment.
 *
 * The candidate query is only a superset: the transaction re-reads the
 * request and its payment record, so a payment submitted or verified in the
 * meantime is never closed by the timeout. The sweep is idempotent.
 */
export async function closeExpiredUnpaidRequests(
  nowMs: number = Date.now(),
): Promise<{ checked: number; closed: number }> {
  const cutoff = firestore.Timestamp.fromMillis(
    nowMs - BOOKING_PAYMENT_WINDOW_MS,
  );
  let checked = 0;
  const closedRequests: Record<string, any>[] = [];

  for (const status of AWAITING_PAYMENT_STATUSES) {
    let cursor: firestore.QueryDocumentSnapshot | undefined;
    // eslint-disable-next-line no-constant-condition
    while (true) {
      let query = db
        .collection('joinRequests')
        .where('status', '==', status)
        .where('createdAt', '<=', cutoff)
        .orderBy('createdAt', 'desc');
      if (cursor) query = query.startAfter(cursor);

      const page = await query.limit(SWEEP_PAGE_SIZE).get();
      if (page.empty) break;

      for (const doc of page.docs) {
        checked += 1;
        const candidate = doc.data() as Record<string, any>;
        if (!isRequestExpiredUnpaid(candidate, nowMs)) continue;

        const closed = await db.runTransaction(async (transaction) => {
          const requestRef = doc.ref;
          const paymentRef = db.collection('payments').doc(doc.id);
          const [requestSnapshot, paymentSnapshot] = await transaction.getAll(
            requestRef,
            paymentRef,
          );
          if (!requestSnapshot.exists) return null;

          const fresh = requestSnapshot.data() as Record<string, any>;
          if (!isRequestExpiredUnpaid(fresh, nowMs)) return null;

          const payment = paymentSnapshot.exists
            ? (paymentSnapshot.data() as Record<string, any>)
            : null;
          if (paymentIsAwaitingSettlement(payment)) return null;

          transaction.update(requestRef, autoCloseRequestUpdates('timeout'));
          return {
            ...fresh,
            requestId: String(fresh.requestId || doc.id),
          };
        });

        if (closed) closedRequests.push(closed);
      }

      if (page.size < SWEEP_PAGE_SIZE) break;
      cursor = page.docs[page.docs.length - 1];
    }
  }

  if (closedRequests.length > 0) {
    await notifyAutoClosedRequests(closedRequests, 'timeout');
  }

  return { checked, closed: closedRequests.length };
}

/**
 * Scheduled sweep for unpaid booking requests.
 *
 * Runs every five minutes so a request closes shortly after its 24-hour
 * payment window ends without an administrator having to do anything.
 */
export const autoCloseStaleBookingRequests = functions.pubsub
  .schedule('every 5 minutes')
  .onRun(async () => {
    const summary = await closeExpiredUnpaidRequests();
    console.log(
      `Auto-close sweep: checked ${summary.checked}, closed ${summary.closed}`,
    );
    return summary;
  });
