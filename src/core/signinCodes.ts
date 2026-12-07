/**
 * Sign-in codes, bound to the address they were sent to.
 *
 * A six-digit code is a space of a million. Looked up on its own, any live code
 * for any address is one lucky guess away, and with enough guesses it is not
 * luck. So a code is only ever checked against the email it was issued for, it
 * survives a handful of wrong attempts and no more, and it is single-use and
 * short-lived. Issuing a fresh code replaces the old one; how often that can
 * happen is the caller's rate limit, not this module's.
 *
 * Pure apart from the clock. The comparison is injectable so the server can use
 * a constant-time compare without this file importing node:crypto (it lives in
 * `src/` and must stay safe to bundle).
 */

export const CODE_TTL_MS = 10 * 60_000;
export const MAX_CODE_ATTEMPTS = 5;

export function normaliseEmail(email: string): string {
  return email.trim().toLowerCase();
}

export type CodeCheck =
  | { ok: true }
  | { ok: false; reason: 'none' | 'expired' | 'locked' | 'mismatch'; attemptsLeft?: number };

interface Entry {
  code: string;
  expiresAt: number;
  attempts: number;
}

export interface CodeBook {
  issue(email: string, code: string, now?: number): void;
  verify(email: string, code: string, now?: number): CodeCheck;
  size(): number;
}

export function createCodeBook({
  ttlMs = CODE_TTL_MS,
  maxAttempts = MAX_CODE_ATTEMPTS,
  equals = (a: string, b: string) => a === b,
}: {
  ttlMs?: number;
  maxAttempts?: number;
  equals?: (expected: string, given: string) => boolean;
} = {}): CodeBook {
  const book = new Map<string, Entry>();

  return {
    issue(email, code, now = Date.now()) {
      book.set(normaliseEmail(email), { code, expiresAt: now + ttlMs, attempts: 0 });
    },

    verify(email, code, now = Date.now()) {
      const key = normaliseEmail(email);
      const entry = book.get(key);
      if (!entry) return { ok: false, reason: 'none' };
      if (entry.expiresAt <= now) {
        book.delete(key);
        return { ok: false, reason: 'expired' };
      }
      if (equals(entry.code, code.trim())) {
        book.delete(key);
        return { ok: true };
      }
      entry.attempts += 1;
      if (entry.attempts >= maxAttempts) {
        book.delete(key);
        return { ok: false, reason: 'locked', attemptsLeft: 0 };
      }
      return { ok: false, reason: 'mismatch', attemptsLeft: maxAttempts - entry.attempts };
    },

    size() {
      return book.size;
    },
  };
}
