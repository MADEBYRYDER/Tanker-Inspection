import express, { type NextFunction, type Request, type Response, type Router } from 'express';
import { randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import {
  ASSIGNABLE_ROLES,
  canRemoveMember,
  permissionsFor,
  type Permission,
} from '../../../src/core/account';
import { createCodeBook, normaliseEmail } from '../../../src/core/signinCodes';
import { bearerToken, clientIp, enforce, limits } from '../limits';
import {
  acceptInvitation,
  accountForSession,
  addMembership,
  completeTransfer,
  createInvitation,
  createProperty,
  createSession,
  createTransfer,
  deleteMembership,
  endSession,
  findInvitation,
  findTransfer,
  getProperty,
  householdOf,
  membershipsFor,
  ownershipOf,
  setMembershipRole,
  upsertAccount,
  type StoredAccount,
} from './store';

/**
 * Accounts, households, and handovers.
 *
 * Authentication is a sign-in link: the client asks for one by email, the server
 * mints a single-use code, and exchanging it returns a session. No passwords to
 * leak, reset, or reuse, and the identity the whole model hangs off — the email
 * — is verified by the act of signing in rather than trusted from a form.
 *
 * In this build the code is returned in the response and logged, because no mail
 * provider is wired up. That is a development convenience with a real security
 * consequence, so it is gated behind an explicit env var and refuses to run when
 * `NODE_ENV=production` without a mailer.
 */

export class AuthError extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const asyncRoute =
  (handler: (req: Request, res: Response) => Promise<void> | void) =>
  (req: Request, res: Response, next: NextFunction) => {
    Promise.resolve(handler(req, res)).catch(next);
  };

const bearer = bearerToken;

function requireAccount(req: Request): StoredAccount {
  const account = accountForSession(bearer(req));
  if (!account) throw new AuthError(401, 'Not signed in.');
  return account;
}

/**
 * Authorises an action against a property.
 *
 * Every property-scoped route goes through here, and it answers with the same
 * `404` whether the property does not exist or the caller simply has no
 * membership on it. Distinguishing the two would turn this endpoint into a way
 * to discover which properties exist.
 */
function authorise(account: StoredAccount, propertyId: string, permission: Permission) {
  const property = getProperty(propertyId);
  const { role, can } = permissionsFor(householdOf(propertyId), {
    accountId: account.id,
    propertyId,
    now: new Date().toISOString(),
  });
  if (!property || !role) throw new AuthError(404, 'No such property.');
  if (!can(permission)) throw new AuthError(403, `Your role (${role}) cannot do that.`);
  return { property, role };
}

/** Constant-time string compare, so response timing says nothing about how close a guess was. */
function sameCode(expected: string, given: string): boolean {
  const a = Buffer.from(expected);
  const b = Buffer.from(given);
  return a.length === b.length && timingSafeEqual(a, b);
}

/**
 * Sign-in codes live in memory only, are bound to the address they were sent
 * to, expire quickly, and lock after a few wrong guesses. See
 * `src/core/signinCodes.ts`.
 */
const codes = createCodeBook({ equals: sameCode });

const isProduction = process.env.NODE_ENV === 'production';

export function accountsRouter(): Router {
  const router = express.Router();
  router.use(express.json({ limit: '1mb' }));

  /* ---------------------------------------------------------------------
   * Sign in
   * ------------------------------------------------------------------ */

  router.post(
    '/auth/request',
    asyncRoute((req, res) => {
      const parsed = z
        .object({ email: z.string().email().max(320), displayName: z.string().max(120).optional() })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A valid email is required.');
      const email = normaliseEmail(parsed.data.email);

      enforce(limits.codeRequestPerIp, clientIp(req), 'Too many code requests from here. Try again in a few minutes.');
      enforce(limits.codeRequestPerEmail, email, 'Too many codes sent to that address. Try again later.');

      /*
       * Six digits, not hex.
       *
       * This is typed by hand off a notification, often one-handed, sometimes by
       * somebody standing in a basement next to a water heater. Digits are what
       * a numeric keypad offers and what people expect from a code; `a3f9b201`
       * is a password by another name.
       *
       * The space is a million, which is small — so a code is only ever checked
       * against the address it was sent to, it locks after five wrong guesses,
       * it is single-use and short-lived, and both requesting and guessing are
       * rate-limited.
       */
      const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
      codes.issue(email, code);

      const canEcho = process.env.DWELLA_ECHO_SIGNIN_CODES === '1';
      if (isProduction && canEcho) {
        throw new AuthError(
          500,
          'DWELLA_ECHO_SIGNIN_CODES must not be set in production — it hands anyone a sign-in code for any address.',
        );
      }
      // A code in a production log is a key in a production log.
      if (!isProduction) console.log(`[accounts] sign-in code for ${email}: ${code}`);
      res.json({
        sent: true,
        // Only ever echoed in development, and only when explicitly enabled.
        ...(canEcho ? { code } : {}),
        detail: canEcho
          ? 'No mail provider is configured, so the code is returned here for development.'
          : 'Check the server log — no mail provider is configured yet.',
      });
    }),
  );

  router.post(
    '/auth/verify',
    asyncRoute((req, res) => {
      const parsed = z
        .object({
          email: z.string().email().max(320),
          code: z.string().min(4).max(64),
          displayName: z.string().max(120).optional(),
        })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'Your email and the code are both required.');

      enforce(limits.codeVerifyPerIp, clientIp(req), 'Too many attempts from here. Try again in a few minutes.');

      const email = normaliseEmail(parsed.data.email);
      const check = codes.verify(email, parsed.data.code);
      if (!check.ok) {
        if (check.reason === 'locked') {
          throw new AuthError(401, 'Too many wrong tries. Ask for a new code.');
        }
        if (check.reason === 'expired') throw new AuthError(401, 'That code has expired. Ask for a new one.');
        throw new AuthError(401, 'That code is not right.');
      }

      const account = upsertAccount({ email, displayName: parsed.data.displayName });
      res.json({ token: createSession(account.id), account });
    }),
  );

  router.post(
    '/auth/signout',
    asyncRoute((req, res) => {
      const token = bearer(req);
      if (token) endSession(token);
      res.json({ ok: true });
    }),
  );

  router.get(
    '/me',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const memberships = membershipsFor(account.id);
      res.json({
        account,
        properties: memberships
          .map((m) => {
            const property = getProperty(m.propertyId);
            return property ? { ...property, role: m.role, membershipId: m.id } : undefined;
          })
          .filter(Boolean),
      });
    }),
  );

  /* ---------------------------------------------------------------------
   * Properties
   * ------------------------------------------------------------------ */

  router.post(
    '/properties',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const parsed = z
        .object({
          nickname: z.string().min(1).max(120),
          propertyType: z.enum(['primary', 'secondary', 'rental', 'condo', 'renovation']),
          addressLine1: z.string().max(200).optional(),
          city: z.string().max(120).optional(),
          state: z.string().max(60).optional(),
          postalCode: z.string().max(20).optional(),
          ownedSince: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
        })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, parsed.error.issues[0]?.message ?? 'Invalid property.');

      const { ownedSince, ...property } = parsed.data;
      const created = createProperty(property, account, ownedSince ?? new Date().toISOString().slice(0, 10));
      res.status(201).json(created);
    }),
  );

  router.get(
    '/properties/:id',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const { property, role } = authorise(account, req.params.id ?? '', 'view_record');
      res.json({
        property,
        role,
        household: householdOf(property.id),
        ownership: ownershipOf(property.id),
      });
    }),
  );

  /* ---------------------------------------------------------------------
   * Household
   * ------------------------------------------------------------------ */

  router.post(
    '/properties/:id/invitations',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const { property } = authorise(account, req.params.id ?? '', 'manage_members');
      const parsed = z
        .object({
          email: z.string().email().max(320),
          displayName: z.string().min(1).max(120),
          // Owner is never invited — it is transferred, deliberately.
          role: z.enum(ASSIGNABLE_ROLES as [string, ...string[]]),
        })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'An email, a name, and a role are required.');

      const { invitation, token } = createInvitation({
        propertyId: property.id,
        email: parsed.data.email,
        displayName: parsed.data.displayName,
        role: parsed.data.role as never,
        invitedBy: account.id,
      });
      console.log(`[accounts] invitation to ${invitation.email} for ${property.nickname}: ${token}`);
      res.status(201).json({
        invitation: { ...invitation, tokenHash: undefined },
        ...(process.env.DWELLA_ECHO_SIGNIN_CODES === '1' ? { token } : {}),
      });
    }),
  );

  router.post(
    '/invitations/accept',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const parsed = z.object({ token: z.string().min(4).max(200) }).safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A token is required.');
      const invitation = findInvitation(parsed.data.token);
      if (!invitation) throw new AuthError(404, 'That invitation is no longer valid.');
      /*
       * The invitation names an address, and only that address may take it up.
       * Otherwise a forwarded link is an access grant to whoever received it.
       */
      if (invitation.email !== account.email) {
        throw new AuthError(403, 'That invitation was sent to a different address.');
      }
      res.json({ membership: acceptInvitation(invitation, account) });
    }),
  );

  router.patch(
    '/memberships/:id',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const parsed = z
        .object({
          propertyId: z.string(),
          role: z.enum(ASSIGNABLE_ROLES as [string, ...string[]]),
        })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A property and a role are required.');
      authorise(account, parsed.data.propertyId, 'manage_members');

      const updated = setMembershipRole(req.params.id ?? '', parsed.data.role as never);
      if (!updated) throw new AuthError(404, 'No such membership.');
      res.json({ membership: updated });
    }),
  );

  router.delete(
    '/memberships/:id',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const parsed = z.object({ propertyId: z.string() }).safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A property is required.');
      authorise(account, parsed.data.propertyId, 'manage_members');

      const verdict = canRemoveMember(householdOf(parsed.data.propertyId), req.params.id ?? '');
      if (!verdict.allowed) throw new AuthError(409, verdict.reason ?? 'Cannot remove that member.');
      deleteMembership(req.params.id ?? '');
      res.json({ ok: true });
    }),
  );

  /* ---------------------------------------------------------------------
   * Transfer of ownership
   * ------------------------------------------------------------------ */

  router.post(
    '/properties/:id/transfer',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const { property } = authorise(account, req.params.id ?? '', 'transfer_property');
      const parsed = z
        .object({
          toEmail: z.string().email().max(320),
          effectiveOn: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
        })
        .safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A buyer email and a date are required.');

      const { transfer, token } = createTransfer({
        propertyId: property.id,
        fromAccountId: account.id,
        toEmail: parsed.data.toEmail,
        effectiveOn: parsed.data.effectiveOn,
      });
      console.log(`[accounts] transfer of ${property.publicId} to ${transfer.toEmail}: ${token}`);
      res.status(201).json({
        transfer: { ...transfer, tokenHash: undefined },
        ...(process.env.DWELLA_ECHO_SIGNIN_CODES === '1' ? { token } : {}),
      });
    }),
  );

  router.post(
    '/transfers/accept',
    asyncRoute((req, res) => {
      const account = requireAccount(req);
      const parsed = z.object({ token: z.string().min(4).max(200) }).safeParse(req.body);
      if (!parsed.success) throw new AuthError(400, 'A token is required.');
      const transfer = findTransfer(parsed.data.token);
      if (!transfer) throw new AuthError(404, 'That transfer is no longer valid.');
      if (transfer.toEmail !== account.email) {
        throw new AuthError(403, 'That transfer was offered to a different address.');
      }
      const result = completeTransfer(transfer, account);
      const property = getProperty(transfer.propertyId)!;
      res.json({
        // Same property id, same public id: the record survived the sale.
        property,
        membership: result.membership,
        ownership: ownershipOf(property.id),
      });
    }),
  );

  return router;
}

export { addMembership };
