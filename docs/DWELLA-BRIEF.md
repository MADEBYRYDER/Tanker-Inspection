# Dwella brief

Read the master brief (MASTER-BRIEF.md) first. This brief covers Dwella only: what it is today, what is finished, what is missing, and what has to change before it can share a home record and accounts with Keyward.

Written 2026-12-10 from the code at commit `16ce5dc` of MADEBYRYDER/dwella (then on branch `claude/home-digital-os-app-oi3pi0`, now `main`). File paths in this brief are relative to the repository root.

---

## What Dwella is

Dwella is a permanent record for a house: what it is made of, what has been done to it, what it needs next, and what that will likely cost. Its pitch is "a Carfax for your house, with an assistant that knows this house."

The loop: scan the home, build the record, predict maintenance, do it yourself or hire someone, record the work, and pass the record on when the house sells.

Two rules run through the whole product and must survive every change:

- **Provenance.** Every fact says where it came from: documented, contractor or estimated. The app never presents a guess as a fact.
- **Visibility.** Each record entry either transfers with the house or stays with the person. The work transfers to the next owner. What the seller paid and their private notes do not.

## How it is built

- **App:** Expo (React Native) with expo-router. It runs on iOS, Android and the web from one codebase, and is written in TypeScript with zustand for state.
- **Server:** Express in `server/`. It is the AI gateway (it holds the Anthropic key), the accounts service and the contractor dispatch service.
- **Domain logic:** `src/core/` holds pure, tested functions for age, schedule, health, forecast, warranty, transfer, entitlements and billing. The app and the server both import from it, so they can't disagree about roles or rules.
- **Storage today:**
  - The home record (equipment, history, tasks, documents, photos, billing) lives only on the phone, in AsyncStorage (`src/state/store.ts`, key `dwella-record-v1`, version 5).
  - The server keeps accounts, properties, memberships, ownership, invitations, transfers and sessions in one JSON file (`server/src/accounts/store.ts`). Dispatch jobs and photos go in a second JSON file plus a folder (`server/src/dispatch/store.ts`).
- **Brand:** navy and olive, Playfair Display and Plus Jakarta Sans, calm and quiet. Color is used only to show status: sage for healthy, amber for needs attention, red for urgent, soft blue for AI and information.

## What is finished

The app is fully usable on one device. On first launch, "Explore a sample home" fills every screen with a worked example.

**Homeowner features**
- **Scan My Home:** photograph a nameplate and the AI reads the make, model, serial and specs, and works out the build year where it can. Identification now starts on its own as soon as there is a photo. A guided whole-home walkthrough shows progress.
- **Home Record:** a profile for each component, with documents, photos, warranties and service history.
- **Timeline:** history by year. Photograph an invoice and it is read, dated, priced and filed against the right equipment.
- **Maintenance:** a schedule built from the equipment actually in the home. Every task has a do-it-yourself path and a hire path with price ranges.
- **Ask Dwella:** answers lookups (filter size, roof age, spending) straight from the record, with no AI and no cost. It sends harder questions to the AI along with the record.
- **Problem scanner:** triage from photos plus the home's history. It gives urgency, likely causes, safe steps, and says what a photo can't tell you.
- **Home Health** (a 0–100 score per system) and **Record Confidence** (how well documented the record is) are kept separate on purpose.
- **Forecast:** 1, 3 and 5-year cost projections that weigh the chance of each replacement, plus a suggested monthly reserve.
- **Warranty intelligence and spending insights.**
- **Transfer copy:** a buyer-facing record that leaves out private entries. The work goes with the house; the money stays with the seller (`src/core/engine/transfer.ts`).
- **Low-friction signup:** welcome, email code, address check against the service area, how you relate to the home, then the camera.
- **Service area and waitlist:** availability is set by postal code and by product (app, plus, pro, care). The waitlist keeps three separate consents.
- **Several homes per account,** with a switcher, a photo for each home, and a mailing address.

