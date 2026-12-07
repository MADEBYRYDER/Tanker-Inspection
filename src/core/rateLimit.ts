/**
 * A fixed-window rate limiter.
 *
 * Small on purpose: one process, one map, no dependency. That is the right size
 * for a single-instance server and a pilot. When Dwella runs on more than one
 * instance, the same interface moves behind a shared store (Redis or the
 * database) and nothing that calls `hit` has to change.
 *
 * Pure apart from the clock, which is injectable so it can be tested without
 * waiting.
 */

export interface RateLimitResult {
  allowed: boolean;
  remaining: number;
  /** Zero when allowed; otherwise how long until the window resets. */
  retryAfterMs: number;
}

export interface RateLimiter {
  hit(key: string, now?: number): RateLimitResult;
  reset(key: string): void;
  /** Number of keys currently tracked. For tests and diagnostics. */
  size(): number;
}

export function createRateLimiter({ max, windowMs }: { max: number; windowMs: number }): RateLimiter {
  if (!(max > 0) || !(windowMs > 0)) throw new Error('A rate limiter needs a positive max and window.');
  const buckets = new Map<string, { count: number; resetAt: number }>();
  let lastSweep = 0;

  // Expired buckets are dropped at most once per window, so memory tracks the
  // number of active callers rather than every caller ever seen.
  function sweep(now: number) {
    if (now - lastSweep < windowMs) return;
    lastSweep = now;
    for (const [key, bucket] of buckets) if (bucket.resetAt <= now) buckets.delete(key);
  }

  return {
    hit(key, now = Date.now()) {
      sweep(now);
      let bucket = buckets.get(key);
      if (!bucket || bucket.resetAt <= now) {
        bucket = { count: 0, resetAt: now + windowMs };
        buckets.set(key, bucket);
      }
      bucket.count += 1;
      const allowed = bucket.count <= max;
      return {
        allowed,
        remaining: Math.max(0, max - bucket.count),
        retryAfterMs: allowed ? 0 : bucket.resetAt - now,
      };
    },
    reset(key) {
      buckets.delete(key);
    },
    size() {
      return buckets.size;
    },
  };
}
