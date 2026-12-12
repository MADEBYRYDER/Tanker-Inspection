# Dwella

Before any work, read in this order:

1. [docs/MASTER-BRIEF.md](docs/MASTER-BRIEF.md): Keyward and Dwella, and how they share one home record and one account.
2. [docs/DWELLA-BRIEF.md](docs/DWELLA-BRIEF.md): what Dwella is, what is finished, and what is missing.
3. [docs/SUPABASE-PLAN.md](docs/SUPABASE-PLAN.md): the move from the Express server to Supabase, in numbered build steps. Work one step at a time and stop when its "Done when" checks pass.

Run `npm test` and `npm run typecheck` after every change. After a database change, apply it with `npx supabase db push --remote` and run `npm run db:test` (pgTAP tests against the linked project; no Docker needed).