**Accounts and access (the part Keyward will build on)**
- **People and places are separate.** An account reaches a property only through a membership with a role: owner, household admin, manager, member, viewer, or professional (temporary access). `permissionsFor()` in `src/core/account.ts` decides who may do what, for both the app and the server.
- **Ownership history** is append-only. A sale closes the seller's period and opens the buyer's. The property keeps its id and its public id (`DW-100000` style), so the record outlives the owner.
- **Server endpoints** for sign-in by emailed six-digit code, `/me`, creating and reading properties, inviting household members, changing roles, removing members, and transferring ownership (`server/src/accounts/routes.ts`).

**Security hardening.** This is already on the main branch: commit `eb588e1` sits underneath the latest commit. The master brief says the branch is "waiting to be merged," but there is nothing left to merge.
- `/ai/*` requires sign-in and is capped per account per hour. Anonymous use is a development-only switch, and the server refuses to start with it on in production.
- Sign-in codes only work for the email they were sent to. They expire after ten minutes, lock after five wrong guesses, are compared in constant time, and requests are rate-limited. Codes are not logged in production.
- Filing a service request requires sign-in and is rate-limited.
- In production, the server only accepts browser requests from approved web addresses. It also supports running behind a proxy.

**Contractor side**
- A web queue at `/dispatch` where a contractor sees jobs, quotes, schedules, closes out and uploads photos.
- Job status can only move forward, and the server enforces that. The contractor sees only what the one job needs.

**Billing and plans (designed, simulated)**
- Plans are per property: Free, Dwella+ ($7.99 a month, or $3.99 for each extra home) and Care ($39). A 30-day trial is offered once, when the guided scan finishes.
- Feature limits and the published comparison table come from `src/core/entitlements.ts`, and tests stop the two drifting apart.
- Nothing is locked or deleted when a plan ends. Safety information is never behind the paywall.

**Claude artifact mode.** A copy published as a claude.ai page can read nameplates through the viewer's own Claude session, with no server (`src/ai/sampleTransport.ts`).

**Tests:** 279 unit tests in 13 files cover the domain engines, entitlements, billing, rate limits, sign-in codes, dispatch and AI payloads. All passed on 2026-12-10, and the app typecheck is clean. Run them with `npm test`. The server has its own typecheck (`cd server && npm run typecheck`) but no tests of its own; its rules are tested through `src/core`. The README's "85 tests" is out of date.

## What is missing

**Gaps against the master brief's first version**
1. **The home record never leaves the phone.** The server has accounts and properties, but the app never calls `/me` or `/properties`. Homes, equipment, history, tasks and documents are created only in on-device storage. A lost phone loses the record, two household members can't share one, and a buyer can't receive it. This is the biggest gap, and it matters more than switching from JSON files to Postgres.
2. **The app can't redeem invitations or transfers.** `app/claim.tsx` says so plainly. The app's own transfer (`transferProperty` in the store) just removes the home from the seller's device and types in the buyer's name. Nothing reaches the buyer.
3. **No email or text provider.** Sign-in codes, invitation links and transfer links are printed to the server log instead of being sent. In production, sign-in codes stop working with no way to deliver them.
4. **No reminders outside the app.** There are no push notifications, emails or texts, and no scheduled jobs. Maintenance reminders only show when the owner opens the app.
5. **Billing is simulated.** Plans, cards and charges are stored on the device. There is no Stripe and no App Store or Play Store purchase.
6. **Photos and documents are stored inside the device record** (pictures saved as text), with no file storage.
7. **No hosting.** Nothing is deployed. The server has never run with real users.

