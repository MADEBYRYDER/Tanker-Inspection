/**
 * Where the app finds Supabase, and whether it can reach it.
 *
 * Kept free of React Native imports so the rules here run under the unit tests.
 * `client.ts` is the only file that builds a client from this.
 *
 * Two values, both public by design: the project URL and the publishable key.
 * Row-level security is what protects the data, not the secrecy of these. The
 * one thing that must never reach the app is a secret key — it bypasses every
 * rule in the database — so `parseSupabaseConfig` refuses one outright rather
 * than trusting whoever edited the env file.
 */

export interface SupabaseConfig {
  url: string;
  publishableKey: string;
}

export class SupabaseConfigError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'SupabaseConfigError';
  }
}

/** True for a key that would bypass row-level security: a secret key or a legacy service-role JWT. */
export function isSecretKey(key: string): boolean {
  if (key.startsWith('sb_secret_')) return true;
  const parts = key.split('.');
  if (parts.length === 3) {
    try {
      const payload = JSON.parse(decodeBase64Url(parts[1] ?? '')) as { role?: unknown };
      return payload.role === 'service_role';
    } catch {
      return false;
    }
  }
  return false;
}

function decodeBase64Url(segment: string): string {
  const base64 = segment.replace(/-/g, '+').replace(/_/g, '/');
  const padded = base64 + '='.repeat((4 - (base64.length % 4)) % 4);
  if (typeof atob === 'function') return atob(padded);
  return Buffer.from(padded, 'base64').toString('utf8');
}

/**
 * Validates raw settings. Returns undefined when either is missing — the app
 * still runs entirely on the device without Supabase — and throws when they are
 * present but wrong, because a half-configured build should fail loudly.
 */
export function parseSupabaseConfig(
  rawUrl: string | undefined,
  rawKey: string | undefined,
): SupabaseConfig | undefined {
  const url = rawUrl?.trim();
  const key = rawKey?.trim();
  if (!url || !key) return undefined;

  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    throw new SupabaseConfigError(`EXPO_PUBLIC_SUPABASE_URL is not a URL: ${url}`);
  }
  const isLocal = parsed.hostname === 'localhost' || parsed.hostname === '127.0.0.1';
  if (parsed.protocol !== 'https:' && !isLocal) {
    throw new SupabaseConfigError('EXPO_PUBLIC_SUPABASE_URL must use https.');
  }
  if (isSecretKey(key)) {
    throw new SupabaseConfigError(
      'EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY holds a secret key. Anything prefixed EXPO_PUBLIC_ ships inside the app, ' +
        'and a secret key bypasses row-level security. Use the publishable key (sb_publishable_…).',
    );
  }
  return { url: url.replace(/\/$/, ''), publishableKey: key };
}

export interface ConnectionCheck {
  ok: boolean;
  /** HTTP status from Supabase Auth, or 0 when it could not be reached at all. */
  status: number;
  detail: string;
}

/**
 * Asks Supabase Auth for its public settings using the app's key.
 *
 * A 200 proves three things at once: the URL points at a live project, the
 * project is not paused, and the key belongs to it. Nothing is read from the
 * database and nobody needs to be signed in.
 */
export async function checkSupabaseConnection(
  config: SupabaseConfig,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 15_000,
): Promise<ConnectionCheck> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetchImpl(`${config.url}/auth/v1/settings`, {
      headers: { apikey: config.publishableKey },
      signal: controller.signal,
    });
    if (response.ok) return { ok: true, status: response.status, detail: 'Supabase is reachable and the key is accepted.' };
    if (response.status === 401 || response.status === 403) {
      return { ok: false, status: response.status, detail: 'Supabase answered but did not accept the key.' };
    }
    return { ok: false, status: response.status, detail: `Supabase answered with HTTP ${response.status}.` };
  } catch (error) {
    const aborted = error instanceof Error && error.name === 'AbortError';
    return { ok: false, status: 0, detail: aborted ? 'Supabase did not answer in time.' : 'Could not reach Supabase.' };
  } finally {
    clearTimeout(timer);
  }
}
