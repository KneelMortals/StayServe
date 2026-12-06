// The tests of the OAuth token of the Firebase CLI.
//
// The access token of the CLI expires after an hour. A tool which uses it
// has to refresh it — otherwise the API answers with "401" and the tool
// sees an **empty** database instead of the real content.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import { accessToken } from './firebase_cli_token.mjs';

/// A store of the CLI in a temporary folder.
function storeWith(tokens) {
  const folder = fs.mkdtempSync(
    path.join(os.tmpdir(), 'stayserve-cli-token-'),
  );
  const storePath = path.join(folder, 'firebase-tools.json');
  fs.writeFileSync(
    storePath,
    JSON.stringify({ tokens, loginScopes: [] }, null, 2),
  );
  return storePath;
}

test('a fresh token is used as it is', async () => {
  const storePath = storeWith({
    access_token: 'fresh-token',
    refresh_token: 'the-refresh-token',
    expires_at: Date.now() + 3_600_000,
  });

  let calls = 0;
  const token = await accessToken({
    storePath,
    fetchImpl: async () => {
      calls += 1;
      throw new Error('the network must not be used');
    },
  });

  assert.equal(token, 'fresh-token');
  assert.equal(calls, 0);
});

test('an expired token is refreshed and written back', async () => {
  const storePath = storeWith({
    access_token: 'old-token',
    refresh_token: 'the-refresh-token',
    expires_at: Date.now() - 1000,
  });

  const token = await accessToken({
    storePath,
    fetchImpl: async (url, options) => {
      assert.match(String(url), /oauth2\/v3\/token/);
      const body = new URLSearchParams(String(options.body));
      assert.equal(body.get('grant_type'), 'refresh_token');
      assert.equal(body.get('refresh_token'), 'the-refresh-token');
      return {
        status: 200,
        json: async () => ({
          access_token: 'the-new-token',
          refresh_token: 'the-new-refresh-token',
          expires_in: 3600,
        }),
      };
    },
  });

  assert.equal(token, 'the-new-token');

  const written = JSON.parse(fs.readFileSync(storePath, 'utf8'));
  assert.equal(written.tokens.access_token, 'the-new-token');
  assert.equal(written.tokens.refresh_token, 'the-new-refresh-token');
  assert.ok(written.tokens.expires_at > Date.now());
});

test('a failing refresh is an error and changes nothing', async () => {
  const storePath = storeWith({
    access_token: 'old-token',
    refresh_token: 'the-refresh-token',
    expires_at: Date.now() - 1000,
  });

  await assert.rejects(
    () =>
      accessToken({
        storePath,
        fetchImpl: async () => ({
          status: 401,
          json: async () => ({ error: 'invalid_grant' }),
        }),
      }),
    /could not be refreshed/,
  );

  const written = JSON.parse(fs.readFileSync(storePath, 'utf8'));
  assert.equal(written.tokens.access_token, 'old-token');
});

test('a failing refresh falls back to the CLI', async () => {
  const storePath = storeWith({
    access_token: 'old-token',
    refresh_token: 'the-refresh-token',
    expires_at: Date.now() - 1000,
  });

  let usedFallback = false;
  const token = await accessToken({
    storePath,
    fetchImpl: async () => ({
      status: 401,
      json: async () => ({ error: 'invalid_grant' }),
    }),
    cliFallback: async () => {
      usedFallback = true;
      return 'the-token-of-the-cli';
    },
  });

  assert.equal(token, 'the-token-of-the-cli');
  assert.equal(usedFallback, true);
});

test('a failing refresh without a fallback is an error', async () => {
  const storePath = storeWith({
    access_token: 'old-token',
    refresh_token: 'the-refresh-token',
    expires_at: Date.now() - 1000,
  });

  await assert.rejects(
    () =>
      accessToken({
        storePath,
        fetchImpl: async () => ({
          status: 401,
          json: async () => ({ error: 'invalid_grant' }),
        }),
        cliFallback: async () => null,
      }),
    /could not be refreshed/,
  );
});

test('a store without a refresh token is an error', async () => {
  const storePath = storeWith({ access_token: 'old-token' });

  await assert.rejects(
    () => accessToken({ storePath, fetchImpl: async () => ({}) }),
    /firebase login/,
  );
});
