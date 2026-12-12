Keyward and Dwella master brief
What this is
One company, two apps, one shared system. Keyward and Dwella follow a home and its people from the search through every year of ownership. Every Claude Code session for either app should start by reading this brief, then that app's own brief.
The two apps
• Keyward: a wellness companion for buying and selling a home, with the agent as the guide. Its promise is helping buyers and sellers feel calm, clear and confident about one of life's biggest decisions. Agents pay a monthly subscription; buyers and sellers use it free.
• Dwella: an AI-focused home maintenance app for the home someone owns now. It tracks appliances and systems, tells owners when maintenance is due, and keeps a trusted record of the home's history.
How they connect
• The home is the link. One home record lives in the shared database. Keyward uses it during the sale; Dwella uses it after move-in.
• One account across both apps for agents, buyers, sellers and homeowners.
• Closing day handoff: the buyer's Keyward journey becomes their Dwella home, set up and branded with the agent's name, including the seller's home story (quirks, local favorites, which breaker does what).
• Selling later: a well-kept Dwella record becomes a verified home record that helps the listing in Keyward.
• The agent stays in the loop: post-move check-ins and anniversaries keep the agent in touch with past clients.
Shared back end
• Server: built on Dwella's existing Express server, which already has accounts, sign-in codes, rate limits and home records that pass from one owner to the next. Keyward runs on the same server.
• Database: move from JSON files to Postgres on Supabase. Shared tables: accounts, people, homes, ownership. Keyward tables: agents, clients, journeys, check-ins. Dwella tables: appliances, maintenance tasks, service history, documents.
• Scheduled jobs: check-ins, reminders, maintenance alerts, weekly summaries and monthly home value updates, respecting quiet hours.
• Outside services: Stripe for billing, Twilio for texts and sign-in codes, an email service, RentCast for home values, an AI provider, and optional CRM sync.
• Safety: hardened sign-in, permissions so each person sees only their own data, encryption, daily backups, uptime alerts, and client data never sold.
Keyward plan
• Current state: a working artifact demo with buyer, seller and agent views. It saves client names and progress in artifact storage, which stops working outside Claude.
• First version: buy or sell choice with agent branding, My Numbers with the budget comfort zone, My Journey with "what's normal" notes, stress check-ins and the calm score, Path to Homeownership, the home value tracker, and a simple agent dashboard with spreadsheet import and CRM sync.
• Next steps: rebuild it as a Vite React app in Claude Code, publish it to its own GitHub repository and Vercel site, demo it to the two pilot agents, then connect it to the shared database and logins.
Dwella plan
• Current state: a working app with an Express server, accounts, sign-in codes, rate limits, tests, and home records that pass between owners. Data is still saved in JSON files, and a security hardening branch is waiting to be merged.
• First version: appliance and system tracking, maintenance reminders, AI help for home upkeep, and the home's history record, on a free plan with a paid tier.
• Next steps: merge the security work, move storage to Supabase starting with accounts and sign-in, publish it to its own GitHub repository and hosting, then build the closing day handoff from Keyward.
Pricing
• Keyward: free for buyers and sellers; agents pay monthly after a one-month free trial with a card upfront, plus an annual plan.
• Dwella: a free plan and a paid tier, with agents able to gift paid time at closing.
• Pilot agents: both get the same written deal, such as free use during the pilot and a locked founding price.
Folder setup
One master folder, dwella-keyward, holds a keyward folder and a dwella folder. Each app folder is its own private GitHub repository and holds this master brief plus its own app brief.
Build order
1.  Both apps: get each one running in its own folder and repository.
2.  Dwella: merge the security work and move storage to Supabase, designing the shared tables for both apps.
3.  Keyward: demo it to the two pilot agents, then connect it to the same database and logins.
4.  Both apps: build the closing day handoff and the verified home record for selling.
Tools
VS Code with Claude Code, private GitHub repositories, Vercel for hosting (the free plan while testing, Pro once charging customers), and Supabase for the database and logins.
Rules for every session
• Keep the calm, clear look and tone of both apps.
• Never break the shared home record or one-account sign-in.
• Run the tests after every change.
• Have an attorney confirm lender fees and agent-matching fees before charging for them.