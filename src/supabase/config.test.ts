import { describe, expect, it } from 'vitest';
import { SupabaseConfigError, checkSupabaseConnection, isSecretKey, parseSupabaseConfig } from './config';

/** A JWT-shaped string with the given payload. The signature is irrelevant here. */
function jwt(payload: object): string {
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString('base64url');
  return `${encode({ alg: 'HS256', typ: 'JWT' })}.${encode(payload)}.signature`;
}

describe('parseSupabaseConfig', () => {
  it('is undefined when either value is missing, so the app stays device-only', () => {
    expect(parseSupabaseConfig(undefined, 'sb_publishable_x')).toBeUndefined();
    expect(parseSupabaseConfig('https://abc.supabase.co', '')).toBeUndefined();
    expect(parseSupabaseConfig('  ', '  ')).toBeUndefined();
  });

  it('accepts a project URL and publishable key, trimming a trailing slash', () => {
    expect(parseSupabaseConfig('https://abc.supabase.co/', ' sb_publishable_x ')).toEqual({
      url: 'https://abc.supabase.co',
      publishableKey: 'sb_publishable_x',
    });
  });

  it('accepts a legacy anon key', () => {
    const anon = jwt({ role: 'anon', ref: 'abc' });
    expect(parseSupabaseConfig('https://abc.supabase.co', anon)?.publishableKey).toBe(anon);
  });

  it('refuses a secret key, which would bypass row-level security', () => {
    expect(() => parseSupabaseConfig('https://abc.supabase.co', 'sb_secret_abc')).toThrow(SupabaseConfigError);
    expect(() => parseSupabaseConfig('https://abc.supabase.co', jwt({ role: 'service_role' }))).toThrow(
      SupabaseConfigError,
    );
  });

  it('requires https except for a local stack', () => {
    expect(() => parseSupabaseConfig('http://abc.supabase.co', 'sb_publishable_x')).toThrow(SupabaseConfigError);
    expect(parseSupabaseConfig('http://127.0.0.1:54321', 'sb_publishable_x')?.url).toBe('http://127.0.0.1:54321');
    expect(() => parseSupabaseConfig('not a url', 'sb_publishable_x')).toThrow(SupabaseConfigError);
  });
});

describe('isSecretKey', () => {
  it('tells secret keys from public ones', () => {
    expect(isSecretKey('sb_secret_abc')).toBe(true);
    expect(isSecretKey(jwt({ role: 'service_role' }))).toBe(true);
    expect(isSecretKey('sb_publishable_abc')).toBe(false);
    expect(isSecretKey(jwt({ role: 'anon' }))).toBe(false);
    expect(isSecretKey('a.b.c')).toBe(false);
  });
});

describe('checkSupabaseConnection', () => {
  const config = { url: 'https://abc.supabase.co', publishableKey: 'sb_publishable_x' };

  it('calls Auth settings with the key and reports success', async () => {
    let seen: { url?: string; apikey?: string } = {};
    const fake = (async (url: string, init?: RequestInit) => {
      seen = { url, apikey: (init?.headers as Record<string, string>).apikey };
      return new Response('{}', { status: 200 });
    }) as typeof fetch;
    const result = await checkSupabaseConnection(config, fake);
    expect(result.ok).toBe(true);
    expect(seen).toEqual({ url: 'https://abc.supabase.co/auth/v1/settings', apikey: 'sb_publishable_x' });
  });

  it('reports a rejected key', async () => {
    const fake = (async () => new Response('{}', { status: 401 })) as typeof fetch;
    expect(await checkSupabaseConnection(config, fake)).toMatchObject({ ok: false, status: 401 });
  });

  it('reports an unreachable project without throwing', async () => {
    const fake = (async () => {
      throw new TypeError('network down');
    }) as typeof fetch;
    expect(await checkSupabaseConnection(config, fake)).toMatchObject({ ok: false, status: 0 });
  });
});
