import type { Request } from 'express';
import { createRateLimiter, type RateLimiter } from '../../src/core/rateLimit';

/**
 * Every rate limit the server enforces, in one place.
 *
 * The numbers are deliberately generous for a real household and deliberately
 * hostile to a script. Each can be tuned with an env var without a deploy of
 * new code. They are per process: fine for one instance, and the interface is
 * what moves to a shared store when there is more than one.
 */

export class TooManyRequests extends Error {
  readonly retryAfterMs: number;
  constructor(retryAfterMs: number, message = 'Too many requests. Wait a moment and try again.') {
    super(message);
    this.name = 'TooManyRequests';
    this.retryAfterMs = retryAfterMs;
  }
}

function envInt(name: string, fallback: number): number {
  const value = Number(process.env[name]);
  return Number.isFinite(value) && value > 0 ? Math.floor(value) : fallback;
}

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

export const limits = {
  /** Model calls per signed-in account. Scanning a whole house is ~30 photos. */
  aiPerAccount: createRateLimiter({ max: envInt('DWELLA_AI_HOURLY_LIMIT', 60), windowMs: HOUR }),
  /** Model calls per IP, only used when anonymous AI is explicitly allowed in development. */
  aiPerIp: createRateLimiter({ max: envInt('DWELLA_AI_ANON_HOURLY_LIMIT', 20), windowMs: HOUR }),
  /** Sign-in code requests. */
  codeRequestPerIp: createRateLimiter({ max: 10, windowMs: 15 * MINUTE }),
  codeRequestPerEmail: createRateLimiter({ max: 5, windowMs: HOUR }),
  /** Sign-in code guesses per IP, on top of the per-code attempt cap. */
  codeVerifyPerIp: createRateLimiter({ max: 30, windowMs: 15 * MINUTE }),
  /** Service requests filed per account and per IP. */
  dispatchPerAccount: createRateLimiter({ max: envInt('DWELLA_DISPATCH_DAILY_LIMIT', 20), windowMs: DAY }),
  dispatchPerIp: createRateLimiter({ max: 40, windowMs: DAY }),
};

/** Counts a hit against a limiter and throws `TooManyRequests` when it is over. */
export function enforce(limiter: RateLimiter, key: string, message?: string): void {
  const result = limiter.hit(key);
  if (!result.allowed) throw new TooManyRequests(result.retryAfterMs, message);
}

/**
 * The caller's address. Behind a proxy this is only right when
 * `DWELLA_TRUST_PROXY` is set, which `index.ts` applies to Express.
 */
export function clientIp(req: Request): string {
  return req.ip ?? req.socket.remoteAddress ?? 'unknown';
}

export function bearerToken(req: Request): string | undefined {
  const header = req.headers.authorization;
  return header?.startsWith('Bearer ') ? header.slice(7).trim() : undefined;
}
