/**
 * The tenant-facing support channel.
 *
 * A student or a room owner writes to the StayServe support team from the
 * "Help & Support" screen. The message is stored in the ordinary
 * conversation collection as an administrator-support channel, so the same
 * thread is used by every administrator of the platform: one thread per
 * account, readable by every live administrator.
 *
 * The whole operation is server-owned. The client supplies the text and
 * nothing else — not the conversation id, not the sender, not the receiver
 * and not the preview.
 */

import * as functions from 'firebase-functions/v1';
import * as firestore from 'firebase-admin/firestore';
import * as crypto from 'crypto';

import { callableHttps } from './appCheck';
import { assertLiveSupportContact, liveAdminUids } from './supportContact';
import { notifyAll } from './notifications';
import { profileDisplayName, safeDisplayText } from './interactions';
import {
  ADMIN_SUPPORT_CONVERSATION_OPERATIONS,
  ADMIN_SUPPORT_CONVERSATION_TYPE,
  ADMIN_SUPPORT_IDENTITY,
  supportConversationId,
  supportOperationMatchesConversation,
} from './adminSupport';

// Creates the default Firebase app before this module opens Firestore —
// see the comment in `./firebase.ts`.
import './firebase';

const db = firestore.getFirestore();

/** The longest support message the server accepts. */
export const MAX_SUPPORT_MESSAGE_LENGTH = 1000;

/** The longest subject of a support message. */
export const MAX_SUPPORT_SUBJECT_LENGTH = 120;

/**
 * Whether a profile is a live student or room owner.
 */
function isLiveTenant(snapshot: firestore.DocumentSnapshot): boolean {
  if (!snapshot.exists) return false;
  if (snapshot.get('registrationCompleted') !== true) return false;
  if (snapshot.get('isActive') !== true) return false;
  const role = String(snapshot.get('role') || '').trim().toLowerCase();
  return role === 'student' || role === 'owner';
}

/**
 * Starts (or continues) the support thread of the calling account.
 *
 * The client may name an existing thread of the account — the account
 * continues the conversation it already started. Every other case uses the
 * deterministic thread of the account, so a second administrator answers in
 * the same thread instead of opening a second one.
 */
