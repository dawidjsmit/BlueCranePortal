-- ============================================================
--  Blue Crane Vistas Portal — "Opened the app" in the User activity log
--
--  People stay signed in for days, so "Logged in" alone doesn't show who
--  used the system. The app now records "Opened the app" once per person
--  per day (South African time) — only if nothing else was recorded for
--  them that day (e.g. a real log-in).
--
--  Also adds user_last_usage for the Users screen's "Last Usage Day".
--
--  Run AFTER 44_private_storage_and_documents.sql.  Safe to re-run.
-- ============================================================

create or replace function log_app_open()
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  if not exists (select 1 from profiles where id = auth.uid() and status = 'approved' and deactivated_at is null) then
    return;
  end if;
  if exists (select 1 from user_activity
             where profile_id = auth.uid()
               and (occurred_at at time zone 'Africa/Johannesburg')::date = sa_today()) then
    return;   -- already something for today
  end if;
  insert into user_activity (profile_id, activity, occurred_at) values (auth.uid(), 'app_open', now());
end;
$$;

revoke all on function log_app_open() from public;
grant execute on function log_app_open() to authenticated;

-- Last day each person used the system (logged in or opened the app),
-- for the Users screen's "Last Usage Day" column (trustee-only, like the log).
create or replace view user_last_usage with (security_invoker = true) as
  select profile_id, max(occurred_at) as last_used
  from user_activity
  group by profile_id;
grant select on user_last_usage to authenticated;