**Smaller issues found while reading the code**
- **Invitation and transfer links are written to the server log in production** (`server/src/accounts/routes.ts`, the two `console.log` lines for invitations and transfers). Anyone who can read the log can take over a home. The hardening work fixed this for sign-in codes but not for these.
- **The app shows raw error codes.** The server sends `{ error: 'auth_error', detail: '…' }` and `src/auth/client.ts` displays `error`. A wrong code shows "auth_error" instead of "That code is not right."
- **The session token is in AsyncStorage,** not the phone's secure storage. Moving it to `expo-secure-store` is a one-file change in `src/auth/session.ts`.
- **Single-machine only:** rate limits and sign-in codes are kept in memory, so the server can only run as one instance.
- **Sign in with Apple and Google** are shown as buttons but deliberately not connected.
- **No way to delete an account or export all of a person's data.** The master brief's safety rules require both.
- **The README is out of date.** It says there are "no accounts" and that the gateway "has no authentication." Both stopped being true with the hardening commit.
- **No `main` branch.** The default branch is `claude/home-digital-os-app-oi3pi0`. The old `claude/dwella-security-hardening` branch is fully contained in it and can be deleted.

## What needs to change to connect with Keyward

Listed in the build order from the master brief. Items marked **Decision** need an answer from Ryder before code is written.

### 1. Make the server the home of the record

- Move the shared tables to Postgres on Supabase: accounts, homes (today's "properties"), memberships, ownership periods, invitations, transfers and sessions. The only file that changes is `server/src/accounts/store.ts`; routes and rules stay the same.
- Add the master brief's Dwella tables: appliances (today's `HomeComponent`), maintenance completions, timeline and service history (`TimelineEvent`), documents, media and service requests. Keep `provenance` and `visibility` as real columns on every row.
- Move photos and documents to Supabase Storage, and keep only references in the rows.
- Have the app sync the record with the server. The on-device copy becomes a cache so offline use (in a basement, next to the water heater) still works. Bump the store version and migrate existing device records up to the server.
- Keep the schedule, health score and forecast computed on read. Don't store them in the database.
- Enforce permissions on the server for every record route through `permissionsFor()`, and add Supabase row-level security as a second lock.
- Move rate limits and sign-in codes to the database or another shared store, so the server can run more than once.

**Decision: the master brief lists "people" as a shared table.** Dwella has accounts and memberships but no separate people table. A people table makes sense if Keyward needs to track someone who has no login yet, such as a seller who never signs up. Memberships should also be on the shared list, because that is how both apps decide who can reach a home.

### 2. One account across both apps

- **Roles live at two levels.** Keyward's roles (client, agent, brokerage admin, owner) belong to the account. Dwella's roles (owner, admin, member, viewer, professional) belong to each home. Keep both: add account-level roles for Keyward, and keep property memberships for access to a home.
- **Add an agent link to a home.** Today an agent's only fit is "professional" access, which expires. Add either a new `agent` membership role (read the transferable record, no costs, no private notes) or a separate agent-to-home relationship that the owner can see and remove at any time.
- **Text sign-in.** Keyward expects texted codes through Twilio, while Dwella only sends email codes. Let `src/core/signinCodes.ts` take a phone number or an email, add a Twilio sender, and decide how a person who has used both is recognized as one account.
- **Connect an email provider** for codes, invitations and transfer links, and stop writing those links to the log.

**Decision: Supabase logins or Dwella's own sign-in?**
- The master brief says "Supabase for the database and logins." Dwella already has its own hardened code sign-in and sessions.
- Supabase's sign-in brings phone and email codes, Apple and Google sign-in, and row-level security tied to the signed-in user, but means replacing working, tested code.
- Keeping Dwella's sign-in means connecting Twilio and an email service ourselves, and passing the user's identity to Supabase on each request.
- Either works. Choose before the database move starts, because it decides what the sessions and accounts tables look like.

### 3. The closing-day handoff (Keyward to Dwella)

