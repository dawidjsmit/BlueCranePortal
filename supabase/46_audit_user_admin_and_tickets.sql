-- ============================================================
--  Blue Crane Vistas Portal — audit trail for user admin and tickets
--
--  A) User activity now records what TRUSTEES do to user records, as an
--     entry for the trustee (who did it) about the user (who it was done to):
--       created user, approved / linked to a record, role or status changed,
--       name changed, email changed, password set, deactivated, reactivated.
--     (The manage-users Edge Function logs "created" and "password set";
--      the database logs the rest itself, so it can't be skipped.)
--
--  B) A ticket's Feedback History now gets automatic notes (once it has been
--     sent), stamped with the person who did it:
--       📨 submitted and sent;  🚦 status changed (manual changes);
--       ✏️ details updated (which fields);  📷 photo added / removed;
--       👤 assigned user cleared when the ticket moves to another role.
--     Reassign, Assign user and Due date already add their own notes.
--
--  C) User activity records when a TRUSTEE deletes a ticket (heading, what it
--     related to, its status, who logged it and when), since the ticket and its
--     history are gone afterwards.
--
--  Run AFTER 45_activity_app_open.sql.  Safe to re-run.
-- ============================================================

-- ---------- A) user admin activity ----------
alter table user_activity add column if not exists target_profile_id uuid references profiles(id) on delete set null;
alter table user_activity add column if not exists details text;
create index if not exists user_activity_target_idx on user_activity (target_profile_id, occurred_at desc);

