-- ============================================================
--  Blue Crane Vistas Portal — tickets about a communal entity TYPE
--
--  A ticket that relates to communal entities can now stop at the TYPE
--  (e.g. "Garden – Lawn", meaning all lawns) without naming one specific
--  entity. The specific entity is optional ("Not specified").
--
--  * new column tickets.communal_type_id;
--  * when a specific entity is chosen, its type is filled in automatically;
--  * a ticket relates to a unit, OR communal entities, OR neither — never both.
--
--  Run AFTER 42_ticket_due_date.sql.  Safe to re-run.
-- ============================================================

alter table tickets
  add column if not exists communal_type_id uuid references communal_area_types(id) on delete set null;
create index if not exists idx_tickets_communal_type on tickets(communal_type_id);

-- Existing tickets: fill in the type of their entity.
update tickets t set communal_type_id = a.type_id
  from communal_areas a
 where a.id = t.communal_area_id and t.communal_type_id is null;

-- Keep the type in step with the chosen entity.
create or replace function sync_ticket_entity_type()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.communal_area_id is not null then
    select type_id into new.communal_type_id from communal_areas where id = new.communal_area_id;
  end if;
  return new;
end;
$$;
drop trigger if exists tickets_sync_entity_type on tickets;
create trigger tickets_sync_entity_type before insert or update of communal_area_id, communal_type_id on tickets
  for each row execute function sync_ticket_entity_type();

-- A unit OR communal entities (type, optionally a specific one) OR neither.
alter table tickets drop constraint if exists ticket_target_at_most_one;
alter table tickets add constraint ticket_target_at_most_one
  check ( unit_id is null or (communal_area_id is null and communal_type_id is null) );
