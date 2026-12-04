# 🔧 Supabase setup — one-time, ~10 minutes

This turns Blue Crane Vistas Portal from a single-device notebook into a real
multi-user app with magic-link logins and role-based access.

Everything here is free for a complex your size.

---

## Step 1 — Create a Supabase project

1. Go to **https://supabase.com** and sign up (free). You can sign in with GitHub.
2. Click **New project**.
   - **Name:** `BlueCranePortal` (anything you like)
   - **Database password:** generate one and save it somewhere (you rarely need it)
   - **Region:** pick the one closest to your complex
3. Wait ~2 minutes for it to provision.

## Step 2 — Create the database

1. In your project, open **SQL Editor** (left sidebar) → **New query**.
2. Paste the contents of **`01_schema.sql`** → click **Run**.
3. New query again → paste **`02_policies.sql`** → **Run**.
4. (Optional) New query → paste **`03_seed.sql`** → **Run** for 3 example units.

### Migrations (run each once, in order, as the app grows)
The app is built in phases. When you pull a new phase, run its migration
in the SQL Editor the same way:

- **`04_phase1_layouts.sql`** — Unit Layouts + a layout link on Units.
  (Includes 5 starter layouts; edit or remove them in the app.)
- **`05_phase2_owners_tenants.sql`** — Owners & Tenants registry tables
  (many per unit; full contact fields, "since" dates, is-occupant,
  active/left-on history, and tenant lease-with owner/agency).
- **`06_phase3_occupants_pets.sql`** — Occupants (household members, with
  relationship + related owner/tenant) and Pets (type/breed/gender/colour/
  sterilised; photo reserved for Phase 4). Owners/tenants flagged
  "is occupant" are auto-listed as occupants in the app (not duplicated).
- **`07_phase4_photos.sql`** — Unit photos (many per unit), plus RLS so
  trustees manage all photos and owners manage their own unit's photos.
  **Also requires the Storage bucket setup in Step 6 above.**
- **`09_phase5_resident_permissions.sql`** — role-based resident editing:
  owners can edit their unit's owners/tenants/occupants/pets/photos (active);
  tenants can edit tenants/occupants/pets and view photos (no owner data);
  gardeners/service providers view unit basics + photos only. Residents
  only ever see ACTIVE records; trustees keep full access incl. history.
- **`10a_add_occupant_role.sql`** — adds the 6th login role `occupant`.
  **Run this FIRST, on its own, and let it finish**, before the next file.
- **`10_phase_t1_tickets.sql`** — the Ticket system data model: ticket
  types (trustee-managed), tickets (status + assigned role), a feedback
  conversation, ticket & feedback photos, and all their RLS. Run this
  **after** `10a`. (The old `requests` tables are removed in Phase T2.)
- **`11_phase_t2_drop_requests.sql`** — removes the old `requests` /
  `request_log` tables now that the app uses Tickets. Run this **after**
  the Phase T2 app is deployed and you've confirmed tickets work.
- **`12_fix_assignee_ticket_visibility.sql`** — fix so gardeners /
  service providers can see tickets assigned to their role (the old check
  referenced the dropped `requests` table). Run this once.
- **`13_conduct_rules.sql`** — a `documents` table holding the current
  conduct-rules PDF reference. Trustees upload/replace it; every signed-in
  user can read it on the new "Conduct rules" screen.
- **`14_communal_areas.sql`** — Communal entities: a managed type list
  (Road/Gate/Grass/Flower Bed/Lamp pole), the areas themselves (code, type,
  name, description), and their photos. Trustees maintain; all users read.
- **`15_ticket_communal_area.sql`** — lets a ticket be about a Unit OR a
  Communal entity: makes `tickets.unit_id` nullable, adds `communal_area_id`,
  a CHECK enforcing exactly one of the two, and updates ticket visibility
  so communal-area tickets reach trustees, the logger, and the routed role.

