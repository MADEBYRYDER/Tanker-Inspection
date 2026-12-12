import { ROLE_PERMISSIONS, type Permission, type Role } from './account';

/**
 * The database's copy of the permission matrix, generated from this repo's one
 * rulebook (`ROLE_PERMISSIONS` in account.ts).
 *
 * The app asks `permissionsFor()`; the database asks `app.can()`, which reads
 * `public.role_permissions`. They must agree, so that table is never edited by
 * hand: `npm run db:role-permissions` writes a migration from this function,
 * and `rolePermissionsSql.test.ts` fails if the newest such migration no longer
 * matches.
 */

export const ROLE_PERMISSIONS_MARKER = '-- @generated role_permissions';

const quote = (value: string) => `'${value.replace(/'/g, "''")}'`;

/** Every permission, in the order account.ts declares them (the owner holds all). */
export function allPermissions(): Permission[] {
  return [...ROLE_PERMISSIONS.owner];
}

export function rolePermissionsSql(): string {
  const roles = Object.keys(ROLE_PERMISSIONS) as Role[];
  const pairs = roles.flatMap((role) => ROLE_PERMISSIONS[role].map((permission) => [role, permission] as const));

  return [
    ROLE_PERMISSIONS_MARKER,
    '-- Generated from ROLE_PERMISSIONS in src/core/account.ts by `npm run db:role-permissions`.',
    '-- Do not edit. Change account.ts, then generate a new migration.',
    '',
    `insert into public.roles (role) values\n  ${roles.map((r) => `(${quote(r)})`).join(',\n  ')}\non conflict do nothing;`,
    '',
    `insert into public.permissions (permission) values\n  ${allPermissions()
      .map((p) => `(${quote(p)})`)
      .join(',\n  ')}\non conflict do nothing;`,
    '',
    'delete from public.role_permissions;',
    '',
    `insert into public.role_permissions (role, permission) values\n  ${pairs
      .map(([r, p]) => `(${quote(r)}, ${quote(p)})`)
      .join(',\n  ')};`,
    '',
  ].join('\n');
}
