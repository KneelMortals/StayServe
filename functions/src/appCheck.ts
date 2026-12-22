import * as functions from 'firebase-functions/v1';

/**
 * App Check enforcement for callable functions.
 *
 * The rollout is deliberately controlled by one environment variable:
 *
 *   APP_CHECK_ENFORCE=true
 *
 * It is **false by default**. That keeps the current production clients,
 * the emulator and the local test suite working while the Android and iOS
 * apps are registered with Firebase App Check. Once the providers and the
 * debug tokens are ready, the variable can be enabled and the functions
 * redeployed.
 *
 * The client always attempts to activate App Check. A provider failure is
 * logged and does not stop the app from opening; the server-side switch is
 * the final gate which decides whether a missing token is rejected.
 */
export function appCheckEnforcementRequested(value: unknown): boolean {
  return ['1', 'true', 'yes', 'on'].includes(
    String(value ?? '').trim().toLowerCase(),
  );
}

export const appCheckEnforcementEnabled = appCheckEnforcementRequested(
  process.env.APP_CHECK_ENFORCE,
);

/**
 * Metadata envelope attached by the StayServe client to every callable call.
 *
 * Shape: `{ __stayserve: { clientVersion, platform }, data: <callable data> }`
 *
 * The wrapper below removes the envelope before the callable's handler runs,
 * so handlers keep receiving the exact payload they always received (including
 * `null` for calls without parameters). Requests made by older app versions
 * or direct tools have no envelope and are passed through unchanged.
 */
export const CALLABLE_ENVELOPE_KEY = '__stayserve';

const CLIENT_UPDATE_REQUIRED_MESSAGE =
  'This version of StayServe is no longer supported. Please update to the ' +
  'latest version to continue.';

export type AppVersion = [number, number, number];

/** Parses a dotted version (`1.0.3`, `v1.0.3`, `1.0.3+4`). */
export function parseAppVersion(value: unknown): AppVersion | null {
  if (typeof value !== 'string') return null;
  let core = value.trim();
  if (core.startsWith('v') || core.startsWith('V')) core = core.slice(1);
  core = core.split('+')[0].split('-')[0].trim();
  if (!core) return null;

  const parts = core.split('.');
  if (parts.length > 3) return null;

  const parsed: number[] = [];
  for (const part of parts) {
    if (!/^\d+$/.test(part)) return null;
    const number = Number(part);
    if (!Number.isSafeInteger(number) || number < 0) return null;
    parsed.push(number);
  }
  while (parsed.length < 3) parsed.push(0);
  return parsed as AppVersion;
}

/** Compares two dotted versions; malformed values compare as equal (fail open). */
export function compareAppVersions(current: string, required: string): number {
  const left = parseAppVersion(current);
  const right = parseAppVersion(required);
  if (!left || !right) return 0;
  for (let i = 0; i < 3; i++) {
    if (left[i] < right[i]) return -1;
    if (left[i] > right[i]) return 1;
  }
  return 0;
}

export interface CallableRequestEnvelope {
  payload: any;
  clientVersion: string | null;
  platform: string | null;
  wrapped: boolean;
}

/** Splits the StayServe metadata envelope from the real callable payload. */
export function unwrapCallableRequest(data: any): CallableRequestEnvelope {
  if (
    data !== null &&
    typeof data === 'object' &&
    !Array.isArray(data) &&
    Object.prototype.hasOwnProperty.call(data, CALLABLE_ENVELOPE_KEY)
  ) {
    const meta = data[CALLABLE_ENVELOPE_KEY];
    if (meta !== null && typeof meta === 'object' && !Array.isArray(meta)) {
      const clientVersion =
        typeof meta.clientVersion === 'string' && meta.clientVersion.trim()
          ? meta.clientVersion.trim()
          : null;
      const platform =
        typeof meta.platform === 'string' && meta.platform.trim()
          ? meta.platform.trim().toLowerCase()
          : null;
      return {
        payload: Object.prototype.hasOwnProperty.call(data, 'data')
          ? data.data
          : null,
        clientVersion,
        platform,
        wrapped: true,
      };
    }
  }
  return {
    payload: data,
    clientVersion: null,
    platform: null,
    wrapped: false,
  };
}