- **`17_units_number_integer.sql`** — makes the unit number a whole number
  (so units sort 1, 2, 3 ... 10 instead of alphabetically). Stops with a
  clear message, changing nothing, if any unit number is not a plain number
  or two units would end up with the same number.

- **`18_registries_trustees_gardeners_providers.sql`** — three new
  registries: Trustees (linked to one unit), Gardeners and Service providers
  (person or company). Visible to and editable by trustees only. Each has an
  optional link to a login user, used by a later update.

- **`19_owners_many_units.sql`** — owners become one record per PERSON,
  linked to each unit they own (`unit_owners`), with owner-since, "lives
  here" (occupant) and active/left-on held per unit. An owner can be the
  occupant of only one unit. Existing owners convert automatically (same
  ids); a safety check stops the script, changing nothing, if any row fails
  to carry over. Run it straight after deploying the matching app update.

- **`20_user_registry_link.sql`** — each login user is linked to ONE
  registry record matching their role (trustee, owner, tenant, occupant,
  gardener, service provider); their units come from that record. Unit
  membership for security rules is now worked out from the registry. Also:
  only trustees can change a user's role or status (previously a user could
  change their own via the API), and the last trustee cannot be demoted.
  After running it, add yourself on the Trustees registry and link your own
  user to that record on the Users screen.

- **`21_keep_alive.sql`** — a one-row `keep_alive` table that the
  scheduled workflow `.github/workflows/keep-alive.yml` reads once a day, so
  the free Supabase project never pauses for inactivity. Run it once.

- **`22_ticket_type_description.sql`** — adds an optional description to
  each ticket type (edited on the Ticket types screen).

- **`23_communal_entity_type_description.sql`** — adds an optional
  description to each communal entity type.

- **`24_ticket_status_descriptions.sql`** — a description for each of the
  seven fixed ticket statuses, edited on the Ticket statuses screen and shown
  as a hint wherever a status appears. Starter descriptions are filled in;
  re-running never overwrites your edits. Statuses can't be added or removed.

- **`25_deactivate_users.sql`** — lets a trustee deactivate / reactivate a
  user (Users screen). Adds `profiles.deactivated_at`; a deactivated trustee
  loses trustee powers at once; nobody can deactivate themselves or the last
  active trustee. Needs the `manage-users` Edge Function below.

- **`26_user_activity_log.sql`** — the User activity log. Every sign-in is
  recorded by a database trigger on `auth.users` (table `user_activity`,
  trustee-read-only). Also fills in each user's most recent sign-in so the
  Users screen's "Last log in" column starts populated.

- **`27_drop_type_sort_order.sql`** — removes the unused "Sort order" from
  communal entity types and ticket types (both are always listed A–Z). Run it
  only after the matching app update is live.

- **`28_communal_entity_groupings.sql`** — Communal entity groupings (name +
  description) and an optional grouping on each communal entity type.

- **`29_projects.sql`** — Projects (trustee-only): project statuses list,
  projects, their links to units / communal entities / service providers, and
  an optional project on each ticket. Starter statuses are added once.

- **`30_ten_year_plan.sql`** — the 10 Year Plan (trustee-only): plan statuses,
  plan items (name, description, year, budget, optional grouping, status) and
  their linked projects. Starter statuses are added once.

