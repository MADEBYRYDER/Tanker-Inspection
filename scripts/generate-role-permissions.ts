/**
 * Writes a migration that sets public.role_permissions from ROLE_PERMISSIONS in
 * src/core/account.ts. Run after changing the permission matrix:
 *
 *   npm run db:role-permissions
 *
 * Does nothing if the newest generated migration is already current.
 */
import fs from 'node:fs';
import path from 'node:path';
import { ROLE_PERMISSIONS_MARKER, rolePermissionsSql } from '../src/core/rolePermissionsSql';

const migrations = path.resolve(__dirname, '../supabase/migrations');
const sql = rolePermissionsSql();

const latest = fs
  .readdirSync(migrations)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .reverse()
  .map((f) => fs.readFileSync(path.join(migrations, f), 'utf8').replace(/\r\n/g, '\n'))
  .find((content) => content.startsWith(ROLE_PERMISSIONS_MARKER));

if (latest === sql) {
  console.log('role_permissions is already current; no migration written.');
} else {
  const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
  const file = path.join(migrations, `${stamp}_role_permissions.sql`);
  fs.writeFileSync(file, sql);
  console.log(`Wrote ${path.relative(process.cwd(), file)}`);
}
