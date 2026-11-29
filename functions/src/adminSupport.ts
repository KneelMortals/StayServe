/**
 * Shared identifiers for administrator support conversations.
 *
 * The recipient-readable conversation deliberately uses an opaque identity
 * instead of the administrator's Firebase Auth uid. The real party mapping is
 * kept in a server-only operation document, so it can authorize the actual
 * administrator without disclosing that uid to the tenant.
 *
 * Every administrator of the platform answers in the **same** support thread
 * of an account. The thread therefore belongs to the account which asked for
 * help, and every live administrator may read and answer it.
 */

import * as firestore from 'firebase-admin/firestore';
import * as crypto from 'crypto';

/** The conversation type of an administrator support channel. */
export const ADMIN_SUPPORT_CONVERSATION_TYPE = 'adminSupport';

/** The server-only collection which maps an opaque support channel to its parties. */
export const ADMIN_SUPPORT_CONVERSATION_OPERATIONS =
  'adminSupportConversationOperations';

/** The non-sensitive identity shown to a support-conversation recipient. */
export const ADMIN_SUPPORT_IDENTITY = 'adminIdentities/support/profile';

/**
 * The deterministic id of the support thread of one account.
 *
 * The id depends on the account which asked for help and **not** on the
 * administrator who answers. A second administrator therefore continues the
 * conversation of the first one instead of opening a second thread, and
 * every administrator sees the same thread in the inbox.
 */
export function supportConversationId(targetUid: string): string {
  const digest = crypto
    .createHash('sha256')
    .update(`support:${targetUid.trim()}`)
    .digest('hex');
  return `SUPPORT-${digest.slice(0, 40)}`;
}

/**
 * The non-sensitive identity used for administrator messages in recipient-readable
 * records.
 *
 * The argument is intentionally ignored: every administrator uses the same
 * public-facing identity, while the server-only conversation operation keeps
 * the actual administrator uid.
 */
export function adminSupportIdentityFor(_adminUid: string): string {
  return ADMIN_SUPPORT_IDENTITY;
}

/** The two distinct participant ids of a support conversation. */
export function adminSupportParticipantIds(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return Array.from(
    new Set(
      value.filter(
        (participantId): participantId is string =>
          typeof participantId === 'string' && participantId.trim().length > 0,
      ),
    ),
  );
}

/**
 * Whether the server-only operation describes the opaque support channel.
 *
 * The check is deliberately independent of the administrator who answered
 * last: every administrator of the platform may read and answer every
 * support channel. The operation only has to name the tenant and the opaque
 * support identity, and the parent has to be a server-owned support
 * conversation which contains exactly those two parties.
 */
export function supportOperationMatchesConversation(options: {
  conversationId: string;
  conversation: Record<string, any>;
  operation: Record<string, any> | null | undefined;
}): boolean {
  const { conversationId, conversation } = options;
  const operation = options.operation;
  if (!operation) return false;

  const participants = adminSupportParticipantIds(conversation.participantIds);
  const targetUid = String(operation.targetUid || '').trim();

  return (
    String(conversation.conversationType || '') ===
      ADMIN_SUPPORT_CONVERSATION_TYPE &&
    String(conversation.adminId || '').trim() === ADMIN_SUPPORT_IDENTITY &&
    conversation.adminVerified === true &&
    conversation.createdByServer === true &&
    participants.length === 2 &&
    participants.includes(ADMIN_SUPPORT_IDENTITY) &&
    participants.includes(targetUid) &&
    targetUid !== ADMIN_SUPPORT_IDENTITY &&
    String(operation.operationId || '').trim() === conversationId &&
    String(operation.conversationId || '').trim() === conversationId &&
    String(operation.sourceType || '').trim() === 'adminSupportConversation' &&
    String(operation.adminIdentity || '').trim() === ADMIN_SUPPORT_IDENTITY &&
    targetUid.length > 0
  );
}

/**
 * Replaces a raw administrator uid in legacy support messages.
 *
 * The parent conversation is migrated separately before this helper runs, so
 * a reply committed after the migration cannot reintroduce the raw uid. The
 * scan is bounded and uses batches below Firestore's write limit.
 */
export async function scrubAdministratorMessageIdentities(options: {
  db: firestore.Firestore;
  conversationRef: firestore.DocumentReference;
  adminUid: string;
  adminIdentity: string;
  pageSize?: number;
  batchSize?: number;
}): Promise<void> {
  // A thread which no administrator has answered yet has no raw uid to
  // scrub. The scan would be a no-op, so it is skipped entirely.
  if (!options.adminUid) return;

  const pageSize = Math.max(1, Math.min(options.pageSize || 300, 1000));
  const batchSize = Math.max(1, Math.min(options.batchSize || 400, 500));
  let cursor: firestore.QueryDocumentSnapshot | undefined;

  // eslint-disable-next-line no-constant-condition
  while (true) {
    let query = options.conversationRef
      .collection('messages')
      .orderBy('__name__');
    if (cursor) query = query.startAfter(cursor);

    const snapshot = await query.limit(pageSize).get();
    if (snapshot.empty) break;

    let batch = options.db.batch();
    let writes = 0;

    for (const message of snapshot.docs) {
      const data = message.data() as Record<string, any>;
      const update: Record<string, unknown> = {};

      if (String(data.senderId || '') === options.adminUid) {
        update.senderId = options.adminIdentity;
      }
      if (String(data.receiverId || '') === options.adminUid) {
        update.receiverId = options.adminIdentity;
      }
      if (String(data.adminId || '') === options.adminUid) {
        update.adminId = options.adminIdentity;
      }

      if (Object.keys(update).length === 0) continue;
      batch.update(message.ref, update);
      writes += 1;

      if (writes >= batchSize) {
        await batch.commit();
        batch = options.db.batch();
        writes = 0;
      }
    }

    if (writes > 0) await batch.commit();
    cursor = snapshot.docs[snapshot.docs.length - 1];
    if (snapshot.size < pageSize) break;
  }
}