export const startSupportConversation = callableHttps.onCall(
  async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError(
        'unauthenticated',
        'Please sign in before writing to the StayServe support team.',
      );
    }

    const uid = context.auth.uid;
    const content = String(data?.content || '').trim();
    const subject = String(data?.subject || '').trim();
    const requestedConversationId = String(data?.conversationId || '').trim();
    const clientRequestId = String(data?.requestId || '').trim();

    if (!content) {
      throw new functions.https.HttpsError('invalid-argument', 'Enter a message');
    }
    if (content.length > MAX_SUPPORT_MESSAGE_LENGTH) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        `A message can be at most ${MAX_SUPPORT_MESSAGE_LENGTH} characters long`,
      );
    }
    if (subject.length > MAX_SUPPORT_SUBJECT_LENGTH) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        `The subject can be at most ${MAX_SUPPORT_SUBJECT_LENGTH} characters long`,
      );
    }
    if (!clientRequestId || clientRequestId.length > 128) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        'Invalid message request id',
      );
    }

    // The support team has to be able to answer. Every tenant needs one
    // verified contact, and the live Firebase Auth record is authoritative.
    await assertLiveSupportContact(uid);

    const defaultConversationId = supportConversationId(uid);

    // An existing thread of the account is continued; every other case uses
    // the deterministic thread of the account.
    let conversationId = defaultConversationId;
    if (requestedConversationId && requestedConversationId !== defaultConversationId) {
      const requestedSnapshot = await db
        .collection('conversations')
        .doc(requestedConversationId)
        .get();
      if (requestedSnapshot.exists) {
        const requestedData = requestedSnapshot.data() as Record<string, any>;
        const requestedOperation = await db
          .collection(ADMIN_SUPPORT_CONVERSATION_OPERATIONS)
          .doc(requestedConversationId)
          .get();
        const operation = requestedOperation.exists
          ? (requestedOperation.data() as Record<string, any>)
          : null;
        const isOwnSupportThread =
          supportOperationMatchesConversation({
            conversationId: requestedConversationId,
            conversation: requestedData,
            operation,
          }) &&
          String(operation?.targetUid || '').trim() === uid;
        if (isOwnSupportThread) {
          conversationId = requestedConversationId;
        }
      }
    }

    const conversationRef = db.collection('conversations').doc(conversationId);
    const operationRef = db
      .collection(ADMIN_SUPPORT_CONVERSATION_OPERATIONS)
      .doc(conversationId);
    const messageId = `MSG-${crypto
      .createHash('sha256')
      .update(`${uid}:${conversationId}:${clientRequestId}`)
      .digest('hex')
      .slice(0, 48)}`;
    const messageRef = conversationRef.collection('messages').doc(messageId);

    const result = await db.runTransaction(async (transaction) => {
      const [conversationSnapshot, operationSnapshot, messageSnapshot, targetSnapshot] =
        await Promise.all([
          transaction.get(conversationRef),
          transaction.get(operationRef),
          transaction.get(messageRef),
          transaction.get(db.collection('users').doc(uid)),
        ]);

      if (!isLiveTenant(targetSnapshot)) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'This account is not available for the support team.',
        );
      }

      const targetName =
        profileDisplayName(targetSnapshot) ||
        safeDisplayText(targetSnapshot.get('email'), 80).split('@')[0] ||
        uid;
      const participants = [ADMIN_SUPPORT_IDENTITY, uid].sort();

      // The retry of an unchanged request must not create a second message.
      if (messageSnapshot.exists) {
        const existingMessage = messageSnapshot.data() as Record<string, any>;
        if (
          String(existingMessage.senderId || '') !== uid ||
          String(existingMessage.receiverId || '') !== ADMIN_SUPPORT_IDENTITY ||
          String(existingMessage.content || '') !== content
        ) {
          throw new functions.https.HttpsError(
            'already-exists',
            'That request id was already used for a different message.',
          );
        }
        return {
          success: true,
          conversationId,
          messageId,
          subject,
          adminIdentity: ADMIN_SUPPORT_IDENTITY,
          alreadySent: true,
        };
      }

      const unread: Record<string, number> = {};
      const storedUnread = conversationSnapshot.get('unreadCount');
      if (
        storedUnread &&
        typeof storedUnread === 'object' &&
        !Array.isArray(storedUnread)
      ) {
        for (const [participant, value] of Object.entries(
          storedUnread as Record<string, unknown>,
        )) {
          if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) {
            continue;
          }
          unread[participant] = Math.floor(value);
        }
      }
      unread[ADMIN_SUPPORT_IDENTITY] = (unread[ADMIN_SUPPORT_IDENTITY] ?? 0) + 1;

      const conversation: Record<string, unknown> = {
        conversationId,
        participantIds: participants,
        participantNames: {
          [ADMIN_SUPPORT_IDENTITY]: 'StayServe Admin',
          [uid]: targetName,
        },
        conversationType: ADMIN_SUPPORT_CONVERSATION_TYPE,
        adminId: ADMIN_SUPPORT_IDENTITY,
        adminVerified: true,
        createdByServer: true,
        roomId: '',
        roomTitle: 'StayServe Support',
        lastMessage: content,
        lastMessageAt: firestore.FieldValue.serverTimestamp(),
        createdAt: conversationSnapshot.exists
          ? conversationSnapshot.get('createdAt')
          : firestore.FieldValue.serverTimestamp(),
        updatedAt: firestore.FieldValue.serverTimestamp(),
        unreadCount: unread,
      };
      if (!conversationSnapshot.exists && subject) {
        conversation.subject = subject;
      }

      if (conversationSnapshot.exists) {
        transaction.update(conversationRef, conversation);
      } else {
        transaction.set(conversationRef, conversation);
      }

      // The durable mapping. The administrator uid is empty until an
      // administrator answers the thread; it names the administrator who
      // answered last and is never used to decide who may read the thread.
      transaction.set(
        operationRef,
        {
          operationId: conversationId,
          conversationId,
          adminUid: '',
          adminIdentity: ADMIN_SUPPORT_IDENTITY,
          targetUid: uid,
          sourceType: 'adminSupportConversation',
          createdAt: operationSnapshot.exists
            ? operationSnapshot.get('createdAt')
            : firestore.FieldValue.serverTimestamp(),
          updatedAt: firestore.FieldValue.serverTimestamp(),
        },
        { merge: true },
      );

      transaction.set(messageRef, {
        messageId,
        conversationId,
        senderId: uid,
        receiverId: ADMIN_SUPPORT_IDENTITY,
        content,
        type: 'text',
        senderType: 'user',
        createdAt: firestore.FieldValue.serverTimestamp(),
        readAt: null,
        roomId: '',
        imageUrl: null,
      });

      return {
        success: true,
        conversationId,
        messageId,
        subject,
        adminIdentity: ADMIN_SUPPORT_IDENTITY,
        alreadySent: false,
      };
    });

    // Every administrator of the platform answers in this thread, so every
    // administrator is told about the new message. A failed notification must
    // never lose the stored message.
    if (!result.alreadySent) {
      try {
        const adminUids = await liveAdminUids();
        await notifyAll(
          adminUids,
          'StayServe Support',
          result.subject
            ? `${result.subject}: ${content.slice(0, 120)}`
            : content.slice(0, 120),
          'newMessage',
          {
            conversationId: result.conversationId,
            messageId: result.messageId,
          },
        );
      } catch (error) {
        console.error('Could not deliver the support notification:', error);
      }
    }

    return result;
  },
);