export interface MinimumAppVersions {
  global: string | null;
  android: string | null;
  ios: string | null;
  web: string | null;
}

function normalizedMinimumVersion(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  if (!parseAppVersion(trimmed)) {
    console.error(
      `Ignoring invalid minimum app version ${JSON.stringify(trimmed)}; ` +
        'expected a dotted version such as 1.0.3.',
    );
    return null;
  }
  return trimmed;
}

/** Reads the optional minimum-version configuration from the environment. */
export function minimumVersionsFromEnv(
  env: NodeJS.ProcessEnv = process.env,
): MinimumAppVersions {
  return {
    global: normalizedMinimumVersion(env.MIN_APP_VERSION),
    android: normalizedMinimumVersion(env.MIN_APP_VERSION_ANDROID),
    ios: normalizedMinimumVersion(env.MIN_APP_VERSION_IOS),
    web: normalizedMinimumVersion(env.MIN_APP_VERSION_WEB),
  };
}

/**
 * The effective minimum version for a platform.
 *
 * A platform-specific value (`MIN_APP_VERSION_IOS`, ...) wins over the
 * global `MIN_APP_VERSION`. An empty configuration disables the gate.
 */
export function minimumRequiredAppVersion(
  platform: string | null,
  env: NodeJS.ProcessEnv = process.env,
): string | null {
  const versions = minimumVersionsFromEnv(env);
  const normalized = (platform || '').trim().toLowerCase();
  if (normalized === 'android' && versions.android) return versions.android;
  if (normalized === 'ios' && versions.ios) return versions.ios;
  if (normalized === 'web' && versions.web) return versions.web;
  return versions.global;
}

export interface ClientVersionDecision {
  allowed: boolean;
  minimumVersion: string | null;
  clientVersion: string | null;
  platform: string | null;
}

/** Decides whether a client version may call a function. */
export function decideClientVersion(
  clientVersion: unknown,
  platform: unknown,
  env: NodeJS.ProcessEnv = process.env,
): ClientVersionDecision {
  const normalizedPlatform =
    typeof platform === 'string' && platform.trim()
      ? platform.trim().toLowerCase()
      : null;
  const normalizedClient =
    typeof clientVersion === 'string' && clientVersion.trim()
      ? clientVersion.trim()
      : null;
  const minimum = minimumRequiredAppVersion(normalizedPlatform, env);
  if (!minimum) {
    return {
      allowed: true,
      minimumVersion: null,
      clientVersion: normalizedClient,
      platform: normalizedPlatform,
    };
  }
  const allowed =
    parseAppVersion(normalizedClient) !== null &&
    compareAppVersions(normalizedClient as string, minimum) >= 0;
  return {
    allowed,
    minimumVersion: minimum,
    clientVersion: normalizedClient,
    platform: normalizedPlatform,
  };
}

/** Throws `failed-precondition` when the client is below the minimum. */
export function assertSupportedClientVersion(
  clientVersion: unknown,
  platform: unknown,
  env: NodeJS.ProcessEnv = process.env,
): void {
  const decision = decideClientVersion(clientVersion, platform, env);
  if (!decision.allowed) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      CLIENT_UPDATE_REQUIRED_MESSAGE,
    );
  }
}

const callableHttpsSurface = functions.runWith({
  enforceAppCheck: appCheckEnforcementEnabled,
}).https;

/**
 * The callable surface used by every Cloud Function.
 *
 * It enforces App Check when enabled, unwraps the client metadata envelope
 * and applies the optional server-side minimum-version gate before invoking
 * the function's handler.
 */
export const callableHttps = {
  onCall(
    handler: (
      data: any,
      context: functions.https.CallableContext,
    ) => any | Promise<any>,
  ) {
    return callableHttpsSurface.onCall(async (data, context) => {
      const request = unwrapCallableRequest(data);
      assertSupportedClientVersion(request.clientVersion, request.platform);
      return handler(request.payload, context);
    });
  },
};
