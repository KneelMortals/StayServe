// The OAuth token of the Firebase CLI.
//
// The access token of the CLI expires after an hour. A tool which uses it
// has to refresh it — otherwise the API answers with "401" and the tool
// sees an **empty** database instead of the real content. That is not a
// cosmetic problem: the baseline of the production data is read with these
// tools, and an expired token looks exactly like a deleted database.
//
// The refresh uses the refresh token of the CLI with the public OAuth
// client of the CLI — the same one every installation uses.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

// The OAuth client of the Firebase CLI — it is public and it is the same
// one in every installation of the CLI.
export const clientId =
  '563584335869-fgrhgmd47bqnekij5i8b5pr03ho849e6.apps.googleusercontent.com';
export const clientSecret = 'j9iVZfS8kkCEFUPaAeJV0sAi';

// The project of StayServe.
export const project = 'myfirstapp-fa30f52b';

// The place where the CLI keeps its tokens.
export const defaultStorePath = path.join(
  os.homedir(),
  '.config/configstore/firebase-tools.json',
);

/// Reads the store of the CLI.
export function readStore(storePath = defaultStorePath) {
  return JSON.parse(fs.readFileSync(storePath, 'utf8'));
}

/// Writes the store of the CLI.
export function writeStore(value, storePath = defaultStorePath) {
  fs.writeFileSync(storePath, JSON.stringify(value, null, 2));
}

/// Lets the CLI refresh the token itself.
///
/// The CLI knows its own scopes, so it can get a token in cases where the
/// refresh below fails (a revoked refresh token, a changed scope). It
/// needs the network, so it can fail as well — the caller has to live
/// with that.
export function refreshWithFirebaseCli(
  cliProject = project,
  { storePath = defaultStorePath } = {},
) {
  try {
    execFileSync('firebase', ['projects:list', '--project', cliProject], {
      stdio: 'ignore',
      timeout: 120000,
    });
  } catch {
    // The CLI may not be able to reach the network.
  }

  const tokens = readStore(storePath).tokens || {};
  return tokens.access_token || null;
}

/// The access token of the CLI — refreshed when it is old.
///
/// The store path, the HTTP call and the fallback can be given, so the
/// behaviour can be tested without the network and without the store of
/// the machine.
export async function accessToken({
  storePath = defaultStorePath,
  fetchImpl = fetch,
  cliFallback = null,
} = {}) {
  const current = readStore(storePath);
  const tokens = current.tokens || {};
  const expiresAt = Number(tokens.expires_at || 0);

  if (tokens.access_token && expiresAt > Date.now() + 60_000) {
    return tokens.access_token;
  }

  if (!tokens.refresh_token) {
    throw new Error(
      'The Firebase CLI has no refresh token — run "firebase login" ' +
        'on this machine.',
    );
  }

  const body = new URLSearchParams({
    client_id: clientId,
    client_secret: clientSecret,
    refresh_token: tokens.refresh_token,
    grant_type: 'refresh_token',
    scope: (current.loginScopes || [
      'https://www.googleapis.com/auth/cloud-platform',
    ]).join(' '),
  });

  const response = await fetchImpl(
    'https://www.googleapis.com/oauth2/v3/token',
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body.toString(),
    },
  );

  const answer = await response.json().catch(() => ({}));

  if (response.status === 200 && answer.access_token) {
    const next = {
      ...tokens,
      access_token: answer.access_token,
      refresh_token: answer.refresh_token || tokens.refresh_token,
      expires_at: Date.now() + Number(answer.expires_in || 3600) * 1000,
      scope: answer.scope || tokens.scope,
      token_type: answer.token_type || 'Bearer',
    };
    writeStore({ ...current, tokens: next }, storePath);

    return next.access_token;
  }

  // The last way out: the CLI refreshes the token itself.
  if (cliFallback) {
    const token = await cliFallback();
    if (token) return token;
  }

  throw new Error(
    'The access token of the Firebase CLI could not be refreshed ' +
      `(HTTP ${response.status}) — run "firebase login --reauth" on this ` +
      'machine.',
  );
}
