-- ============================================================
--  Blue Crane Vistas Portal — Audits (phase 1)
--
--  * Audit templates (trustees): name, description, what they apply to
--    (a unit, a communal entity, or either; optionally only one grouping or
--    type), sections, and ordered questions with an answer type.
--  * A trustee can link ONE template to a ticket about a unit or a specific
--    communal entity (not a type-only or general ticket). The questions are
--    COPIED onto the ticket, so later template changes don't alter past audits.
--  * Whoever handles the ticket (trustees, or the gardener / service provider
--    holding its role) answers the questions, then completes the audit.
--    A trustee can reopen it. Each step adds a 📋 note to the ticket history.
--  * Audit answers are visible to trustees and to gardeners / service
--    providers holding the ticket's role — NOT to owners, tenants, occupants.
--
--  Run AFTER 46_audit_user_admin_and_tickets.sql.  Safe to re-run.
-- ============================================================

-- ---------- templates ----------
create table if not exists audit_templates (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique,
  description text,
  applies_to  text not null default 'either' check (applies_to in ('unit', 'area', 'either')),
  area_group_id uuid references communal_area_groups(id) on delete set null,   -- optional limit
  area_type_id  uuid references communal_area_types(id) on delete set null,    -- optional limit
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);
create table if not exists audit_sections (
  id          uuid primary key default gen_random_uuid(),
  template_id uuid not null references audit_templates(id) on delete cascade,
  position    int  not null default 0,
  title       text not null
);
create table if not exists audit_questions (
  id             uuid primary key default gen_random_uuid(),
  template_id    uuid not null references audit_templates(id) on delete cascade,
  section_id     uuid not null references audit_sections(id) on delete cascade,
  position       int  not null default 0,
  text           text not null,
  hint           text,
  answer_type    text not null check (answer_type in ('yesno', 'passfail', 'rating', 'number', 'text', 'choice', 'date')),
  choices        text[],
  required       boolean not null default true,
  allow_comment  boolean not null default true,
  allow_photo    boolean not null default false,
  photo_required boolean not null default false
);

-- ---------- an audit on a ticket (a copy of the template) ----------
create table if not exists ticket_audits (
  id                uuid primary key default gen_random_uuid(),
  ticket_id         uuid not null unique references tickets(id) on delete cascade,
  template_id       uuid references audit_templates(id) on delete set null,
  template_name     text not null,
  status            text not null default 'open' check (status in ('open', 'completed')),
  completed_at      timestamptz,
  completed_by      uuid references profiles(id) on delete set null,
  completed_by_name text,
  created_at        timestamptz not null default now()
);
create table if not exists ticket_audit_items (
  id             uuid primary key default gen_random_uuid(),
  audit_id       uuid not null references ticket_audits(id) on delete cascade,
  section_title  text not null,
  section_pos    int  not null default 0,
  position       int  not null default 0,
  text           text not null,
  hint           text,
  answer_type    text not null,
  choices        text[],
  required       boolean not null default true,
  allow_comment  boolean not null default true,
  allow_photo    boolean not null default false,
  photo_required boolean not null default false,
  answer         text,
  comment        text,
  photo_path     text,
  answered_by    uuid references profiles(id) on delete set null,
  answered_by_name text,
  answered_at    timestamptz
);
create index if not exists idx_audit_items_audit on ticket_audit_items(audit_id);
create index if not exists idx_audit_items_photo on ticket_audit_items(photo_path);

