import { describe, expect, it } from 'vitest';
import { createRateLimiter } from './rateLimit';
import { MAX_CODE_ATTEMPTS, createCodeBook, normaliseEmail } from './signinCodes';

describe('rate limiter', () => {
  it('allows up to max hits per window, then refuses with a retry time', () => {
    const limiter = createRateLimiter({ max: 3, windowMs: 1_000 });
    expect(limiter.hit('a', 0).allowed).toBe(true);
    expect(limiter.hit('a', 10).allowed).toBe(true);
    expect(limiter.hit('a', 20).allowed).toBe(true);
    const refused = limiter.hit('a', 30);
    expect(refused.allowed).toBe(false);
    expect(refused.retryAfterMs).toBe(970);
  });

  it('keeps keys independent', () => {
    const limiter = createRateLimiter({ max: 1, windowMs: 1_000 });
    expect(limiter.hit('a', 0).allowed).toBe(true);
    expect(limiter.hit('b', 0).allowed).toBe(true);
    expect(limiter.hit('a', 1).allowed).toBe(false);
  });

  it('opens again when the window resets', () => {
    const limiter = createRateLimiter({ max: 1, windowMs: 1_000 });
    limiter.hit('a', 0);
    expect(limiter.hit('a', 500).allowed).toBe(false);
    expect(limiter.hit('a', 1_000).allowed).toBe(true);
  });

  it('forgets expired callers', () => {
    const limiter = createRateLimiter({ max: 1, windowMs: 1_000 });
    limiter.hit('a', 0);
    limiter.hit('b', 0);
    limiter.hit('c', 5_000);
    expect(limiter.size()).toBe(1);
  });

  it('refuses a nonsensical configuration', () => {
    expect(() => createRateLimiter({ max: 0, windowMs: 1_000 })).toThrow();
  });
});

describe('sign-in codes', () => {
  it('accepts the right code for the right address, once', () => {
    const book = createCodeBook();
    book.issue('Sam@Example.com', '123456', 0);
    expect(book.verify('sam@example.com ', '123456', 1).ok).toBe(true);
    expect(book.verify('sam@example.com', '123456', 2)).toEqual({ ok: false, reason: 'none' });
  });

  it('never accepts a live code against a different address', () => {
    const book = createCodeBook();
    book.issue('victim@example.com', '424242', 0);
    expect(book.verify('attacker@example.com', '424242', 1)).toEqual({ ok: false, reason: 'none' });
    // And the victim's code is untouched by the attempt.
    expect(book.verify('victim@example.com', '424242', 2).ok).toBe(true);
  });

  it('locks after the maximum number of wrong guesses, even if the next guess is right', () => {
    const book = createCodeBook();
    book.issue('sam@example.com', '123456', 0);
    for (let i = 1; i < MAX_CODE_ATTEMPTS; i++) {
      const result = book.verify('sam@example.com', '000000', i);
      expect(result).toEqual({ ok: false, reason: 'mismatch', attemptsLeft: MAX_CODE_ATTEMPTS - i });
    }
    expect(book.verify('sam@example.com', '000000', 99)).toEqual({ ok: false, reason: 'locked', attemptsLeft: 0 });
    expect(book.verify('sam@example.com', '123456', 100).ok).toBe(false);
  });

  it('expires codes', () => {
    const book = createCodeBook({ ttlMs: 1_000 });
    book.issue('sam@example.com', '123456', 0);
    expect(book.verify('sam@example.com', '123456', 1_000)).toEqual({ ok: false, reason: 'expired' });
  });

  it('replaces an older code when a new one is issued', () => {
    const book = createCodeBook();
    book.issue('sam@example.com', '111111', 0);
    book.issue('sam@example.com', '222222', 1);
    expect(book.verify('sam@example.com', '111111', 2).ok).toBe(false);
    expect(book.verify('sam@example.com', '222222', 3).ok).toBe(true);
  });

  it('uses the injected comparison', () => {
    const calls: string[] = [];
    const book = createCodeBook({ equals: (a, b) => (calls.push(`${a}:${b}`), a === b) });
    book.issue('sam@example.com', '123456', 0);
    book.verify('sam@example.com', '123456', 1);
    expect(calls).toEqual(['123456:123456']);
  });

  it('normalises addresses', () => {
    expect(normaliseEmail('  Sam@Example.COM ')).toBe('sam@example.com');
  });
});