- **`31_plan_item_type.sql`** — an optional communal entity type on each
  10 Year Plan item (must match the item's grouping).

- **`32_ticket_relates_to.sql`** — a ticket relates to a unit, a communal
  entity, or neither (never both). Any approved, active user may log a ticket
  in their own name (before, non-trustees could only log for their own unit).

- **`33_ticket_reassign.sql`** — Reassign as its own action (`reassign_ticket`),
  and Busy-on-feedback (`mark_ticket_busy`), both working for whoever holds the
  ticket, not only trustees.

- **`34_feedback_keeps_parked.sql`** — posting feedback only moves a ticket to
  Busy from Sent or Waiting; a Parked ticket stays Parked.

- **`35_gardening_report.sql`** — the Gardening Report: gardening tasks list,
  report lines (date, task, description, gardeners, units, communal entities),
  comments, and the rules for who may add / change / delete lines. Starter
  tasks are added once.

- **`36_garden_whats_new.sql`** — "what's new" on the Gardening Report: remembers
  each user's last visit and which line comments they've read (🆕 lines,
  "💬 new" comments, Dashboard box).

- **`37_ticket_assigned_user.sql`** — optional "Assigned user" on tickets, next to
  the assigned role. Cleared when the role changes; role holders can take it
  themselves; trustees can assign anybody in the role.

- **`38_ticket_assign_rules.sql`** — tighter Reassign / Assign user rules: only a
  trustee or the assigned user can reassign; no reassigning while Parked; no unit
  roles for tickets without a unit; no assigning on Complete / Cancelled tickets.

- **`39_dashboard_news.sql`** — Dashboard "what's new": when tickets arrive in a
  role (`tickets.arrived_at`), which tickets each user has opened, new comments on
  tickets they have a stake in, and (trustees) new sign-ins / AI questions since
  they last opened those screens.

- **`40_helper_trustees.sql`** — "Helper trustee" flag on Trustee registry records
  (`trustees.is_helper`). Helpers are full trustees; the app shows a 🤝 Helper badge.
  Run this before editing a trustee after the update.

- **`41_feedback_author_names.sql`** — saves the author's name with each ticket
  history entry and the logger's name with each ticket, so everyone (not only
  trustees) sees names. Each entry is stamped with the signed-in user who did it.

- **`42_ticket_due_date.sql`** — optional due date on tickets. Not on drafts; only
  trustees set / change / remove it (`set_ticket_due_date`), with a 📅 history note.

- **`43_ticket_entity_type.sql`** — a communal-entity ticket can stop at the entity
  TYPE (`tickets.communal_type_id`); the specific entity is optional. Existing
  tickets get their entity's type filled in.

- **`44_private_storage_and_documents.sql`** — makes the `photos` storage folder
  **private** (files open through temporary links, only for people who may see the
  record) and lets ticket feedback carry documents (PDF, Word, Excel; name, type and
  size are stored). Run it right after the matching app update is live.

- **`45_activity_app_open.sql`** — records "Opened the app" in User activity once
  per person per day (if nothing else was recorded that day), and the "Last Usage
  Day" for the Users screen.

- **`46_audit_user_admin_and_tickets.sql`** — User activity records trustee user
  admin (created, linked / approved, role / status, name, email, password,
  deactivated, reactivated); tickets get automatic history notes (sent, status
  changes, details updated, photos added / removed). Update the `manage-users`
  Edge Function too.

- **`47_audits.sql`** — Audits: templates (sections + ordered questions), one audit
  per ticket (questions copied onto the ticket), answering, completing and reopening,
  and private audit photos.

- **`48_audit_link_full_trustees.sql`** — only full trustees (not helper trustees)
  can link, change or remove a ticket's audit.

### `manage-users` Edge Function (Add user / Deactivate)

The Users screen's **+ Add user**, **Deactivate** and **Reactivate** buttons
need admin rights that must never be in the public app, so they run in an
Edge Function. No secrets to add — Supabase provides its own keys.

1. **Edge Functions → Create a new function**
2. Name it exactly **`manage-users`**
3. Paste the entire contents of `supabase/functions/manage-users/index.ts`
4. Click **Deploy**.

Only an active trustee can call it; it checks this itself.

**Updating it later:** when a new version of `index.ts` is released, open
**Edge Functions → manage-users → Code**, replace everything with the new
file, and click **Deploy** again.

## Step 7 — "Ask the rules" AI assistant (Edge Function)

The Conduct Rules screen has an AI assistant that answers residents'
questions from the uploaded rules PDF. It needs one Edge Function.

1. Add your OpenAI key as a secret (once):
   **Edge Functions → Secrets** → add `OPENAI_API_KEY` = your `sk-...` key.
2. **Edge Functions → Create a new function**:
   - Name it exactly **`ask-rules`**
   - Paste the entire contents of
     `supabase/functions/ask-rules/index.ts`
   - Click **Deploy**.
