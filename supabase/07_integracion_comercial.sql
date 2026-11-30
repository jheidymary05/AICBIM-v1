begin;

alter table public.projects add column if not exists quotation_id uuid;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'projects_quotation_id_fkey'
      and conrelid = 'public.projects'::regclass
  ) then
    alter table public.projects
      add constraint projects_quotation_id_fkey
      foreign key (quotation_id) references public.quotations(id) on delete set null;
  end if;
end $$;

create index if not exists projects_quotation_id_idx on public.projects (quotation_id);

create or replace function public.sync_contract_amount_to_projects()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.projects
  set contract_number = coalesce(new.contract_number, contract_number),
      monto_contrato = coalesce(new.total_amount, 0)
  where contract_id = new.id;
  return new;
end;
$$;

create or replace function public.sync_project_commercial_to_obra()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.obras
  set monto_contrato = coalesce(new.monto_contrato, 0),
      fecha_inicio = coalesce(new.fecha_inicio, fecha_inicio),
      fecha_fin = coalesce(new.fecha_fin, fecha_fin),
      plazo_dias = coalesce(new.plazo_dias, plazo_dias),
      updated_at = now()
  where proyecto_id = new.id;
  return new;
end;
$$;

drop trigger if exists trg_sync_contract_amount_to_projects on public.contracts;
create trigger trg_sync_contract_amount_to_projects
after insert or update of contract_number, total_amount on public.contracts
for each row execute function public.sync_contract_amount_to_projects();

drop trigger if exists trg_sync_project_commercial_to_obra on public.projects;
create trigger trg_sync_project_commercial_to_obra
after update of monto_contrato, fecha_inicio, fecha_fin, plazo_dias on public.projects
for each row execute function public.sync_project_commercial_to_obra();

