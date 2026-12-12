#!/usr/bin/env node
/**
 * Runs the pgTAP tests in supabase/tests/database against the linked Supabase
 * project, without Docker.
 *
 *   npm run db:test                 every file
 *   npm run db:test -- 03_rls       files whose name contains "03_rls"
 *
 * `supabase test db` needs Docker even for a remote database (it runs pg_prove
 * in a container). `supabase db query --remote` does not, but returns only the
 * last result set. So each file is sent as written, with two changes:
 *   - every top-level pgTAP check (`select is(…)`, `select throws_ok(…)`, …)
 *     also writes its TAP line into a temporary table, and
 *   - just before the file's closing `rollback`, that table is read back as the
 *     final result.
 * The files stay ordinary pgTAP, so `supabase test db` works anywhere Docker
 * does. Every file runs inside `begin … rollback`, so nothing it writes stays.
 *
 * Exits non-zero if any check fails or a file errors.
 */
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const testsDir = path.join(root, 'supabase', 'tests', 'database');
const filters = process.argv.slice(2);

const CHECKS = [
  'ok', 'is', 'isnt', 'matches', 'results_eq', 'set_eq', 'bag_eq', 'is_empty', 'isnt_empty',
  'throws_ok', 'lives_ok', 'tables_are', 'has_table', 'has_column', 'col_type_is', 'policies_are',
];

function prepare(sql) {
  const checkCall = new RegExp(`^select (${CHECKS.join('|')})\\(`, 'gm');
  let out = sql.replace(/\r\n/g, '\n').replace(checkCall, 'insert into tap_out (line) select $1(');
  out = out.replace(
    /^select no_plan\(\);$/m,
    [
      'select no_plan();',
      'create temp table tap_out (n serial primary key, line text);',
      'grant all on tap_out to public;',
      'grant all on sequence tap_out_n_seq to public;',
    ].join('\n'),
  );
  if (!/^select \* from finish\(\);$/m.test(out)) throw new Error('expected a `select * from finish();` line');
  out = out.replace(
    /^select \* from finish\(\);$/m,
    [
      'reset role;',
      'insert into tap_out (line) select * from finish();',
      "select string_agg(line, E'\\n' order by n) as tap from tap_out;",
    ].join('\n'),
  );
  return out;
}

function run(file) {
  const tmp = path.join(os.tmpdir(), `dwella-dbtest-${process.pid}-${path.basename(file)}`);
  fs.writeFileSync(tmp, prepare(fs.readFileSync(file, 'utf8')));
  try {
    const result = spawnSync('npx', ['-y', 'supabase', 'db', 'query', '--remote', '--yes', '-o', 'json', '-f', tmp], {
      cwd: root,
      encoding: 'utf8',
      shell: process.platform === 'win32',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    // The JSON result is on stdout; status lines ("Target: …") can land around it.
    const output = `${result.stdout ?? ''}\n${result.stderr ?? ''}`;
    const start = output.indexOf('{');
    const end = output.lastIndexOf('}');
    let parsed;
    try {
      parsed = JSON.parse(output.slice(start, end + 1));
    } catch {
      return { error: output.trim() || `supabase exited with ${result.status}` };
    }
    if (parsed.error) return { error: `${parsed.error.code ?? 'error'}: ${parsed.error.message ?? ''}` };
    const tap = parsed.rows?.[0]?.tap;
    if (typeof tap !== 'string') return { error: `no TAP output: ${output.slice(start, start + 500)}` };
    return { tap };
  } finally {
    fs.rmSync(tmp, { force: true });
  }
}

const files = fs
  .readdirSync(testsDir)
  .filter((f) => f.endsWith('.sql'))
  .filter((f) => filters.length === 0 || filters.some((x) => f.includes(x)))
  .sort();

let passed = 0;
let failed = 0;
let errored = 0;

for (const name of files) {
  const { tap, error } = run(path.join(testsDir, name));
  if (error) {
    errored += 1;
    console.log(`\n✗ ${name}: did not run\n  ${error.split('\n').join('\n  ')}`);
    continue;
  }
  const lines = tap.split('\n');
  const oks = lines.filter((l) => /^ok \d+/.test(l)).length;
  const notOks = lines.filter((l) => /^not ok \d+/.test(l));
  passed += oks;
  failed += notOks.length;
  console.log(`\n${notOks.length === 0 ? '✓' : '✗'} ${name}: ${oks} passed, ${notOks.length} failed`);
  if (notOks.length > 0) {
    // Print each failure with the diagnostic lines that follow it.
    let printing = false;
    for (const line of lines) {
      if (/^not ok \d+/.test(line)) printing = true;
      else if (/^ok \d+/.test(line) || /^1\.\.\d+/.test(line)) printing = false;
      if (printing) console.log(`  ${line}`);
    }
  }
}

console.log(`\n${passed} passed, ${failed} failed${errored ? `, ${errored} file(s) did not run` : ''}.`);
process.exit(failed > 0 || errored > 0 || files.length === 0 ? 1 : 0);
