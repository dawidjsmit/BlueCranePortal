# Blue Crane Vistas Portal — System Specification

> A snapshot of the system as currently built. Compiled from the codebase,
> not from memory. Use it as the reference document for the application and,
> if ever needed, as the blueprint to rebuild it.

---

## 1. Overview

**Blue Crane Vistas Portal** is a web application for a residential complex
(a sectional-title scheme). It replaces ad-hoc per-unit WhatsApp chats with a
single, centralised, trackable system where a trustee manages the unit
registry and residents log and track tickets.

- **Front end:** a static single-page app (plain HTML + CSS + vanilla
  JavaScript — no build step). Hosted on **GitHub Pages**.
- **Back end:** **Supabase** (hosted PostgreSQL + Auth + Storage). The browser
  talks to Supabase directly using the public "anon" key; all access control
  is enforced by **Row-Level Security (RLS)** in the database.
- **Auth:** passwordless **magic link** or **email + password** (optional,
  with a reset flow).

### Files
| File | Purpose |
|------|---------|
| `index.html` | Page structure, auth screens, all modals |
| `styles.css` | Styling (responsive, tablet + desktop) |
| `app.js` | All application logic (auth, routing, role-aware views, data access) |
| `config.js` | Public Supabase URL + anon key |
| `assets/logo.svg` | Blue crane logo (used in header, login, favicon) |
| `supabase/*.sql` | Database migrations (run in order) |
| `supabase/SETUP.md` | One-time setup guide |

---

## 2. Roles

Six login roles (enum `app_role`):

| Role | Purpose |
|------|---------|
| `trustee` | Full administrator — sees and does everything |
| `owner` | Owner of one or more units |
| `tenant` | Tenant (contract signer) of one or more units |
| `occupant` | A household member who logs in |
| `gardener` | Service worker; sees tickets routed to the gardener role |
| `service_provider` | External provider; sees tickets routed to their role |

**Account lifecycle** (enum `account_status`): `pending → approved → rejected`.
New sign-ups start `pending`; a trustee approves them and links them to a unit.
The first trustee is promoted manually once via SQL.

**Logging a ticket:** the user picks what it relates to: a unit ("Unit 01"…),
a communal entity (type then entity), or neither (shown as "General"). Never
both (check `ticket_target_at_most_one`, migration 32). Any approved, active
user may log a ticket in their own name.

**Ticket window:** a **Reassign** box (trustees, or whoever holds the assigned
role) sends the ticket to another role via RPC `reassign_ticket` (adds a
"Reassigned from X to Y" note to the history, status Waiting). Below it,
**Feedback**: the composer (text + optional photo + Post feedback in one box),
then the history newest first. Posting as the holder marks the ticket Busy
(RPC `mark_ticket_busy`) only from Sent or Waiting; Parked stays Parked. Trustees
reopen a Parked / Complete / Cancelled ticket with ▶️ Mark Busy. "This ticket relates to" is picked with icon tiles.

**Dashboard** (everyone starts here; every card is clickable):
- 🌱 What's new on the Gardening Report (trustees, gardeners; only when there is news).
- 🎟️ What's new on tickets (only when there is news): 🆕 tickets that arrived in my
  Needs my Feedback since I last opened them (`tickets.arrived_at` vs `ticket_seen`),
  and 💬 tickets with new comments by others that I have a stake in (logged by me or
  assigned to me as user; trustees: any ticket). Opening a ticket clears it (`mark_ticket_seen`).
  Nothing before the user's baseline counts (`user_news_baseline`). RPC `ticket_news`.
- Cards: Needs my feedback → Needs my Feedback; (trustees) Active tickets (Sent/Busy/Waiting)
  and Parked tickets → All Tickets filtered; My drafts → My Tickets filtered on Create.
  Drafts never count as active or parked. Trustees also: New activity → User activity,
  New AI questions → AI engagement (since last opened; `screen_news`, `mark_screen_seen`).

**Needs my Feedback** (also the Dashboard count): tickets with status Sent, Busy or
Waiting, in a role the user holds, and either assigned to them or not yet assigned
to anybody. Parked tickets and tickets taken by someone else in the role are left out.

