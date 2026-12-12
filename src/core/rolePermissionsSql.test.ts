import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { ROLE_PERMISSIONS } from './account';
import { ROLE_PERMISSIONS_MARKER, allPermissions, rolePermissionsSql } from './rolePermissionsSql';

const MIGRATIONS = path.resolve(__dirname, '../../supabase/migrations');

/** The newest migration that sets role_permissions — the one the database ends up with. */
function newestRolePermissionsMigration(): { file: string; sql: string } | undefined {
  const files = fs
    .readdirSync(MIGRATIONS)
    .filter((f) => f.endsWith('.sql'))
    .sort();
  for (const file of files.reverse()) {
    const sql = fs.readFileSync(path.join(MIGRATIONS, file), 'utf8').replace(/\r\n/g, '\n');
    if (sql.startsWith(ROLE_PERMISSIONS_MARKER)) return { file, sql };
  }
  return undefined;
}

describe('role_permissions in the database', () => {
  it('matches ROLE_PERMISSIONS in account.ts (run `npm run db:role-permissions` if not)', () => {
    const latest = newestRolePermissionsMigration();
    expect(latest, 'no generated role_permissions migration found').toBeDefined();
    expect(latest!.sql).toBe(rolePermissionsSql());
  });

  it('is the only migration that writes role_permissions', () => {
    for (const file of fs.readdirSync(MIGRATIONS).filter((f) => f.endsWith('.sql'))) {
      const sql = fs.readFileSync(path.join(MIGRATIONS, file), 'utf8');
      if (sql.startsWith(ROLE_PERMISSIONS_MARKER)) continue;
      expect(sql, `${file} writes role_permissions by hand`).not.toMatch(
        /(insert\s+into|update|delete\s+from)\s+public\.role_permissions/i,
      );
    }
  });

  it('lists every role and every role-permission pair', () => {
    const sql = rolePermissionsSql();
    for (const [role, permissions] of Object.entries(ROLE_PERMISSIONS)) {
      expect(sql).toContain(`('${role}')`);
      for (const permission of permissions) expect(sql).toContain(`('${role}', '${permission}')`);
    }
    for (const permission of allPermissions()) expect(sql).toContain(`('${permission}')`);
  });
});
