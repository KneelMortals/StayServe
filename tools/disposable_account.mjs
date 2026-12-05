// The disposable account of a device run.
//
// The walkthrough on the simulator or on the emulator signs in with a real
// account, so it needs one. This script creates it before the run and deletes
// it afterwards — nothing of the test stays in the production project.
//
//   node tools/disposable_account.mjs create --email a@b.c --password …
//   node tools/disposable_account.mjs role   --email a@b.c --role owner
//   node tools/disposable_account.mjs delete --email a@b.c
//
// The creation uses the public sign-up endpoint of the project (with the API
// key of the Android app), everything else the admin endpoint of the
// Identity Toolkit.
//
// ## The verified phone
//
// A student and an owner may not use the service without a verified phone
// number, and the server accepts only a **proof** of it: a session which the
// phone provider itself issued. A number which an administrator invents is
// not a proof — the server rejects it.
//
// The project carries test phone numbers (see DEPLOYMENT.md, section 4.1),
// so the challenge can be completed without a SIM: the code of a test number
// is accepted by Firebase directly. The script therefore
//
//   1. signs the new account in with its password,
//   2. requests the verification code of the test number,
//   3. signs in with the number and the code, which **links** the phone
//      provider to the account and returns a phone-backed token,
//   4. hands that token to the server (syncAuthProfile), which records the
//      proof and publishes the signed claims.
//
// The account is then exactly as verified as a real one — and it is deleted
// together with its proof afterwards.
//
// The access token of the Firebase CLI is only valid for an hour. When it has
// expired the script refreshes it itself with the refresh token of the CLI
// and writes the fresh one back into the store — otherwise a broken network
// (no name resolution) would block the cleanup of the test account.
import fs from 'fs';
import os from 'os';
import path from 'path';
import { createHash } from 'crypto';
import { execFileSync } from 'child_process';

const PROJECT = 'myfirstapp-fa30f52b';
const IDENTITY = 'https://identitytoolkit.googleapis.com/v1';
const FIRESTORE = `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;
const FUNCTIONS = `https://us-central1-${PROJECT}.cloudfunctions.net`;

// The test numbers of the project — see DEPLOYMENT.md, section 4.1. The
// code of a test number is accepted by Firebase without a real SMS.
const TEST_PHONE_NUMBERS = [
  '+16505550100',
  '+16505550101',
  '+16505550102',
  '+16505550103',
  '+16505550104',
];
const TEST_PHONE_CODE = '123456';

// The OAuth client of the Firebase CLI — it is public and it is the same one
// in every installation of the CLI.
const CLIENT_ID =
  '563584335869-fgrhgmd47bqnekij5i8b5pr03ho849e6.apps.googleusercontent.com';
const CLIENT_SECRET = 'j9iVZfS8kkCEFUPaAeJV0sAi';

const storePath = path.join(
  os.homedir(),
  '.config/configstore/firebase-tools.json',
);

function store() {
  return JSON.parse(fs.readFileSync(storePath, 'utf8'));
}

function writeStore(value) {
  fs.writeFileSync(storePath, JSON.stringify(value, null, 2));
}

async function json(url, options = {}) {
  const response = await fetch(url, options);
  const text = await response.text();
  try {
    return { status: response.status, body: JSON.parse(text) };
  } catch {
    return { status: response.status, body: text };
  }
}