**Communal-entity tickets** (migration 43): the entity type is required
(`tickets.communal_type_id`), the specific entity optional (`communal_area_id`;
"Not specified" means the whole type). Choosing an entity fills in its type. Filters
by grouping / type include type-only tickets.

**File storage** (migration 44): the `photos` bucket is private. The app shows files
through temporary signed links (6 hours, refreshed automatically). A file can only be
opened if the matching record (unit photo, pet, layout, communal photo, conduct rules
document, ticket photo, feedback attachment) is visible to the user.
**Feedback attachments:** a photo (resized as before) or a document (PDF, DOC, DOCX,
XLS, XLSX; up to 10 MB). PDFs show a first-page preview (pdf.js, loaded on demand;
falls back to a file card); Word / Excel show a file card. Other screens: photos only.

**Ticket list screens share one design** (All Tickets, My Tickets, Needs my Feedback):
icon status chips, search + sort, ⚙️ filters panel; each screen remembers its own
filters. My Tickets adds a 📝 Draft chip; Needs my Feedback only shows Sent / Busy /
Waiting chips. The grids have no delete column: trustees delete from the ticket
window (🗑️ next to the status icons, with an "are you sure?" confirmation).

**All Tickets filters:** never shows drafts (they are on My Tickets). Icon status chips
with counts (📋 All, ⚡ Active, 📨 Sent, ▶️ Busy, ⏳ Waiting, ⏸️ Parked, ✅ Complete,
❌ Cancelled; name in the tooltip), then search + sort + a ⚙️ Filters button that
opens all other filters (collapsed by default); search (heading, description, unit / entity,
type, status, assigned user, role, logged by); Assigned to Role; Assigned user (Anyone,
Me, Nobody yet, a person); Overdue only; Sort (newest, oldest, due soonest). More
filters (folded away on phones): Relates to (General / a unit + which / a communal
entity + grouping or type); Type; Logged from–to; Project (or none). "Showing X of Y"
and Clear filters when filtering. Filters are remembered while moving around; the
Dashboard cards start from clean filters with their status.

**Ticket grids (condensed):** three stacked columns — (1) heading in bold with the
relates-to lines (General / Unit 26 / Group – Type, then Code – Name);
(2) type, 👥 role, 👤 assigned user, 📅 due date (red when overdue); (3) logged date,
logged by (not on My Tickets), status. Then the trustee 🗑️.
Previously: All Tickets, My Tickets and Needs my Feedback used the same grid
(Logged, Heading, Relates to [General / Unit / Communal Entity, detail below], Type, Assigned to Role, Logged by, Status), each in
one panel. My Tickets: latest first, status quick filters (Create shown as
"Draft"), and text search. **Ticket view:** heading, status + type, status hint,
relates-to, description, then small lines for Logged by / date and Assigned to
Role / Assigned user. Draft actions: 📷 ✏️ 🗑️ and a green ➤ (Submit & send,
which closes the window). Buttons with a title show a tooltip on hover, focus,
or long-press on touch screens.

**Assigned user** (migration 37): optional `tickets.assigned_user_id` / `assigned_user_name`
next to `assigned_role` (which still drives visibility and handling). Cleared
whenever the role changes (trigger). Someone holding the role can assign it to
themselves only (or unassign themselves); a trustee can assign anybody in the role
(`ticket_role_users`) at any time. Only via RPC `assign_ticket_user`, which adds a
👤 note to the history.

**Reassign / assign rules** (migration 38): only a trustee or the ticket's assigned
user (still in the role) can reassign it to another role, and only while Sent, Busy
or Waiting. Tickets without a unit can't go to Owner, Tenant or Occupant.
Assigning a user is blocked on Complete and Cancelled tickets. Anyone in the role
may still take a ticket for themselves, also from someone else.

**Ticket status changes (trustees):** Parked → Busy or Cancelled; Cancelled → Busy;
Complete → Busy; otherwise → Complete, Cancelled or Parked.

