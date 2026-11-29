// Proves that StayServe does not depend on Firebase Dynamic Links.
//
// Firebase shut the Dynamic Links service down on 25 August 2025. Three
// Authentication features were affected by the shutdown:
//
//   1. the email-link sign-in of a mobile app (the passwordless mail with
//      the "Continue" link),
//   2. the OAuth flow of an Android app which uses an old version of the
//      Authentication SDK,
//   3. the OAuth support of a Cordova web app.
//
// StayServe uses none of them:
//
//   - the app signs in with an email and a **password**; the mail with a
//     code comes from the own Cloud Functions and carries no link at all,
//   - the Android app uses the Firebase Android SDK 23.1.0, which replaced
//     the dynamic-link OAuth flow with `startActivityForSignInWithProvider`,
//   - the app is a Flutter app and has no Cordova part.
//
// This script checks the three things which could still break:
//
//   1. the sources of the app and of the server do not use a dynamic link,
//   2. the project has no passwordless email-link provider and no account
//      which signed in with an email link,
//   3. the password-reset link of the project is a hosted action handler and
//      not a `page.link` URL, and that handler answers.
//
// Usage:
//   node tools/check_dynamic_links.mjs
//   node tools/check_dynamic_links.mjs --project my-project
//
// The script only reads. It creates one disposable probe account, asks for
// its password-reset link and deletes the account again.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);

const args = process.argv.slice(2);
let PROJECT_ID = process.env.FIREBASE_PROJECT_ID || 'myfirstapp-fa30f52b';
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--project') PROJECT_ID = String(args[++i] || '').trim();
  else if (args[i] === '--help' || args[i] === '-h') {
    console.log(
      'Usage:\n' +
        '  node tools/check_dynamic_links.mjs [--project <id>]',
    );
    process.exit(0);
  }
}

const REPOSITORY = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const SCOPE = 'https://www.googleapis.com/auth/cloud-platform';

let failures = 0;

function check(label, ok, detail = '') {
  console.log(
    (ok ? '  OK   ' : '  FAIL ') + label + (detail ? ' — ' + detail : ''),
  );
  if (!ok) failures++;
}

// ---------------------------------------------------------------------------
// The access token of the Firebase CLI.
// ---------------------------------------------------------------------------
function cliCredentials() {
  const api = require('firebase-tools/lib/api.js');
  return { clientId: api.clientId(), clientSecret: api.clientSecret() };
}

async function accessToken() {
  const { clientId, clientSecret } = cliCredentials();
  const store = JSON.parse(
    fs.readFileSync(
      path.join(os.homedir(), '.config', 'configstore', 'firebase-tools.json'),
      'utf8',
    ),
  );
  const refreshToken = store?.tokens?.refresh_token;
  if (!refreshToken) {
    throw new Error(
      'The Firebase CLI has no refresh token. Run `firebase login` first.',
    );
  }
  const response = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'refresh_token',
      refresh_token: refreshToken,
      client_id: clientId,
      client_secret: clientSecret,
      scope: SCOPE,
    }),
  });
  const body = await response.json();
  if (!response.ok || !body.access_token) {
    throw new Error(
      'Could not refresh the Firebase CLI token: ' +
        (body.error || response.status),
    );
  }
  return body.access_token;
}

async function api(url, options = {}) {
  const response = await fetch(url, options);
  const text = await response.text();
  let body = null;
  try {
    body = text ? JSON.parse(text) : null;
  } catch {
    body = { raw: text.slice(0, 200) };
  }
  return { status: response.status, body };
}

// ---------------------------------------------------------------------------
// 1. The sources.
// ---------------------------------------------------------------------------
function walk(directory, files = []) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue;
    const full = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      if (
        entry.name === 'build' ||
        entry.name === 'node_modules' ||
        entry.name === '.dart_tool'
      ) {
        continue;
      }
      walk(full, files);
    } else {
      files.push(full);
    }
  }
  return files;
}

const FORBIDDEN_APIS = [
  'sendSignInLinkToEmail',
  'isSignInWithEmailLink',
  'signInWithEmailLink',
  'getDynamicLink',
  'dynamicLinkParameters',
  'FirebaseDynamicLinks',
  'firebase_dynamic_links',
];

console.log('the sources of the app');
const sources = walk(REPOSITORY).filter(
  (file) =>
    /\.(dart|ts|mjs|js|kt|java|swift|xml|plist|yaml|json|gradle|kts)$/.test(
      file,
    ) &&
    !/pubspec\.lock$/.test(file) &&
    !/package-lock\.json$/.test(file),
);
// The checker itself and its test name the forbidden calls — they are the
// ones which look for them, not a use of them.
const THE_CHECKER = [
  'tools/check_dynamic_links.mjs',
  'test/dynamic_links_test.dart',
];
const hits = [];
for (const file of sources) {
  const relative = path.relative(REPOSITORY, file);
  if (THE_CHECKER.includes(relative)) continue;
  let content = '';
  try {
    content = fs.readFileSync(file, 'utf8');
  } catch {
    continue;
  }
  for (const api of FORBIDDEN_APIS) {
    if (content.includes(api)) {
      hits.push(path.relative(REPOSITORY, file) + ' uses ' + api);
    }
  }
  if (/\.page\.link\b/.test(content)) {
    hits.push(path.relative(REPOSITORY, file) + ' names a page.link host');
  }
}
check(
  'no source uses a dynamic link',
  hits.length === 0,
  hits.join('; '),
);

const pubspec = fs.readFileSync(
  path.join(REPOSITORY, 'pubspec.yaml'),
  'utf8',
);
check(
  'the package firebase_dynamic_links is not a dependency',
  !/firebase_dynamic_links\s*:/.test(pubspec),
);