-- ---------- who may see / conduct ----------
-- See the audit: trustees, or a gardener / service provider holding the ticket's role.
create or replace function can_see_ticket_audit(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select is_trustee() or (my_role() in ('gardener', 'service_provider') and holds_ticket_role(p_ticket));
$$;
-- Answer it: the same people, while the ticket is sent and not closed.
create or replace function can_conduct_ticket_audit(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select can_see_ticket_audit(p_ticket)
     and exists (select 1 from tickets where id = p_ticket and status not in ('create', 'complete', 'cancelled'));
$$;

alter table audit_templates    enable row level security;
alter table audit_sections     enable row level security;
alter table audit_questions    enable row level security;
alter table ticket_audits      enable row level security;
alter table ticket_audit_items enable row level security;

drop policy if exists "trustees read audit templates" on audit_templates;
create policy "trustees read audit templates" on audit_templates for select using ( is_trustee() );
drop policy if exists "trustees read audit sections" on audit_sections;
create policy "trustees read audit sections" on audit_sections for select using ( is_trustee() );
drop policy if exists "trustees read audit questions" on audit_questions;
create policy "trustees read audit questions" on audit_questions for select using ( is_trustee() );
-- (templates are written only through save_audit_template below)

drop policy if exists "read ticket audits" on ticket_audits;
create policy "read ticket audits" on ticket_audits for select using ( can_see_ticket_audit(ticket_id) );
drop policy if exists "read ticket audit items" on ticket_audit_items;
create policy "read ticket audit items" on ticket_audit_items for select
  using ( exists (select 1 from ticket_audits a where a.id = audit_id and can_see_ticket_audit(a.ticket_id)) );
-- (audits are written only through the functions below)

-- Audit photos open only for people who may see the audit.
drop policy if exists "bcv photos read if allowed" on storage.objects;
create policy "bcv photos read if allowed"
  on storage.objects for select
  using (
    bucket_id = 'photos' and auth.role() = 'authenticated' and (
         exists (select 1 from unit_photos          x where x.storage_path = storage.objects.name)
      or exists (select 1 from pets                 x where x.photo_path   = storage.objects.name)
      or exists (select 1 from unit_layouts         x where x.drawing_path = storage.objects.name)
      or exists (select 1 from communal_area_photos x where x.storage_path = storage.objects.name)
      or exists (select 1 from documents            x where x.storage_path = storage.objects.name)
      or exists (select 1 from ticket_photos        x where x.storage_path = storage.objects.name)
      or exists (select 1 from feedback_photos      x where x.storage_path = storage.objects.name)
      or exists (select 1 from ticket_audit_items   x where x.photo_path   = storage.objects.name)
    )
  );

-- ---------- save a template (all sections and questions in one go) ----------
-- p_sections: [{ "title": "...", "questions": [{ "text", "hint", "answer_type", "choices": [...],
--               "required", "allow_comment", "allow_photo", "photo_required" }, ...] }, ...]
create or replace function save_audit_template(
  p_id uuid, p_name text, p_description text, p_applies_to text,
  p_group uuid, p_type uuid, p_active boolean, p_sections jsonb
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  tid uuid := p_id;
  sec jsonb; q jsonb;
  sid uuid;
  si int := 0; qi int;
  nq int := 0;
begin
  if not is_trustee() then raise exception 'Only a trustee can maintain audit templates.'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Please enter the template name.'; end if;
  if p_applies_to not in ('unit', 'area', 'either') then raise exception 'Choose what the audit applies to.'; end if;
  if jsonb_typeof(p_sections) <> 'array' or jsonb_array_length(p_sections) = 0 then
    raise exception 'Add at least one section with a question.';
  end if;

  if tid is null then
    insert into audit_templates (name, description, applies_to, area_group_id, area_type_id, active)
    values (trim(p_name), nullif(trim(p_description), ''), p_applies_to, p_group, p_type, coalesce(p_active, true))
    returning id into tid;
  else
    update audit_templates set name = trim(p_name), description = nullif(trim(p_description), ''),
      applies_to = p_applies_to, area_group_id = p_group, area_type_id = p_type, active = coalesce(p_active, true)
    where id = tid;
    if not found then raise exception 'That template no longer exists.'; end if;
    delete from audit_sections where template_id = tid;   -- questions go with them
  end if;

  for sec in select * from jsonb_array_elements(p_sections) loop
    if coalesce(trim(sec->>'title'), '') = '' then raise exception 'Every section needs a title.'; end if;
    insert into audit_sections (template_id, position, title) values (tid, si, trim(sec->>'title')) returning id into sid;
    si := si + 1; qi := 0;
    for q in select * from jsonb_array_elements(coalesce(sec->'questions', '[]'::jsonb)) loop
      if coalesce(trim(q->>'text'), '') = '' then raise exception 'Every question needs text (section "%").', sec->>'title'; end if;
      if q->>'answer_type' = 'choice' and coalesce(jsonb_array_length(q->'choices'), 0) < 2 then
        raise exception 'The question "%" needs at least two choices.', q->>'text';
      end if;
      insert into audit_questions (template_id, section_id, position, text, hint, answer_type, choices,
        required, allow_comment, allow_photo, photo_required)
      values (tid, sid, qi, trim(q->>'text'), nullif(trim(q->>'hint'), ''), q->>'answer_type',
        case when q->>'answer_type' = 'choice' then array(select trim(x) from jsonb_array_elements_text(q->'choices') x where trim(x) <> '') end,
        coalesce((q->>'required')::boolean, true), coalesce((q->>'allow_comment')::boolean, true),
        coalesce((q->>'allow_photo')::boolean, false) or coalesce((q->>'photo_required')::boolean, false),
        coalesce((q->>'photo_required')::boolean, false));
      qi := qi + 1; nq := nq + 1;
    end loop;
  end loop;
  if nq = 0 then raise exception 'Add at least one question.'; end if;
  return tid;
end;
$$;

-- ---------- link / unlink a template on a ticket (trustees) ----------
create or replace function attach_ticket_audit(p_ticket uuid, p_template uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  t tickets%rowtype;
  tpl audit_templates%rowtype;
  cur ticket_audits%rowtype;
  aid uuid;
  ent_type uuid; ent_group uuid;
begin
  if not is_trustee() then raise exception 'Only a trustee can link an audit to a ticket.'; end if;
  select * into t from tickets where id = p_ticket;
  if not found then raise exception 'That ticket no longer exists.'; end if;
  select * into cur from ticket_audits where ticket_id = p_ticket;

  if cur.id is not null then
    if cur.template_id is not distinct from p_template then return; end if;
    if exists (select 1 from ticket_audit_items where audit_id = cur.id and (answer is not null or photo_path is not null)) then
      raise exception 'This audit already has answers, so it can''t be removed or changed.';
    end if;
    delete from ticket_audits where id = cur.id;
    if p_template is null and t.status <> 'create' then
      insert into ticket_feedback (ticket_id, author_id, author_role, body)
      values (p_ticket, auth.uid(), my_role(), '📋 Audit removed: ' || cur.template_name || '.');
    end if;
  end if;
  if p_template is null then return; end if;

  select * into tpl from audit_templates where id = p_template;
  if not found then raise exception 'That audit template no longer exists.'; end if;
  if t.unit_id is null and t.communal_area_id is null then
    raise exception 'An audit needs the ticket to relate to a unit or a specific communal entity.';
  end if;
  if t.unit_id is not null and tpl.applies_to = 'area' then
    raise exception 'The audit "%" is for communal entities, not units.', tpl.name;
  end if;
  if t.communal_area_id is not null then
    if tpl.applies_to = 'unit' then raise exception 'The audit "%" is for units, not communal entities.', tpl.name; end if;
    select a.type_id, ty.group_id into ent_type, ent_group
      from communal_areas a left join communal_area_types ty on ty.id = a.type_id where a.id = t.communal_area_id;
    if tpl.area_type_id is not null and tpl.area_type_id is distinct from ent_type then
      raise exception 'The audit "%" is for a different communal entity type.', tpl.name;
    end if;
    if tpl.area_group_id is not null and tpl.area_group_id is distinct from ent_group then
      raise exception 'The audit "%" is for a different communal entity grouping.', tpl.name;
    end if;
  end if;

  insert into ticket_audits (ticket_id, template_id, template_name) values (p_ticket, tpl.id, tpl.name) returning id into aid;
  insert into ticket_audit_items (audit_id, section_title, section_pos, position, text, hint, answer_type, choices,
    required, allow_comment, allow_photo, photo_required)
  select aid, s.title, s.position, q.position, q.text, q.hint, q.answer_type, q.choices,
         q.required, q.allow_comment, q.allow_photo, q.photo_required
    from audit_questions q join audit_sections s on s.id = q.section_id
   where q.template_id = tpl.id;
  if t.status <> 'create' then
    insert into ticket_feedback (ticket_id, author_id, author_role, body)
    values (p_ticket, auth.uid(), my_role(), '📋 Audit linked: ' || tpl.name || '.');
  end if;
end;
$$;

-- ---------- answer one question ----------
create or replace function save_audit_answer(p_item uuid, p_answer text, p_comment text, p_photo text)
returns void language plpgsql security definer set search_path = public as $$
declare
  it ticket_audit_items%rowtype;
  au ticket_audits%rowtype;
  v text := nullif(trim(p_answer), '');
  me_name text;
begin
  select * into it from ticket_audit_items where id = p_item;
  if not found then raise exception 'That question no longer exists.'; end if;
  select * into au from ticket_audits where id = it.audit_id;
  if not can_conduct_ticket_audit(au.ticket_id) then
    raise exception 'You can''t answer this audit (it must be sent, not closed, and assigned to you or your role).';
  end if;
  if au.status <> 'open' then raise exception 'This audit is completed. A trustee can reopen it.'; end if;

  if v is not null then
    if it.answer_type = 'yesno'    and v not in ('Yes', 'No', 'N.A.')   then raise exception 'Answer Yes, No or N.A.'; end if;
    if it.answer_type = 'passfail' and v not in ('Pass', 'Fail', 'N.A.') then raise exception 'Answer Pass, Fail or N.A.'; end if;
    if it.answer_type = 'rating'   and v not in ('1', '2', '3', '4', '5') then raise exception 'Choose a rating from 1 to 5.'; end if;
    if it.answer_type = 'number'   and v !~ '^-?[0-9]+([.,][0-9]+)?$'   then raise exception 'Enter a number.'; end if;
    if it.answer_type = 'date'     and v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Enter a date.'; end if;
    if it.answer_type = 'choice'   and not (v = any(it.choices))        then raise exception 'Choose one of the options.'; end if;
  end if;
  if p_photo is not null and not it.allow_photo then raise exception 'This question doesn''t take a photo.'; end if;

  select coalesce(nullif(trim(full_name), ''), email) into me_name from profiles where id = auth.uid();
  update ticket_audit_items set
    answer = v,
    comment = case when it.allow_comment then nullif(trim(p_comment), '') else null end,
    photo_path = nullif(p_photo, ''),
    answered_by = auth.uid(), answered_by_name = me_name, answered_at = now()
  where id = p_item;
end;
$$;

-- ---------- complete / reopen ----------
create or replace function complete_ticket_audit(p_audit uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  au ticket_audits%rowtype;
  missing int; answered int; failed int; me_name text;
begin
  select * into au from ticket_audits where id = p_audit;
  if not found then raise exception 'That audit no longer exists.'; end if;
  if not can_conduct_ticket_audit(au.ticket_id) then raise exception 'You can''t complete this audit.'; end if;
  if au.status = 'completed' then return; end if;
  select count(*) into missing from ticket_audit_items
   where audit_id = p_audit and ((required and answer is null) or (photo_required and photo_path is null));
  if missing > 0 then
    raise exception '% required question(s) still need an answer or photo.', missing;
  end if;
  select count(*) filter (where answer is not null), count(*) filter (where answer = 'Fail')
    into answered, failed from ticket_audit_items where audit_id = p_audit;
  select coalesce(nullif(trim(full_name), ''), email) into me_name from profiles where id = auth.uid();
  update ticket_audits set status = 'completed', completed_at = now(), completed_by = auth.uid(), completed_by_name = me_name
   where id = p_audit;
  insert into ticket_feedback (ticket_id, author_id, author_role, body)
  values (au.ticket_id, auth.uid(), my_role(),
          '📋 Audit completed: ' || au.template_name || ' — ' || answered || ' answered, ' || failed || ' failed.');
end;
$$;

create or replace function reopen_ticket_audit(p_audit uuid)
returns void language plpgsql security definer set search_path = public as $$
declare au ticket_audits%rowtype;
begin
  if not is_trustee() then raise exception 'Only a trustee can reopen an audit.'; end if;
  select * into au from ticket_audits where id = p_audit;
  if not found then raise exception 'That audit no longer exists.'; end if;
  if au.status = 'open' then return; end if;
  update ticket_audits set status = 'open', completed_at = null, completed_by = null, completed_by_name = null where id = p_audit;
  insert into ticket_feedback (ticket_id, author_id, author_role, body)
  values (au.ticket_id, auth.uid(), my_role(), '📋 Audit reopened: ' || au.template_name || '.');
end;
$$;

revoke all on function can_see_ticket_audit(uuid) from public;
revoke all on function can_conduct_ticket_audit(uuid) from public;
revoke all on function save_audit_template(uuid, text, text, text, uuid, uuid, boolean, jsonb) from public;
revoke all on function attach_ticket_audit(uuid, uuid) from public;
revoke all on function save_audit_answer(uuid, text, text, text) from public;
revoke all on function complete_ticket_audit(uuid) from public;
revoke all on function reopen_ticket_audit(uuid) from public;
grant execute on function can_see_ticket_audit(uuid) to authenticated;
grant execute on function can_conduct_ticket_audit(uuid) to authenticated;
grant execute on function save_audit_template(uuid, text, text, text, uuid, uuid, boolean, jsonb) to authenticated;
grant execute on function attach_ticket_audit(uuid, uuid) to authenticated;
grant execute on function save_audit_answer(uuid, text, text, text) to authenticated;
grant execute on function complete_ticket_audit(uuid) to authenticated;
grant execute on function reopen_ticket_audit(uuid) to authenticated;