create or replace function public.approve_quotation(
  p_quotation_id uuid,
  p_contract_number text,
  p_coordinator_name text default null::text,
  p_coordinator_phone text default null::text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_quotation record;
  v_solicitud record;
  v_contract_id uuid;
  v_project_id bigint;
  v_obra_id bigint;
  v_project_code text;
  v_linea text;
  v_service_line text;
begin
  select * into v_quotation from public.quotations where id = p_quotation_id;
  if not found then
    raise exception 'Cotización % no encontrada', p_quotation_id;
  end if;

  if not public.puede_aprobar('cotizacion', v_quotation.created_by) then
    raise exception 'No autorizado a aprobar esta cotización';
  end if;

  if p_contract_number is null
     or p_contract_number !~ '^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$' then
    raise exception 'El N° de contrato no es válido';
  end if;

  if v_quotation.status not in ('en_revision', 'pendiente_contrato') then
    raise exception 'La cotización ya fue % anteriormente', v_quotation.status;
  end if;

  if v_quotation.solicitud_id is not null then
    select * into v_solicitud
    from public.solicitudes_servicio
    where id = v_quotation.solicitud_id;

    if not found
       or v_solicitud.estado <> 'ACEPTADA'
       or coalesce(v_solicitud.cliente_acepta, false) is false then
      raise exception 'La solicitud debe estar aceptada por el cliente antes de generar el contrato';
    end if;
    if v_quotation.estado_comercial = 'RECHAZADA_CLIENTE' then
      raise exception 'No se puede contratar una cotización rechazada por el cliente';
    end if;
  elsif v_quotation.estado_comercial in ('RECHAZADA_CLIENTE', 'RECHAZADA', 'VENCIDA') then
    raise exception 'No se puede contratar una cotización %', v_quotation.estado_comercial;
  end if;

  v_linea := case
    when v_quotation.tipo in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then v_quotation.tipo
    when v_quotation.service_line = 'obra' then 'OBRA'
    when v_quotation.service_line = 'alquiler' then 'ALQUILER'
    else 'BIM'
  end;

  v_service_line := case v_linea
    when 'OBRA' then 'obra'
    when 'ALQUILER' then 'alquiler'
    when 'MIXTO' then 'mixto'
    else 'consultoria'
  end;

  insert into public.contracts
    (client_id, contract_number, service_line, linea_negocio, modalidad, title,
     total_amount, status, origen, cotizacion_id, solicitud_id)
  values
    (v_quotation.client_id, p_contract_number, v_service_line, v_linea,
     case when v_linea = 'ALQUILER' then 'ALQUILER' else 'SUMA_ALZADA' end,
     v_quotation.title, coalesce(v_quotation.total, 0), 'activo',
     case when v_quotation.solicitud_id is null then 'COTIZACION' else 'SOLICITUD' end,
     v_quotation.id, v_quotation.solicitud_id)
  returning id into v_contract_id;

  if v_linea <> 'ALQUILER' then
    v_project_code := upper(left(v_linea, 3)) || '-' || upper(substring(md5(p_contract_number || v_quotation.id::text) from 1 for 10));

    insert into public.projects (
      project_code, title, discipline, status, progress, user_id, client_id,
      service_line, linea_negocio, contract_id, contract_number, quotation_id,
      coordinator_name, coordinator_phone, estado, fecha_inicio, fecha_fin,
      plazo_dias, monto_contrato
    )
    values (
      v_project_code,
      v_quotation.title,
      coalesce(v_quotation.discipline, 'General'),
      'En progreso',
      0.05,
      (select auth_user_id from public.clients where id = v_quotation.client_id),
      v_quotation.client_id,
      v_service_line,
      v_linea,
      v_contract_id,
      p_contract_number,
      v_quotation.id,
      p_coordinator_name,
      p_coordinator_phone,
      'EN_EJECUCION',
      current_date,
      current_date + 30,
      30,
      coalesce(v_quotation.total, 0)
    )
    returning id into v_project_id;

    update public.projects set centro_costo_id = v_project_id where id = v_project_id;

    insert into public.centros_costo (tipo, ref_id, nombre)
    select 'PROYECTO_BIM', v_project_id::text, v_quotation.title
    where v_linea in ('BIM', 'MIXTO')
    on conflict (tipo, ref_id) do nothing;

    if v_linea in ('OBRA', 'MIXTO') then
      v_obra_id := public.crear_obra_para_proyecto(v_project_id);
      insert into public.centros_costo (tipo, ref_id, nombre)
      values ('OBRA', v_obra_id::text, v_quotation.title)
      on conflict (tipo, ref_id) do nothing;
    end if;

    if v_quotation.created_by is not null
       and exists (select 1 from public.staff_profiles where id = v_quotation.created_by) then
      insert into public.usuario_alcance (usuario_id, tipo, referencia_id, created_by)
      values (v_quotation.created_by, 'PROYECTO', v_project_id, auth.uid())
      on conflict (usuario_id, tipo, referencia_id) do nothing;
    end if;
  else
    insert into public.centros_costo (tipo, ref_id, nombre)
    values ('CONTRATO_ALQUILER', v_contract_id::text, v_quotation.title)
    on conflict (tipo, ref_id) do nothing;
  end if;

  update public.quotations
  set status = 'aprobada',
      estado_comercial = 'ACEPTADA',
      contract_id = v_contract_id
  where id = p_quotation_id;

  update public.solicitudes_servicio
  set contrato_id = v_contract_id
  where id = v_quotation.solicitud_id;

  return v_contract_id;
end;
$$;

create or replace function public.generar_contrato_desde_solicitud(
  p_solicitud_id uuid,
  p_contract_number text,
  p_coordinator_name text default null::text,
  p_coordinator_phone text default null::text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_quotation_id uuid;
begin
  select coalesce(ss.cotizacion_id, q.id) into v_quotation_id
  from public.solicitudes_servicio ss
  left join public.quotations q on q.solicitud_id = ss.id
  where ss.id = p_solicitud_id
  order by q.created_at desc
  limit 1;

  if v_quotation_id is null then
    raise exception 'La solicitud % no tiene una cotización aprobada', p_solicitud_id;
  end if;

  return public.approve_quotation(
    v_quotation_id,
    p_contract_number,
    p_coordinator_name,
    p_coordinator_phone
  );
end;
$$;

update public.projects p
set monto_contrato = coalesce(c.total_amount, p.monto_contrato, 0),
    contract_number = coalesce(c.contract_number, p.contract_number)
from public.contracts c
where p.contract_id = c.id
  and (coalesce(p.monto_contrato, 0) = 0 or p.contract_number is null);

update public.projects p
set quotation_id = q.id
from public.quotations q
where p.contract_id = q.contract_id
  and q.status = 'aprobada'
  and p.quotation_id is null;

update public.projects
set estado = coalesce(estado, 'EN_EJECUCION')
where contract_id is not null;

update public.obras o
set monto_contrato = coalesce(p.monto_contrato, 0),
    fecha_inicio = coalesce(p.fecha_inicio, o.fecha_inicio),
    fecha_fin = coalesce(p.fecha_fin, o.fecha_fin),
    plazo_dias = coalesce(p.plazo_dias, o.plazo_dias)
from public.projects p
where o.proyecto_id = p.id;

do $$
declare
  r record;
begin
  for r in select id, proyecto_id from public.obras loop
    if exists (
      select 1 from public.centros_costo
      where tipo = 'OBRA' and ref_id = r.proyecto_id::text
    ) and not exists (
      select 1 from public.centros_costo
      where tipo = 'OBRA' and ref_id = r.id::text
    ) then
      update public.centros_costo
      set ref_id = r.id::text
      where tipo = 'OBRA' and ref_id = r.proyecto_id::text;
    end if;
  end loop;
end $$;

grant execute on function public.sync_contract_amount_to_projects() to authenticated;
grant execute on function public.sync_project_commercial_to_obra() to authenticated;
grant execute on function public.generar_contrato_desde_solicitud(uuid, text, text, text) to authenticated;

notify pgrst, 'reload schema';

commit;
