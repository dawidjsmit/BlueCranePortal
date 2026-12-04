-- ============================================================
--  Blue Crane Vistas Portal — only FULL trustees link audits
--
--  Helper trustees can no longer link, change or remove the audit on a
--  ticket. Answering an audit is unchanged: whoever can handle the ticket.
--
--  Run AFTER 47_audits.sql.  Safe to re-run.
-- ============================================================

create or replace function attach_ticket_audit(p_ticket uuid, p_template uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  t tickets%rowtype;
  tpl audit_templates%rowtype;
  cur ticket_audits%rowtype;
  aid uuid;
  ent_type uuid; ent_group uuid;
begin
  if not is_trustee() or is_helper_trustee() then
    raise exception 'Only a full trustee (not a helper trustee) can link or remove an audit.';
  end if;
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

revoke all on function attach_ticket_audit(uuid, uuid) from public;
grant execute on function attach_ticket_audit(uuid, uuid) to authenticated;