function authHeaders(token) {
  return { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
}

/// The path of a document **relative** to the root of the database.
///
/// The REST API answers with the full name of a document
/// ("projects/…/databases/(default)/documents/…/…"), and that name cannot
/// be appended to the address of the database — the request fails with
/// "400 Bad Request" and the document stays. The relative path is the part
/// after "/documents/".
function relativePath(fullName) {
  const marker = '/documents/';
  const name = String(fullName || '');
  const index = name.indexOf(marker);
  return index === -1 ? name : name.slice(index + marker.length);
}

/// The access token of the Firebase CLI — refreshed when it is old.
async function accessToken() {
  const current = store();
  const tokens = current.tokens || {};
  const expiresAt = Number(tokens.expires_at || 0);

  if (tokens.access_token && expiresAt > Date.now() + 60_000) {
    return tokens.access_token;
  }

  if (tokens.refresh_token) {
    const body = new URLSearchParams({
      client_id: CLIENT_ID,
      client_secret: CLIENT_SECRET,
      refresh_token: tokens.refresh_token,
      grant_type: 'refresh_token',
      scope: (current.loginScopes || [
        'https://www.googleapis.com/auth/cloud-platform',
      ]).join(' '),
    });

    const refreshed = await json(
      'https://www.googleapis.com/oauth2/v3/token',
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: body.toString(),
      },
    );

    if (refreshed.status === 200 && refreshed.body.access_token) {
      const next = {
        ...tokens,
        access_token: refreshed.body.access_token,
        refresh_token: refreshed.body.refresh_token || tokens.refresh_token,
        expires_at: Date.now() + Number(refreshed.body.expires_in || 3600) * 1000,
        scope: refreshed.body.scope || tokens.scope,
        token_type: refreshed.body.token_type || 'Bearer',
      };
      writeStore({ ...current, tokens: next });
      return next.access_token;
    }
  }

  // The last way out: the CLI refreshes the token itself.
  try {
    execFileSync('firebase', ['projects:list', '--project', PROJECT], {
      stdio: 'ignore',
      timeout: 120000,
    });
  } catch {
    // The CLI may not be able to reach the network.
  }
  const token = store().tokens?.access_token;
  if (!token) {
    throw new Error(
      'No Firebase access token — run "firebase login" on this machine.',
    );
  }
  return token;
}

function apiKey() {
  const file = path.join(process.cwd(), 'android/app/google-services.json');
  const json = JSON.parse(fs.readFileSync(file, 'utf8'));
  const key = json?.client?.[0]?.api_key?.[0]?.current_key;
  if (!key) throw new Error('No API key found in ' + file);
  return key;
}

async function findUid(token, email) {
  const query = await json(
    `${IDENTITY}/projects/${PROJECT}/accounts:query`,
    {
      method: 'POST',
      headers: authHeaders(token),
      body: JSON.stringify({ returnUserInfo: true, maxResults: 1000 }),
    },
  );
  if (query.status !== 200) {
    throw new Error(
      `accounts:query failed (HTTP ${query.status}): ` +
        JSON.stringify(query.body).slice(0, 300),
    );
  }
  const users = query.body?.userInfo || [];
  const match = users.find(
    (user) => (user.email || '').toLowerCase() === email.toLowerCase(),
  );
  return match ? match.localId : '';
}