3. Upload the conduct-rules PDF on the app's **Conduct rules** screen (if
   not already done). The assistant reads whatever PDF is current.

That's it — residents can now type questions on the Conduct rules screen.

### Question history (migration 16)
Run **`16_rule_questions.sql`** so each AI question + answer is saved:
a user sees their own history on the "Ask the Rules" screen; trustees can
review engagement across all users.

If each run says *Success. No rows returned*, you're good.

## Step 3 — Turn on email login (magic link + password)

1. Left sidebar → **Authentication** → **Providers**.
2. Make sure **Email** is enabled.
3. Under email settings, **enable "Magic Link"**. Leave the standard
   **email + password** option enabled too — the app offers BOTH:
   - **Magic link** — passwordless, a one-time link by email
   - **Password** — residents who prefer a password can set one from
     their account menu (after a first magic-link sign-in), and there's
     a **Forgot password** reset flow.
   You do NOT need any extra setting for passwords — email/password is on
   by default in Supabase.
4. Left sidebar → **Authentication → URL Configuration**:
   - Set **Site URL** to your live app, e.g.
     `https://dawidjsmit.github.io/BlueCranePortal/`
   - Add the same URL under **Redirect URLs**.
   (This is what makes both the magic link AND the password-reset link
   bring people back to your app.)

## Step 4 — Get your two public keys

1. Left sidebar → **Project Settings** (gear) → **API**.
2. Copy these two values:
   - **Project URL** → looks like `https://abcdxyz.supabase.co`
   - **anon public** key → a long string starting `eyJ...`

> These two are **safe to put in frontend code** — that's exactly what
> the "anon public" key is designed for. Your data is protected by the
> RLS policies, not by hiding this key.

3. Paste them into **`config.js`** in the project root (see that file's
   comments). Commit + push, and your live app will connect.

## Step 5 — Make yourself the first trustee

Because everyone starts as a *pending owner*, you need to promote your
own account once, manually:

1. Open your live app and **sign in with your email** (magic link).
2. Back in Supabase → **SQL Editor**, run (use your real email):

   ```sql
   update profiles
   set role = 'trustee', status = 'approved'
   where email = 'you@example.com';
   ```

3. Refresh the app — you now have the full trustee dashboard, including
   the screen to approve everyone else and link them to units.

## Step 6 — Storage for photos (needed for Phase 4)

Photos (unit photos, pet photos, layout drawings) are files, so they live
in **Supabase Storage**. The easiest way — no clicking through policy
screens — is just two SQL runs:

1. Open the **SQL Editor** (the same place you ran the other migrations).
2. New query → paste all of **`08_storage_policies.sql`** → **Run**.
   (This creates the public `photos` bucket **and** its three access
   policies in one go.)
3. New query → paste all of **`07_phase4_photos.sql`** → **Run**.
   (This creates the `unit_photos` table + the finer "owners manage their
   own unit's photos" rules.)

That's it — the app's upload/delete buttons will now work. You can confirm
the bucket exists under **Storage** in the sidebar.

> Why two files? `08` sets up the file **storage** (where images live);
> `07` sets up the **database** records that link photos to units. The app
> layer + `07`'s policies enforce the finer rule (trustees manage all
> photos; owners manage their own unit's).

---

## 🔐 How "who sees what" is enforced

| Role | Sees |
|---|---|
| **trustee** | everything; approves accounts; assigns work |
| **owner / tenant** | only their own unit(s) + requests |
| **gardener / service_provider** | only requests assigned to them |

These rules live in `02_policies.sql` as **Row-Level Security**. They are
enforced by the database — a tenant literally cannot fetch another unit's
rows, even with a modified app.

## 👥 Two ways to onboard people

- **They self-serve:** share the app link. They sign in with their email,
  which creates a *pending* account. You approve + link them to a unit.
- **You create them:** from the trustee screen you can pre-create a person
  and link them to a unit, then share the link so they sign in.