const manifest = fs.readFileSync(
  path.join(REPOSITORY, 'android', 'app', 'src', 'main', 'AndroidManifest.xml'),
  'utf8',
);
check(
  'the Android manifest has no dynamic-link host',
  !/page\.link|firebaseapp\.com/.test(manifest),
);

const infoPlist = fs.readFileSync(
  path.join(REPOSITORY, 'ios', 'Runner', 'Info.plist'),
  'utf8',
);
check(
  'the iOS project has no dynamic-link host',
  !/page\.link/.test(infoPlist),
);

// The Android app uses the Firebase Android SDK 23.1.0, which replaced the
// dynamic-link OAuth flow.
const gradle = fs.readFileSync(
  path.join(REPOSITORY, 'android', 'app', 'build.gradle.kts'),
  'utf8',
);
const authVersion = (gradle.match(/firebase-auth:([0-9.]+)/) || [])[1];

/**
 * Compares two versions such as "23.1.0" and "23.2".
 *
 * A plain number comparison would read "23.10" as smaller than "23.2", so
 * the parts are compared one by one.
 */
function atLeast(version, wanted) {
  const parts = String(version).split('.').map((part) => Number(part) || 0);
  const target = String(wanted).split('.').map((part) => Number(part) || 0);
  for (let i = 0; i < Math.max(parts.length, target.length); i++) {
    const left = parts[i] || 0;
    const right = target[i] || 0;
    if (left !== right) return left > right;
  }
  return true;
}

check(
  'the Android app uses the Firebase Authentication SDK 23.1.0 or newer',
  !!authVersion && atLeast(authVersion, '23.1.0'),
  'the version is ' + (authVersion || '(not pinned)'),
);

// ---------------------------------------------------------------------------
// 2. The project.
// ---------------------------------------------------------------------------
console.log('\nthe project ' + PROJECT_ID);
const token = await accessToken();
const admin = {
  Authorization: 'Bearer ' + token,
  'Content-Type': 'application/json',
};

const config = await api(
  'https://identitytoolkit.googleapis.com/v2/projects/' +
    PROJECT_ID +
    '/config',
  { headers: admin },
);
check('the configuration could be read', config.status === 200);
const email = config.body?.signIn?.email || {};
check(
  'the email provider asks for a password',
  email.enabled === true && email.passwordRequired === true,
  'passwordRequired=' + email.passwordRequired,
);
const emailLink = config.body?.signIn?.emailLink;
check(
  'the passwordless email-link provider is not enabled',
  !emailLink || emailLink.enabled !== true,
);
const mobileLinks = config.body?.mobileLinksConfig || {};
const mobileDomain = String(mobileLinks.domain || '');
check(
  'the email-action domain is not a dynamic-link domain',
  !/page\.link/.test(mobileDomain),
  mobileDomain ? 'the domain is ' + mobileDomain : 'no domain is set',
);

const accounts = await api(
  'https://identitytoolkit.googleapis.com/v1/projects/' +
    PROJECT_ID +
    '/accounts:query',
  {
    method: 'POST',
    headers: admin,
    body: JSON.stringify({ returnUserInfo: true, maxResults: 200 }),
  },
);
const users = accounts.body?.userInfo || [];
const withLink = users.filter((user) =>
  (user.providerUserInfo || []).some((provider) =>
    /link/i.test(String(provider.providerId || '')),
  ),
);
check(
  'no account signed in with an email link',
  withLink.length === 0,
  users.length + ' accounts, ' + withLink.length + ' of them with a link',
);

// ---------------------------------------------------------------------------
// 3. The password-reset link.
// ---------------------------------------------------------------------------
console.log('\nthe password-reset link');
const probeEmail =
  'dynamic.links.probe.' + Date.now() + '@example.test';
const created = await api(
  'https://identitytoolkit.googleapis.com/v1/projects/' +
    PROJECT_ID +
    '/accounts',
  {
    method: 'POST',
    headers: admin,
    body: JSON.stringify({
      email: probeEmail,
      password: 'StayServeProbe123',
    }),
  },
);
const probeUid = String(created.body?.localId || '');
try {
  const reset = await api(
    'https://identitytoolkit.googleapis.com/v1/projects/' +
      PROJECT_ID +
      '/accounts:sendOobCode',
    {
      method: 'POST',
      headers: admin,
      body: JSON.stringify({
        requestType: 'PASSWORD_RESET',
        email: probeEmail,
        returnOobLink: true,
      }),
    },
  );
  const link = String(reset.body?.oobLink || '');
  check('the reset link could be created', reset.status === 200 && !!link);
  check(
    'the reset link is not a dynamic link',
    !!link && !/page\.link|dynamiclink/i.test(link),
    link ? new URL(link).host : '(no link)',
  );
  if (link) {
    const handler = await fetch(link, { redirect: 'manual' });
    check(
      'the action handler of the link answers',
      handler.status === 200,
      'HTTP ' + handler.status,
    );
  }
} finally {
  if (probeUid) {
    await api(
      'https://identitytoolkit.googleapis.com/v1/projects/' +
        PROJECT_ID +
        '/accounts:delete',
      { method: 'POST', headers: admin, body: JSON.stringify({ localId: probeUid }) },
    );
    console.log('  the probe account was deleted again');
  }
}

console.log(
  '\n' +
    (failures === 0
      ? 'StayServe does not depend on Firebase Dynamic Links.'
      : failures + ' check(s) failed.'),
);
process.exit(failures === 0 ? 0 : 1);
