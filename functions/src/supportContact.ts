/**
 * The identity policy of the StayServe support channel.
 *
 * A tenant writes to the support team from the "Help & Support" screen. The
 * account needs one verified contact — a phone number or an email address —
 * so that the support team is able to answer.
 *
 * Both facts are read from the live Firebase Auth record. The profile is
 * only a server-owned cache of them and is never trusted on its own.
 *
 * The module has no dependency on the conversations, so every part of the
 * server may use it without creating an import cycle.
 */

import * as functions from 'firebase-functions/v1';
import * as firestore from 'firebase-admin/firestore';
import * as authSdk from 'firebase-admin/auth';

import { canActAsAdmin } from './accounts';
import { liveVerifiedPhoneFor } from './phoneVerification';
import {
  firebaseIdentityFromAuthUser,
  legacyEmailProofMatches,
} from './authIdentity';

// Creates the default Firebase app before this module opens Firestore —
// see the comment in `./firebase.ts`.
import './firebase';

const db = firestore.getFirestore();

/**
 * Confirms that the account may write to the support team.
 *
 * Every tenant needs one verified contact. A phone number and an email
 * address are both accepted, because not every account has both of them.
 */
export async function assertLiveSupportContact(uid: string): Promise<void> {
  if (!uid) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'Please sign in before using this feature.',
    );
  }

  let user: authSdk.UserRecord;
  try {
    user = await authSdk.getAuth().getUser(uid);
  } catch (error) {
    const code = String((error as { code?: unknown })?.code || '').trim();
    console.error('Could not read the live Firebase Auth identity:', error);
    throw new functions.https.HttpsError(
      code === 'auth/user-not-found' ? 'failed-precondition' : 'permission-denied',
      code === 'auth/user-not-found'
        ? 'Your authentication account no longer exists.'
        : 'The account state could not be verified. Please try again.',
    );
  }

  const verifiedPhone = await liveVerifiedPhoneFor(user);
  const identity = firebaseIdentityFromAuthUser(user, verifiedPhone);
  if (identity.phoneVerified || identity.emailVerified) return;

  const profileSnapshot = await db.collection('users').doc(uid).get();
  const profile = (profileSnapshot.data() || {}) as Record<string, unknown>;
  if (legacyEmailProofMatches(profile, identity.email)) return;

  throw new functions.https.HttpsError(
    'permission-denied',
    'Verify your phone number or your email address before writing to the StayServe support team.',
  );
}

/**
 * The live administrators of the platform.
 *
 * Every administrator may answer every support channel, so a new support
 * message notifies all of them. The list is read from the live profiles and
 * never from a client claim.
 */
export async function liveAdminUids(): Promise<string[]> {
  const snapshot = await db
    .collection('users')
    .where('role', '==', 'admin')
    .limit(100)
    .get();

  return snapshot.docs
    .filter((document) =>
      canActAsAdmin({
        exists: document.exists,
        registrationCompleted: document.get('registrationCompleted'),
        isActive: document.get('isActive'),
        role: document.get('role'),
      }),
    )
    .map((document) => document.id);
}
