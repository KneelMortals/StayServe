// The disposable account of the iOS simulator run.
//
// The walkthrough on the simulator signs in with a real account, so it needs
// one. This script creates it before the run and deletes it afterwards —
// nothing of the test stays in the production project.
//
//   node tools/ios_simulator_account.mjs create --email a@b.c --password …
//   node tools/ios_simulator_account.mjs role   --email a@b.c --role owner
//   node tools/ios_simulator_account.mjs delete --email a@b.c
//
// The creation uses the public sign-up endpoint of the project (with the API
// key of the Android app), everything else the admin endpoint of the
// Identity Toolkit.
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

async function setRole(token, uid, role) {
  const claims = await json(
    `${IDENTITY}/projects/${PROJECT}/accounts:update`,
    {
      method: 'POST',
      headers: authHeaders(token),
      body: JSON.stringify({
        localId: uid,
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
    const name = String(document.name || '');
    if (name) {
      await json(`${FIRESTORE}/${name}`, {
        method: 'DELETE',
        headers: authHeaders(token),
      });
    }
  }

  // The notifications of the user.
  const notifications = await json(
    `${FIRESTORE}/notifications?filter=userId%3D%22${uid}%22&pageSize=100`,
    { headers: authHeaders(token) },
  );
  for (const document of notifications.body?.documents || []) {
    const name = String(document.name || '');
    if (name) {
      await json(`${FIRESTORE}/${name}`, {
        method: 'DELETE',
        headers: authHeaders(token),
      });
    }
  }

  // The thread itself, the server-only record of it and the profile.
  for (const document of [
    `conversations/${supportId}`,
    `adminSupportConversationOperations/${supportId}`,
    `users/${uid}`,
  ]) {
    await json(`${FIRESTORE}/${document}`, {
      method: 'DELETE',
      headers: authHeaders(token),
    });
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
  console.log(options.email);
  console.log(result.body.localId);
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
  'Usage: node tools/ios_simulator_account.mjs create|role|delete --email …',
);
process.exit(1);