/// Completes the phone challenge of a test number and links the number.
///
/// The account signs in with its password first; the phone session is then
/// **linked** to it. The token which comes back is a phone-backed one — the
/// proof which the server accepts.
async function linkTestPhone(email, password, phoneNumber) {
  const key = apiKey();

  const signIn = await json(
    `${IDENTITY}/accounts:signInWithPassword?key=${key}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    },
  );
  if (signIn.status !== 200 || !signIn.body?.idToken) {
    throw new Error(
      `The account could not sign in (HTTP ${signIn.status}): ` +
        JSON.stringify(signIn.body).slice(0, 300),
    );
  }

  const sent = await json(
    `${IDENTITY}/accounts:sendVerificationCode?key=${key}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ phoneNumber }),
    },
  );
  if (sent.status !== 200 || !sent.body?.sessionInfo) {
    throw new Error(
      `The verification code of the test number could not be requested ` +
        `(HTTP ${sent.status}): ` +
        JSON.stringify(sent.body).slice(0, 300),
    );
  }

  const linked = await json(
    `${IDENTITY}/accounts:signInWithPhoneNumber?key=${key}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sessionInfo: sent.body.sessionInfo,
        code: TEST_PHONE_CODE,
        idToken: signIn.body.idToken,
      }),
    },
  );
  if (linked.status !== 200 || !linked.body?.idToken) {
    throw new Error(
      `The phone number could not be linked (HTTP ${linked.status}): ` +
        JSON.stringify(linked.body).slice(0, 300),
    );
  }

  const claims = JSON.parse(
    Buffer.from(linked.body.idToken.split('.')[1], 'base64url').toString(),
  );
  if (String(claims?.firebase?.sign_in_provider || '') !== 'phone') {
    throw new Error(
      'The linked session is not a phone session — the server would not ' +
        'accept it as a verified phone.',
    );
  }

  return linked.body.idToken;
}

/// Hands the phone-backed token to the server.
///
/// The server records the proof of the phone number in its own document and
/// publishes the signed claims — the very same way it does for a real user.
async function recordThePhoneProof(idToken) {
  const response = await json(`${FUNCTIONS}/syncAuthProfile`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${idToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ data: {} }),
  });
  if (response.status !== 200) {
    throw new Error(
      `The server did not accept the phone number (HTTP ${response.status}): ` +
        JSON.stringify(response.body).slice(0, 300),
    );
  }
  if (response.body?.result?.phoneVerified !== true) {
    throw new Error(
      'The server did not accept the phone number as verified. ' +
        'The account has to complete the SMS challenge first.',
    );
  }
}

async function setRole(token, uid, role) {
  const claims = await json(
    `${IDENTITY}/projects/${PROJECT}/accounts:update`,
    {
      method: 'POST',
      headers: authHeaders(token),
      body: JSON.stringify({
        localId: uid,
        // The address of the disposable account is confirmed by the admin
        // channel — the server does the same after the e-mail challenge.
        // The profile then shows the state of a real account.
        emailVerified: true,
        customAttributes: JSON.stringify({
          role,
          admin: role === 'admin',
        }),
      }),
    },
  );
  if (claims.status !== 200) {
    throw new Error(
      `Could not set the custom claims (HTTP ${claims.status}): ` +
        JSON.stringify(claims.body).slice(0, 300),
    );
  }

  const ref = `users/${uid}`;
  const current = await json(`${FIRESTORE}/${ref}`, {
    headers: authHeaders(token),
  });
  const fields = current.status === 200 ? current.body.fields || {} : {};

  const patch = {
    fields: {
      ...fields,
      uid: { stringValue: uid },
      role: { stringValue: role },
      roleClaimed: { booleanValue: true },
      registrationCompleted: { booleanValue: true },
      savedRooms: { arrayValue: { values: [] } },
      updatedAt: { timestampValue: new Date().toISOString() },
    },
  };
  if (!fields.email) patch.fields.email = { stringValue: '' };
  if (!fields.name) patch.fields.name = { stringValue: '' };
  if (!fields.createdAt) {
    patch.fields.createdAt = { timestampValue: new Date().toISOString() };
  }
  if (fields.isActive === undefined) patch.fields.isActive = { booleanValue: true };

  const profile = await json(`${FIRESTORE}/${ref}`, {
    method: 'PATCH',
    headers: authHeaders(token),
    body: JSON.stringify(patch),
  });
  if (profile.status !== 200) {
    throw new Error(
      `Could not write the profile (HTTP ${profile.status}): ` +
        JSON.stringify(profile.body).slice(0, 300),
    );
  }
}

/// Deletes a document and complains when it does not work.
///
/// A silent failure leaves the data of the test in the production project —
/// the whole point of the cleanup is that nothing stays behind.
async function deleteDocument(token, documentPath) {
  const response = await json(`${FIRESTORE}/${documentPath}`, {
    method: 'DELETE',
    headers: authHeaders(token),
  });
  if (response.status !== 200 && response.status !== 404) {
    console.error(
      `The document ${documentPath} could not be deleted ` +
        `(HTTP ${response.status}).`,
    );
  }
}

/// Removes the data of the account from Firestore.
///
/// The walkthrough leaves a profile, a support thread with one message and a
/// few notifications behind. They are removed here, so the production
/// project stays exactly as it was before the run.
async function cleanUpData(token, uid) {
  const supportId =
    'SUPPORT-' +
    createHash('sha256')
      .update(`support:${uid.trim()}`)
      .digest('hex')
      .slice(0, 40);

  // The messages of the support thread.
  const messages = await json(
    `${FIRESTORE}/conversations/${supportId}/messages?pageSize=100`,
    { headers: authHeaders(token) },
  );
  for (const document of messages.body?.documents || []) {
    const name = relativePath(document.name);
    if (name) {
      await deleteDocument(token, name);
    }
  }

  // The notifications of the user.
  const notifications = await json(
    `${FIRESTORE}/notifications?filter=userId%3D%22${uid}%22&pageSize=100`,
    { headers: authHeaders(token) },
  );
  for (const document of notifications.body?.documents || []) {
    const name = relativePath(document.name);
    if (name) {
      await deleteDocument(token, name);
    }
  }

  // The notifications which the server created for the **administrators**
  // when the message of the support thread was written.
  //
  // They belong to the real administrators of the platform, not to the
  // disposable account — the filter by the user id does not find them. They
  // carry the id of the thread, so they are found with a query on the nested
  // field `data.conversationId`.
  const adminNotifications = await json(
    `${FIRESTORE}:runQuery`,
    {
      method: 'POST',
      headers: authHeaders(token),
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: 'notifications' }],
          where: {
            fieldFilter: {
              field: { fieldPath: 'data.conversationId' },
              op: 'EQUAL',
              value: { stringValue: supportId },
            },
          },
        },
      }),
    },
  );
  for (const row of adminNotifications.body || []) {
    const name = relativePath(row.document?.name);
    if (name) {
      await deleteDocument(token, name);
    }
  }

  // The thread itself, the server-only record of it, the profile and the
  // server-only proof of the phone number.
  for (const document of [
    `conversations/${supportId}`,
    `adminSupportConversationOperations/${supportId}`,
    `phoneVerificationProofs/${uid}`,
    `users/${uid}`,
  ]) {
    await deleteDocument(token, document);
  }
}

// ---------------------------------------------------------------------------
// The commands
// ---------------------------------------------------------------------------
const args = process.argv.slice(2);
const command = args[0] || '';
const options = {};
for (let i = 1; i < args.length; i++) {
  if (args[i].startsWith('--')) options[args[i].slice(2)] = args[++i] || '';
}

if (!options.email) {
  console.error('The e-mail address is missing (--email).');
  process.exit(1);
}

if (command === 'create') {
  const password = options.password || '';
  if (password.length < 6) {
    console.error('The password needs at least six characters.');
    process.exit(1);
  }
  const role = options.role || 'student';
  const result = await json(`${IDENTITY}/accounts:signUp?key=${apiKey()}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      email: options.email,
      password,
      returnSecureToken: true,
    }),
  });
  if (result.status !== 200) {
    console.error(
      `The account could not be created (HTTP ${result.status}): ` +
        JSON.stringify(result.body).slice(0, 300),
    );
    process.exit(1);
  }
  const uid = result.body.localId;

  // The role and the registration state are server-owned facts. They are
  // prepared through the admin channel, exactly like the server does it.
  const token = await accessToken();
  await setRole(token, uid, role);

  // A student and an owner need a **verified** phone number. The server
  // accepts only a phone-backed session as the proof of it, so the test
  // number has to complete its challenge.
  if (role === 'student' || role === 'owner') {
    const phoneNumber =
      options.phone ||
      TEST_PHONE_NUMBERS[Math.floor(Math.random() * TEST_PHONE_NUMBERS.length)];
    try {
      const phoneToken = await linkTestPhone(
        options.email,
        password,
        phoneNumber,
      );
      await recordThePhoneProof(phoneToken);
    } catch (error) {
      console.error(
        'The verified phone could not be prepared: ' +
          String(error && error.message ? error.message : error),
      );
      process.exit(1);
    }
  }

  console.log(options.email);
  console.log(uid);
  process.exit(0);
}