**Gardening Report** (menu group "Daily Working"; trustees and gardeners) — report
lines: action date, gardening task (`gardening_tasks`, Admin → Gardening tasks),
optional description, 1+ gardeners, 0+ units, 0+ communal entities, comments.
Adding: tick several tasks to create one line per task with the same date and
selections; "Same as my last report" and 📋 copy speed this up. No future dates;
a past date is marked "captured late". Gardeners can edit/delete only today's
on-time lines (date fixed); trustees any. Trustees and gardeners comment; authors
edit their own comments. Writes go through RPCs `save_garden_reports` /
`delete_garden_report`; lists via `garden_lookups` (migration 35).
What's new (migration 36): per user, `garden_seen` (first / last visit) and
`garden_report_seen` (comments read per line). Opening the screen
(`garden_open_screen`) shows "since your last visit" counts and 🆕 on lines added
by others since then; lines with unread comments by others show "💬 new" until
opened (`garden_mark_report_seen`). The Dashboard shows a box when there is
something new (`garden_whats_new`).

**Helper trustee limits** (app only): helpers don't see the Registry and Admin menus
(the screens redirect to the Dashboard if reached another way), nor the Dashboard's
New activity and New AI questions tiles. Everything else is as for trustees.
`me.is_helper` comes from `is_helper_trustee()` at sign-in.

**Audit trail** (migration 46): User activity also records trustee user-admin
actions as an entry for the trustee about the user (`target_profile_id`, `details`):
created (Edge Function), linked / approved (`link_user_to_record`), role / status,
name, email, deactivated, reactivated (profile trigger), password set (Edge
Function). Filtering on a user shows their own activity and what was done to them.
Ticket history gets automatic notes once sent (trigger): 📨 submitted and sent,
🚦 manual status changes, ✏️ details updated (fields), 📷 photo added / removed,
👤 assigned user cleared on a role change. Trustees deleting a ticket is recorded
in User activity (🗑️ Deleted ticket, with heading, relates to, status, logger, date).

**Audits** (migration 47, phase 1): Admin → Audit templates (trustees; hidden from
helpers): name, description, applies to (units / communal entities / either, optionally
one grouping or type), sections and ordered questions (Yes/No/N.A., Pass/Fail/N.A.,
rating 1–5, number, short text, choice, date; required; comment; photo / photo
required). A full trustee (not a helper; migration 48) links one template to a ticket about a unit or a specific
communal entity (Log a ticket / Edit details); the questions are copied
(`ticket_audits`, `ticket_audit_items`). Trustees and gardeners / service providers
holding the ticket's role see and answer it while the ticket is sent and open;
owners, tenants and occupants don't see audits. Complete locks it (required answers
and photos checked); trustees can reopen. 📋 history notes for linked, removed,
completed, reopened.

**Ticket history names** (migration 41): each history entry stores `author_name`
(and `author_id` / `author_role` are always the signed-in user who did it, by
trigger), and each ticket stores `logged_by_name`. History shows the name (never
"You"), then the role, then 🤝 for helper trustees.

**Due date** (migration 42): optional `tickets.due_date`. Not on drafts; only
trustees set, change or remove it, via RPC `set_ticket_due_date` (adds a 📅 history
note; direct edits refused by trigger). Shown on the ticket view's status line
(right) and as a Due Date column before Status on All Tickets, My Tickets and Needs
my Feedback. Overdue (Sent / Busy / Waiting and due before today) is shown in red.

**Helper trustees** (migration 40): a tick box on the Trustee registry record
(`trustees.is_helper`). A helper is a full trustee with identical access; the app
only shows a 🤝 icon next to their name: Trustees list, Users screen, ticket feedback history,
the ticket's assigned user, and every list where a trustee is chosen (assign user,
project Run by, Add / Edit user record pickers, User activity filter), plus the
project Run by display. `helper_trustee_ids()` tells the app who is a helper;
`is_helper_trustee()` is ready for any future limits.

**Adding users:** a trustee can create a login on the Users screen
(**+ Add user**: role, an unlinked registry record, name, email, password of at
least 6 characters). The user is approved and linked straight away. This runs
in the `manage-users` Edge Function (service role stays server-side).