-- Name of a registry record, for the log.
create or replace function registry_record_name(p_role app_role, p_record uuid)
returns text language sql stable security definer set search_path = public as $$
  select case p_role
    when 'trustee'  then (select trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')) from trustees  where id = p_record)
    when 'owner'    then (select trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')) from owners    where id = p_record)
    when 'tenant'   then (select trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')) from tenants   where id = p_record)
    when 'occupant' then (select trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')) from occupants where id = p_record)
    when 'gardener' then (select trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')) from gardeners where id = p_record)
    when 'service_provider' then (select coalesce(nullif(company_name, ''), trim(coalesce(first_name,'') || ' ' || coalesce(last_name,''))) from service_providers where id = p_record)
  end;
$$;

-- Changes a trustee makes to someone else's profile.
create or replace function log_profile_admin_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare actor uuid := auth.uid();
begin
  if actor is null or actor = new.id then return new; end if;   -- only changes made to someone else
  if new.deactivated_at is not null and old.deactivated_at is null then
    insert into user_activity (profile_id, activity, target_profile_id) values (actor, 'user_deactivated', new.id);
  elsif new.deactivated_at is null and old.deactivated_at is not null then
    insert into user_activity (profile_id, activity, target_profile_id) values (actor, 'user_reactivated', new.id);
  end if;
  if new.email is distinct from old.email then
    insert into user_activity (profile_id, activity, target_profile_id, details)
    values (actor, 'user_email_changed', new.id, coalesce(old.email, '—') || ' → ' || coalesce(new.email, '—'));
  end if;
  if new.full_name is distinct from old.full_name then
    insert into user_activity (profile_id, activity, target_profile_id, details)
    values (actor, 'user_name_changed', new.id, coalesce(nullif(old.full_name, ''), '—') || ' → ' || coalesce(nullif(new.full_name, ''), '—'));
  end if;
  if (new.role is distinct from old.role or new.status is distinct from old.status)
     and coalesce(current_setting('bcv.linking', true), '') <> 'on' then
    insert into user_activity (profile_id, activity, target_profile_id, details)
    values (actor, 'user_role_changed', new.id,
            'role ' || initcap(replace(old.role::text, '_', ' ')) || ' → ' || initcap(replace(new.role::text, '_', ' '))
            || ', status ' || old.status::text || ' → ' || new.status::text);
  end if;
  return new;
end;
$$;
drop trigger if exists profiles_log_admin_change on profiles;
create trigger profiles_log_admin_change after update on profiles
  for each row execute function log_profile_admin_change();

-- Linking a user to a registry record (also approves): one clear log line.
create or replace function link_user_to_record(p_user uuid, p_role app_role, p_record uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  found_it boolean;
  rec_name text;
  was profiles%rowtype;
begin
  if not is_trustee() then
    raise exception 'Only a trustee can link users.';
  end if;
  if p_record is null then
    raise exception 'Choose the registry record to link this user to.';
  end if;
  if not exists (select 1 from profiles where id = p_user) then
    raise exception 'That user no longer exists.';
  end if;

  -- Never remove the LAST approved trustee (would lock everyone out of admin).
  if p_role <> 'trustee'
     and exists (select 1 from profiles where id = p_user and role = 'trustee' and status = 'approved' and deactivated_at is null)
     and (select count(*) from profiles where role = 'trustee' and status = 'approved' and deactivated_at is null) <= 1 then
    raise exception 'This is the only trustee. Make someone else a trustee first.';
  end if;

  -- The chosen record must exist in the registry for that role, and must not
  -- already belong to a DIFFERENT user.
  execute format(
    'select exists (select 1 from %I where id = $1 and (profile_id is null or profile_id = $2))',
    case p_role
      when 'trustee'          then 'trustees'
      when 'owner'            then 'owners'
      when 'tenant'           then 'tenants'
      when 'occupant'         then 'occupants'
      when 'gardener'         then 'gardeners'
      when 'service_provider' then 'service_providers'
    end)
  into found_it using p_record, p_user;
  if not found_it then
    raise exception 'That record was not found, or is already linked to another user.';
  end if;

  -- Detach the user from every registry (a role change re-links cleanly).
  update trustees          set profile_id = null where profile_id = p_user;
  update owners            set profile_id = null where profile_id = p_user;
  update tenants           set profile_id = null where profile_id = p_user;
  update occupants         set profile_id = null where profile_id = p_user;
  update gardeners         set profile_id = null where profile_id = p_user;
  update service_providers set profile_id = null where profile_id = p_user;

  -- Attach to the chosen record.
  case p_role
    when 'trustee'          then update trustees          set profile_id = p_user where id = p_record;
    when 'owner'            then update owners            set profile_id = p_user where id = p_record;
    when 'tenant'           then update tenants           set profile_id = p_user where id = p_record;
    when 'occupant'         then update occupants         set profile_id = p_user where id = p_record;
    when 'gardener'         then update gardeners         set profile_id = p_user where id = p_record;
    when 'service_provider' then update service_providers set profile_id = p_user where id = p_record;
  end case;

  select * into was from profiles where id = p_user;
  perform set_config('bcv.linking', 'on', true);   -- one combined log line below, not a separate role change
  update profiles set role = p_role, status = 'approved' where id = p_user;
  perform set_config('bcv.linking', 'off', true);

  rec_name := registry_record_name(p_role, p_record);
  insert into user_activity (profile_id, activity, target_profile_id, details)
  values (auth.uid(), 'user_linked', p_user,
          initcap(replace(p_role::text, '_', ' ')) || ' record: ' || coalesce(rec_name, '—')
          || case when was.status <> 'approved' then ' (approved)' else '' end
          || case when was.role is distinct from p_role then ' (role was ' || initcap(replace(was.role::text, '_', ' ')) || ')' else '' end);
end;
$$;

revoke all on function link_user_to_record(uuid, app_role, uuid) from public;
grant execute on function link_user_to_record(uuid, app_role, uuid) to authenticated;

-- ---------- B) automatic ticket history ----------
create or replace function ticket_status_label(s ticket_status)
returns text language sql immutable as $$
  select case s when 'create' then 'Create' when 'sent' then 'Sent' when 'busy' then 'Busy'
    when 'waiting' then 'Waiting' when 'complete' then 'Complete' when 'cancelled' then 'Cancelled'
    when 'parked' then 'Parked' else s::text end;
$$;

create or replace function log_ticket_changes()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  changed text[] := '{}';
  role_label text;
begin
  if old.status = 'create' and new.status = 'create' then return new; end if;   -- drafts: no history yet

  -- Submitted and sent.
  if old.status = 'create' and new.status <> 'create' then
    role_label := initcap(replace(coalesce(new.assigned_role::text, 'trustee'), '_', ' '));
    insert into ticket_feedback (ticket_id, author_id, author_role, body)
    values (new.id, auth.uid(), my_role(), '📨 Submitted and sent to ' || role_label || '.');
    return new;
  end if;

  -- Status changes made by hand. Skipped: a reassign (it logs itself) and the
  -- automatic Sent/Waiting -> Busy when the role holder posts feedback.
  if new.status is distinct from old.status
     and new.assigned_role is not distinct from old.assigned_role
     and not (new.status = 'busy' and old.status in ('sent', 'waiting')) then
    insert into ticket_feedback (ticket_id, author_id, author_role, body)
    values (new.id, auth.uid(), my_role(),
            '🚦 Status changed from ' || ticket_status_label(old.status) || ' to ' || ticket_status_label(new.status) || '.');
  end if;

  -- Moving to another role clears the assigned user.
  if new.assigned_role is distinct from old.assigned_role and old.assigned_user_id is not null then
    insert into ticket_feedback (ticket_id, author_id, author_role, body)
    values (new.id, auth.uid(), my_role(), '👤 ' || coalesce(old.assigned_user_name, 'The assigned user') || ' is no longer assigned (moved to another role).');
  end if;

  -- Main details.
  if new.heading     is distinct from old.heading     then changed := changed || 'heading'::text; end if;
  if new.description is distinct from old.description then changed := changed || 'description'::text; end if;
  if new.type_id     is distinct from old.type_id     then changed := changed || 'type'::text; end if;
  if new.unit_id is distinct from old.unit_id or new.communal_area_id is distinct from old.communal_area_id
     or new.communal_type_id is distinct from old.communal_type_id then changed := changed || 'relates to'::text; end if;
  if new.project_id  is distinct from old.project_id  then changed := changed || 'project'::text; end if;
  if array_length(changed, 1) > 0 then
    insert into ticket_feedback (ticket_id, author_id, author_role, body)
    values (new.id, auth.uid(), my_role(), '✏️ Ticket details updated: ' || array_to_string(changed, ', ') || '.');
  end if;
  return new;
end;
$$;
drop trigger if exists tickets_log_changes on tickets;
create trigger tickets_log_changes after update on tickets
  for each row execute function log_ticket_changes();

create or replace function log_ticket_photo_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare tid uuid := coalesce(new.ticket_id, old.ticket_id);
begin
  -- Only for sent tickets that still exist (not while deleting the whole ticket).
  if not exists (select 1 from tickets where id = tid and status <> 'create') then return null; end if;
  insert into ticket_feedback (ticket_id, author_id, author_role, body)
  values (tid, auth.uid(), my_role(), case when tg_op = 'INSERT' then '📷 Photo added.' else '📷 Photo removed.' end);
  return null;
end;
$$;
drop trigger if exists ticket_photos_log_change on ticket_photos;
create trigger ticket_photos_log_change after insert or delete on ticket_photos
  for each row execute function log_ticket_photo_change();

-- ---------- C) trustees deleting tickets ----------
create or replace function log_ticket_deleted()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  relates text;
begin
  if auth.uid() is null or not is_trustee() then return null; end if;
  relates := case
    when old.unit_id is not null then 'Unit ' || coalesce((select number::text from units where id = old.unit_id), '?')
    when old.communal_area_id is not null then coalesce((select code || ' – ' || name from communal_areas where id = old.communal_area_id), 'Communal entity')
    when old.communal_type_id is not null then coalesce((select name from communal_area_types where id = old.communal_type_id), 'Communal entity') || ' (type)'
    else 'General' end;
  insert into user_activity (profile_id, activity, details)
  values (auth.uid(), 'ticket_deleted',
          '"' || coalesce(old.heading, '') || '" · ' || relates || ' · ' || ticket_status_label(old.status)
          || ' · logged by ' || coalesce(old.logged_by_name, '—')
          || ' on ' || to_char(old.created_at at time zone 'Africa/Johannesburg', 'FMDD Mon YYYY'));
  return null;
end;
$$;
drop trigger if exists tickets_log_deleted on tickets;
create trigger tickets_log_deleted after delete on tickets
  for each row execute function log_ticket_deleted();