if (command === 'role') {
  const role = options.role || 'student';
  const token = await accessToken();
  const uid = await findUid(token, options.email);
  if (!uid) {
    console.error('No account with the e-mail address "' + options.email + '".');
    process.exit(1);
  }
  await setRole(token, uid, role);
  console.log('The role of ' + options.email + ' is now "' + role + '".');
  process.exit(0);
}

if (command === 'delete') {
  const token = await accessToken();
  const uid = await findUid(token, options.email);
  if (!uid) {
    console.log('The account is already gone.');
    process.exit(0);
  }

  // The data of the account is removed first — the Auth account may only be
  // deleted while the profile is still there.
  await cleanUpData(token, uid);

  const deleted = await json(
    `${IDENTITY}/projects/${PROJECT}/accounts:delete`,
    {
      method: 'POST',
      headers: authHeaders(token),
      body: JSON.stringify({ localId: uid }),
    },
  );
  if (deleted.status !== 200) {
    console.error(
      `The account could not be deleted (HTTP ${deleted.status}): ` +
        JSON.stringify(deleted.body).slice(0, 300),
    );
    process.exit(1);
  }
  console.log('The account ' + options.email + ' was deleted.');
  process.exit(0);
}

console.error(
  'Usage: node tools/disposable_account.mjs create|role|delete --email …\n' +
    '  create --email … --password … [--role student|owner|admin] ' +
    '[--phone +16505550100]',
);
process.exit(1);