**Editing a user** (✏️): full name, sign-in email, role and registry record.
An email change goes through `manage-users` (`update_email`): Supabase Auth
email is changed immediately without a confirmation email, `profiles.email`
is kept in step, password and sessions are unaffected. The registry record's
own email is maintained separately.

**Set a password** (🔑 on the Users screen, trustees, not on your own row): sets the
user's password to a value the trustee chooses (at least 6 characters), via
`manage-users` (`set_password`). For people who can't use the magic link.

**Deactivation:** a trustee can deactivate a user (`profiles.deactivated_at`
set + Supabase Auth ban), and reactivate them later. A deactivated user cannot
sign in, sees an "Account deactivated" screen if a session is still open, and
a deactivated trustee loses `is_trustee()` at once. An already-issued access
token can stay valid until it expires (up to ~1 hour). Guards (trigger
`profiles_guard_role_status`): only trustees change role/status/active state,
no self-deactivation, never the last active trustee.

---

## 3. Data model

### Core / registry

- **profiles** — one row per login user: `id` (= auth user), `email`,
  `full_name`, `phone`, `role` (`app_role`), `status` (`account_status`).
  Auto-created on first sign-in by a trigger.
- **units** — `number` (unique whole number, >= 1), `notes`, `layout_id` → `unit_layouts`.
- **unit_layouts** — `code` (unique), `description`, `drawing_path` (image in
  Storage). ~5 house layouts; a maintenance screen shows which units use each.
- **User ↔ registry link** — each login user is linked to exactly one registry
  record for their role (`trustees`, `owners`, `tenants`, `occupants`,
  `gardeners`, `service_providers`; the record's `profile_id` = the user). A
  user's units are derived from that record (trustee: its unit; owner: its
  active unit links; tenant/occupant: its unit; gardener / service provider:
  none). Linking is done by the trustee-only `link_user_to_record()` function.
- **unit_members** — legacy hand-made user↔unit links; kept only where the
  registry doesn't yet cover a user.

### People per unit (many per unit; separate from login users)

- **owners** — one row per PERSON: `first_name`, `last_name`, `cell`, `email`,
  optional `profile_id` (login link).
- **unit_owners** — links an owner to each unit they own: `owner_since`,
  `is_occupant`, `active`, `left_on`. An owner is the occupant of at most one
  unit (while active); an owner appears on a given unit at most once.
- **tenants** — same personal fields plus `tenant_since`, `lease_with`
  (`owner`/`agency`), `agency_name`/`agency_cell`/`agency_email`,
  `active`, `left_on`, optional `profile_id`.
- **occupants** — household members: personal fields, `occupant_since`,
  `relationship` (`spouse`/`child`/`live_in_employee`/`other`),
  `related_owner_id`, `related_tenant_id`, `active`, `left_on`,
  optional `profile_id`.
- **pets** — `name`, `pet_type` (`dog`/`cat`/`other`+`type_other`), `breed`,
  `gender`, `colour`, `sterilised`, `photo_path`; a polymorphic holder
  (`holder_kind` = owner/tenant/occupant + `holder_id`).

**Occupant auto-listing:** owners/tenants flagged `is_occupant` are shown in a
unit's Occupants list by combining lists (computed, not duplicated). The
`occupants` table holds only the *other* household members.

### Trustee-only registries
- **trustees** — name, surname, cell, linked unit (at most one), service start/end, optional `profile_id`.
- **gardeners** — name, surname, gender, ID number, date of birth, cell, email, service start/end, optional `profile_id`.
- **service_providers** — person or company (name + surname, or company name + contact person), phone, email, service start/end, optional `profile_id`.
A service end date that is empty means current. Readable and writable by trustees only (they hold personal data such as ID numbers).

### Photos (Supabase Storage bucket `photos`)

- **unit_photos** — many per unit (`storage_path`, `caption`, `uploaded_by`).
- `unit_layouts.drawing_path`, `pets.photo_path` — single images.

### Tickets (the request workflow)

- **ticket_types** — trustee-managed list (`name`, `description`, `sort_order`, `active`).
  Seeded: Question, Problem, Request, Complaint, Maintenance.