- **New server path:** Keyward, acting for the agent, creates a home or claims an existing one by address or public id, and opens it to the buyer.
- **The seller may not have Dwella.** Today a transfer requires the seller to be the owner in Dwella (`transfer_property` permission). The handoff needs a second route: a closing started by the agent that opens the buyer's ownership period. It must not create a duplicate home. Match on public id or normalized address first.
- **New record type for the seller's home story:** quirks, local favorites, the breaker map and a welcome note. It is transferable by design, labeled as written by the seller, and shown in Dwella on day one.
- **Agent branding on the home:** agent name, photo and brokerage, shown as "Set up for you by …". It belongs to the buyer's ownership period, not the building, so it disappears at the next sale.
- **Agent-gifted paid time:** add a `gift` subscription source to `src/core/billing.ts` that carries the agent and the length.
- **Buyer's first launch:** the claim screen (`app/claim.tsx`) becomes the real way in. Following the link signs them in, attaches the existing home, and lands them on a record that is already populated.

### 4. Selling later (Dwella to Keyward)

- **Make the transfer copy server-side and shareable.** `redactForTransfer()` already does the redaction. Serve its output from the server behind a link, quoted by public id, so Keyward can attach it to a listing.
- **"Verified" should mean something specific:**
  - The master brief says a well-kept record becomes a "verified home record."
  - Record Confidence (`src/core/engine/recordConfidence.ts`) already scores how much of the record is documented rather than estimated.
  - Use that score, plus entries backed by contractor close-outs, as the definition. Don't add a separate badge that hides an estimate.
- **The owner decides.** Starting a listing in Keyward asks the owner to share the record. Nothing passes automatically.

### 5. Keeping the agent in the loop

- Add a scheduled job runner on the server. It covers maintenance reminders, post-move check-ins, home anniversaries and weekly summaries, respecting quiet hours.
- Add push notifications to the app (`expo-notifications`) and email and text channels on the server.
- **What the agent sees has limits.** Anniversaries and check-ins tell the agent a moment happened. They never show the owner's costs, private notes or health score unless the owner shares them.

### 6. Billing, hosting and repository

- **Stripe** replaces the simulated billing for Dwella+, Care and agent gifts.

**Decision: payment rules inside the iOS app.** Selling a digital subscription inside an iOS app normally has to go through Apple's in-app purchase. `billing.ts` already expects `app_store` and `play_store` as sources. Decide whether Dwella+ is sold in the app, on the web through Stripe, or both, and check the current store rules before building it.

**Decision: where the server runs.** The master brief names Vercel. The web build of the app can go on Vercel. The Express server keeps limits and codes in memory and expects one long-running process, which doesn't fit Vercel's serverless functions as it stands. Either host the server somewhere that runs a normal Node process, or finish moving that state to the database first and then adapt it.

- **Repository:** create a `main` branch from `claude/home-digital-os-app-oi3pi0`, make it the default, and delete `claude/dwella-security-hardening`.

## Suggested order of work

1. Repository housekeeping: `main` branch, delete the stale branch, update the README.
2. Quick safety fixes: stop logging invitation and transfer links, show readable error messages, move the token to secure storage.
3. Make the two decisions on sign-in and server hosting.
4. Database: shared tables and Dwella tables on Supabase, the accounts store swapped over, and shared rate limits.
5. Record sync in the app, with file storage for photos and documents. Invitations and transfers then work end to end in the app.
6. Email and text delivery, plus push notifications and the scheduled job runner.
7. With Keyward connected to the same database: the closing-day handoff (home story, agent branding, gifted time), then the shareable verified record for selling.
8. Stripe billing.

## Rules for every Dwella session

- Never present an estimate as a fact. Provenance shows on every screen and reaches the contractor and the buyer.
- Remove private entries from a transfer entirely. Don't just blank their fields.
- One building, one record. Every path that attaches a person to a home must check for an existing record before creating one.
- Never put safety information behind the paywall, and never lock or delete a record when a plan ends.
- Permissions come from `permissionsFor()` on the server, never only from the screen.
- Run `npm test`, `npm run typecheck` and `cd server && npm run typecheck` after every change.