- **tickets** — `unit_id`, `type_id`, `logged_by` (+`logged_by_role`),
  `heading`, `description`, `status` (`ticket_status`), `assigned_role`
  (`app_role`), `created_at`, `updated_at`.
- **ticket_feedback** — the conversation: `author_id`, `author_role`, `body`,
  `created_at`.
- **ticket_photos** — images on a ticket (added while draft, by logger/trustee).
- **feedback_photos** — evidence images attached to a feedback entry.

Ticket status enum: `create · sent · busy · waiting · complete · cancelled · parked`.
The statuses are fixed (the workflow and security rules depend on them).
`ticket_status_info` holds a trustee-editable description per status, shown as
a hint wherever a status appears.

---

> Naming: screens say "Communal entity"; the database still uses the original
> names (`communal_areas`, `communal_area_types`, `communal_area_photos`,
> `tickets.communal_area_id`). This is intentional — renaming tables adds risk
> with no benefit to users.

## 4. Permissions (enforced by RLS + mirrored in the UI)

For a user acting on a unit **they are linked to**:

| Data | Trustee | Owner | Tenant | Occupant | Gardener / Service Provider |
|------|---------|-------|--------|----------|------------------------------|
| Unit basics (nr/notes/layout) | edit | view | view | view | view |
| Unit photos | all | upload/delete | view | view | view |
| Owner details | all | edit (active) | none | none | none |
| Tenant details | all | edit (active) | edit (active) | — | none |
| Occupants | all | edit (active) | edit (active) | — | none |
| Pets | all | edit | edit | — | none |

- **Residents see only ACTIVE records**; trustees see history (inactive too).
- **Tenants** never see owner data; their pet "belongs to" list excludes owners.
- **Linked-users** section is visible to **owners + trustees** only.
- **Gardeners / service providers** see a unit's **basics + photos** only, and
  only for units where they have a ticket assigned to their role.

Key DB helper functions: `is_trustee()`, `is_unit_member()`, `is_unit_owner()`,
`is_unit_tenant()`, `is_unit_assignee()`, `has_unit_role()`, `can_see_ticket()`.

---

## 5. Ticket workflow

**Who can log:** trustee, owner, tenant, occupant, gardener, service_provider.

**Fields:** unit, type (managed list), logged-by (current user), heading,
detailed description, 0+ photos, status, assigned-to role, feedback thread.

**Lifecycle:**
1. **Create** — a draft owned by the logger; only they see it. They may edit,
   add/remove photos, or delete it.
2. **Submit & send** → status **Sent**, `assigned_role` = `trustee`.
3. After submit, only **trustees** edit ticket details; everyone who can see
   it may add **feedback**.
4. **Feedback** = a conversation (author, role, time, text, optional photo),
   addable by anyone who can see the ticket.
5. **Routing** — a trustee, or a user holding the ticket's current
   `assigned_role`, may optionally **"send to"** another role.

**Status automation:**
- A user **in the assigned role** posts feedback **without** rerouting → **Busy**.
- Ticket **rerouted** to another role → **Waiting** (+ `assigned_role` changes).
- **Trustees only** set **Complete / Cancelled / Parked**.

**Ticket visibility:**
- Trustee: all tickets.
- Owner/tenant/occupant: all tickets on units they belong to.
- Gardener/service provider: a ticket **only while assigned to their role**.
- Logger: always their own.
- "**Needs my feedback**" = tickets currently assigned to a role the user holds.

---

## 6. Screens

**All users:** Dashboard, Tickets. Residents also get **My unit(s)**.

**Trustee-only tabs:** Units, Owners, Tenants, Occupants, Pets, Layouts,
Ticket types, Users.

- **Dashboard** — counts + "Needs my feedback" list.
- **Tickets** — grouped: my drafts, needs my feedback, other tickets; opens a
  ticket detail with photos, status controls, and the feedback conversation.
- **Units** → **unit detail**: basics, photos, owners, tenants, occupants,
  pets, and (owners/trustees) linked users. Global **Owners/Tenants/Occupants/
  Pets** tabs list across all units with a clickable chip back to the unit.
- **Layouts / Ticket types / Users** — trustee maintenance screens.
- **Projects** (Registry, trustee-only) — name, description, created (automatic),
  start date, optional due and finish dates, status (`project_statuses`, managed on
  **Project statuses** under Admin like ticket types), optional run-by trustee.
  Links: units (`project_units`), communal entities (`project_areas`), service
  providers (`project_providers`) — saved together via RPC `save_project`.
  A ticket can belong to one project (`tickets.project_id`), set from the project
  screen or the ticket's Edit details; only trustees can change it (trigger
  `tickets_guard_project`). List filter: status.
- **10 Year Plan** (Registry, trustee-only) — plan items (`plan_items`: name,
  description, year, budget, actual spend, optional grouping, optional
  communal entity type (`type_id`, must belong to the grouping; shown on the tile above the name), status from `plan_statuses`, managed
  on **Plan statuses** under Admin) with zero or more projects (`plan_item_projects`,
  saved via RPC `save_plan_item`). Shown as a matrix: rows = groupings (A–Z, then
  "No grouping"), columns = 10 years starting this year (Earlier/Later to shift),
  budget total and actual spend total per year. An item's year can be changed freely; the intended
  practice (not enforced) is to mark an unachieved item Postponed and add a new
  item in a later year.
- Communal entities list shows the type as "Grouping – Type"; the project form's
  entity tick boxes show "Grouping – Type – Code – Name".
- **Communal entity groupings** (Admin) — name + description (`communal_area_groups`).
  Each communal entity type may have one grouping (`communal_area_types.group_id`);
  the types screen has a Grouping column and filter. Every type picker shows
  "Grouping – Type", ordered by grouping then type (ungrouped types last).
- **Users** — list (pending, active, deactivated), approve & link, **+ Add
  user**, Deactivate / Reactivate (in-app confirmation), Last log in column with
  a 📜 shortcut to that user's activity.
- **User activity** (Admin) — log of sign-ins, latest first; defaults to the
  last 7 days; filters: date from, date to, user (including deactivated users).
  Rows come from `user_activity`, written only by trigger `on_auth_user_login`
  (fires when `auth.users.last_sign_in_at` changes; migration 26). Later this
  table can hold other activity types.

---

## 7. Setup (summary — see `supabase/SETUP.md` for full detail)

1. Create a Supabase project.
2. Run the SQL migrations **in order**:
   `01_schema` → `02_policies` → `03_seed` (optional) → `04` → `05` → `06`
   → `07` → `08_storage_policies` → `09` → `10a_add_occupant_role` (alone,
   first) → `10_phase_t1_tickets` → `11_phase_t2_drop_requests` (after T2 live).
3. Enable email auth (magic link + password); set Site URL + Redirect URLs to
   the live app URL.
4. Create the `photos` Storage bucket (public) — `08_storage_policies.sql`
   does the bucket + policies.
5. Paste the Supabase URL + anon key into `config.js`.
6. Sign in once, then promote your account to `trustee` via SQL.

---

## 8. Deployment

- Hosted on **GitHub Pages** via `.github/workflows/deploy-pages.yml` — every
  push to `main` publishes the site.
- The live URL must be present in Supabase **Auth → URL Configuration**
  (Site URL + Redirect URLs) for magic-link / password-reset links to return
  to the app.

---

## 8b. Housekeeping

- **Image resizing:** every image upload is scaled down in the browser before
  it is stored (photos: longest side 1600 px, JPEG quality 0.82; layout
  drawings: 2400 px, quality 0.9). PDFs and other files are stored as-is.
- **Keep-alive:** a daily GitHub Actions workflow runs one small database
  query so the free Supabase project is not paused for inactivity.

## 9. Possible future enhancements

The full, current list is kept in [`BACKLOG.md`](BACKLOG.md).

- WhatsApp / email quick-reply links per contact.
- Email/push notifications on ticket status changes.
- Due dates & overdue flags on tickets.
- Search/filter on the global list screens.
- Bulk import of units and residents.
