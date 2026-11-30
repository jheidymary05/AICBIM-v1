begin;

create table if not exists public.solicitudes_servicio (
  id uuid primary key default gen_random_uuid(),
  cliente_id uuid not null references public.clients(id) on delete restrict,
  titulo text not null check (char_length(trim(titulo)) between 4 and 160),
  descripcion text not null check (char_length(trim(descripcion)) between 10 and 4000),
  tipo text not null check (tipo in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO')),
  unidad text not null check (unidad in ('glb', 'm2', 'hora', 'dia', 'mes', 'entregable')),
  cantidad numeric(14,2) not null default 1 check (cantidad > 0),
  ubicacion text,
  fecha_deseada date,
  estado text not null default 'PENDIENTE_PRECIO' check (estado in ('PENDIENTE_PRECIO', 'COTIZADA', 'APROBADA', 'RECHAZADA')),
  moneda char(3) not null default 'PEN',
  precio_ingeniero numeric(14,2),
  precio_aprobado numeric(14,2),
  precio_observacion text,
  ingeniero_responsable_id uuid references public.staff_profiles(id) on delete set null,
  preciado_por uuid references auth.users(id) on delete set null,
  preciado_en timestamptz,
  aprobado_por uuid references auth.users(id) on delete set null,
  aprobado_en timestamptz,
  motivo_rechazo text,
  cotizacion_id uuid references public.quotations(id) on delete set null,
  origen text not null default 'INTERNO' check (origen in ('CLIENTE', 'INTERNO')),
  creado_por uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists solicitudes_servicio_cliente_estado_idx
  on public.solicitudes_servicio (cliente_id, estado, created_at desc);
create index if not exists solicitudes_servicio_ingeniero_idx
  on public.solicitudes_servicio (ingeniero_responsable_id, estado);

alter table public.quotations add column if not exists solicitud_id uuid references public.solicitudes_servicio(id) on delete set null;
create index if not exists quotations_solicitud_id_idx on public.quotations (solicitud_id);

alter table public.contracts
  add column if not exists origen text,
  add column if not exists cotizacion_id uuid references public.quotations(id) on delete restrict,
  add column if not exists solicitud_id uuid references public.solicitudes_servicio(id) on delete restrict;

update public.contracts c
set cotizacion_id = q.id,
    solicitud_id = ss.id,
    origen = case when ss.id is null then 'COTIZACION' else 'SOLICITUD' end
from public.quotations q
left join public.solicitudes_servicio ss on ss.id = q.solicitud_id
where q.contract_id = c.id
  and c.cotizacion_id is null;

do $$
declare
  r record;
  v_solicitud_id uuid;
  v_cotizacion_id uuid;
  v_tipo text;
  v_service_line text;
  v_subtotal numeric(14,2);
  v_igv numeric(14,2);
begin
  for r in
    select c.*
    from public.contracts c
    where c.cotizacion_id is null
  loop
    v_solicitud_id := ('b1000000-0000-4000-9000-' || substring(md5(r.id::text || '-s') from 1 for 12))::uuid;
    v_cotizacion_id := ('b2000000-0000-4000-9000-' || substring(md5(r.id::text || '-q') from 1 for 12))::uuid;
    v_tipo := case r.linea_negocio when 'OBRA' then 'OBRA' when 'ALQUILER' then 'ALQUILER' when 'MIXTO' then 'MIXTO' else 'BIM' end;
    v_service_line := case v_tipo when 'OBRA' then 'obra' when 'ALQUILER' then 'alquiler' when 'MIXTO' then 'mixto' else 'consultoria' end;
    v_subtotal := round(coalesce(r.total_amount, 0) / 1.18, 2);
    v_igv := round(coalesce(r.total_amount, 0) - v_subtotal, 2);

    insert into public.solicitudes_servicio (
      id, cliente_id, titulo, descripcion, tipo, unidad, cantidad,
      estado, moneda, precio_ingeniero, precio_aprobado, origen
    )
    values (
      v_solicitud_id, r.client_id,
      left(coalesce(r.title, r.contract_number, 'Contrato migrado'), 160),
      'Migración de contrato ' || r.contract_number || ' a su solicitud de servicio de origen.',
      v_tipo, 'glb', 1, 'APROBADA', 'PEN', coalesce(r.total_amount, 0), coalesce(r.total_amount, 0), 'INTERNO'
    )
    on conflict (id) do nothing;

    insert into public.quotations (
      id, client_id, tipo, service_line, title, description, discipline,
      estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
      servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
      contract_id, solicitud_id
    )
    values (
      v_cotizacion_id, r.client_id, v_tipo, v_service_line,
      left(coalesce(r.title, r.contract_number, 'Contrato migrado'), 160),
      'Migración de contrato ' || r.contract_number || ' a su cotización de origen.',
      'General', 1, 'aprobada', 'ACEPTADA', 'PEN',
      v_subtotal, v_igv, coalesce(r.total_amount, 0),
      'MIGRACION-CONTRATO', r.contract_number, 'glb', coalesce(r.total_amount, 0),
      r.id, v_solicitud_id
    )
    on conflict (id) do update
    set contract_id = excluded.contract_id,
        solicitud_id = excluded.solicitud_id,
        estado_comercial = excluded.estado_comercial,
        status = excluded.status;

    update public.contracts
    set origen = 'SOLICITUD',
        solicitud_id = v_solicitud_id,
        cotizacion_id = v_cotizacion_id
    where id = r.id;
  end loop;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.contracts'::regclass and conname = 'contracts_origen_check'
  ) then
    alter table public.contracts
      add constraint contracts_origen_check
      check (origen is null or origen in ('SOLICITUD', 'COTIZACION'));
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.contracts'::regclass and conname = 'contracts_procedencia_check'
  ) then
    alter table public.contracts
      add constraint contracts_procedencia_check
      check (
        origen is null
        or (origen = 'SOLICITUD' and solicitud_id is not null and cotizacion_id is not null)
        or (origen = 'COTIZACION' and cotizacion_id is not null)
      );
  end if;
end $$;

create or replace function public.validar_procedencia_contrato()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and old.origen is null then
    return new;
  end if;
  if new.origen is null or new.cotizacion_id is null then
    raise exception 'Todo contrato debe nacer de una solicitud de servicio o de una cotización.';
  end if;
  if new.origen = 'SOLICITUD' and new.solicitud_id is null then
    raise exception 'Un contrato originado en solicitud debe conservar solicitud_id.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_validar_procedencia_contrato on public.contracts;
create trigger trg_validar_procedencia_contrato
before insert or update on public.contracts
for each row execute function public.validar_procedencia_contrato();

drop policy if exists contracts_insert_perm on public.contracts;
revoke insert on public.contracts from authenticated, anon;

do $$
declare
  v_codigo text;
begin
  foreach v_codigo in array array[
    'solicitud.crear', 'solicitud.leer', 'solicitud.editar', 'solicitud.preciar',
    'solicitud.enviar', 'solicitud.aprobar', 'solicitud.ver'
  ] loop
    insert into public.permisos (codigo, modulo, accion, descripcion)
    values (v_codigo, 'solicitud', split_part(v_codigo, '.', 2), 'Solicitudes de servicio')
    on conflict (codigo) do nothing;
  end loop;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'GER', codigo from public.permisos where codigo like 'solicitud.%'
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'ING', codigo from public.permisos
  where codigo in ('solicitud.leer', 'solicitud.preciar', 'solicitud.ver')
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'ADM', codigo from public.permisos
  where codigo in ('solicitud.leer', 'solicitud.crear', 'solicitud.ver')
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'RES', codigo from public.permisos
  where codigo in ('solicitud.leer', 'solicitud.ver')
  on conflict do nothing;
end $$;

alter table public.solicitudes_servicio enable row level security;

drop policy if exists solicitudes_servicio_select_staff on public.solicitudes_servicio;
create policy solicitudes_servicio_select_staff
  on public.solicitudes_servicio for select to authenticated
  using (public.es_gerente() or public.tiene_permiso('solicitud.leer'));

drop policy if exists solicitudes_servicio_select_cliente on public.solicitudes_servicio;
create policy solicitudes_servicio_select_cliente
  on public.solicitudes_servicio for select to authenticated
  using (
    exists (
      select 1 from public.clients c
      where c.id = cliente_id and c.auth_user_id = auth.uid()
    )
  );

drop policy if exists solicitudes_servicio_insert_staff on public.solicitudes_servicio;
create policy solicitudes_servicio_insert_staff
  on public.solicitudes_servicio for insert to authenticated
  with check (public.es_gerente() or public.tiene_permiso('solicitud.crear'));

drop policy if exists solicitudes_servicio_update_staff on public.solicitudes_servicio;
create policy solicitudes_servicio_update_staff
  on public.solicitudes_servicio for update to authenticated
  using (public.es_gerente() or public.tiene_permiso('solicitud.preciar'))
  with check (public.es_gerente() or public.tiene_permiso('solicitud.preciar'));

alter table public.publicaciones_pendientes enable row level security;
drop policy if exists publicaciones_pendientes_staff_all on public.publicaciones_pendientes;
create policy publicaciones_pendientes_staff_all
  on public.publicaciones_pendientes for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('publicacion.leer'))
  with check (public.es_gerente() or public.tiene_permiso('publicacion.leer'));

create or replace function public.cliente_solicitar_servicio(
  p_titulo text,
  p_descripcion text,
  p_tipo text,
  p_unidad text,
  p_cantidad numeric,
  p_ubicacion text default null,
  p_fecha_deseada date default null,
  p_cliente_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cliente_id uuid;
  v_id uuid;
begin
  select c.id into v_cliente_id
  from public.clients c
  where c.auth_user_id = auth.uid()
    and (p_cliente_id is null or c.id = p_cliente_id)
  limit 1;

  if v_cliente_id is null then
    raise exception 'No autorizado: el usuario no está vinculado a un cliente.';
  end if;

  if p_titulo is null or char_length(trim(p_titulo)) not between 4 and 160 then
    raise exception 'El título debe tener entre 4 y 160 caracteres.';
  end if;
  if p_descripcion is null or char_length(trim(p_descripcion)) not between 10 and 4000 then
    raise exception 'La descripción debe tener entre 10 y 4000 caracteres.';
  end if;
  if p_tipo is null or p_tipo not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then
    raise exception 'La línea de negocio no es válida.';
  end if;
  if p_unidad is null or p_unidad not in ('glb', 'm2', 'hora', 'dia', 'mes', 'entregable') then
    raise exception 'La unidad no es válida.';
  end if;
  if p_cantidad is null or p_cantidad <= 0 then
    raise exception 'La cantidad debe ser mayor a cero.';
  end if;

  insert into public.solicitudes_servicio (
    cliente_id, titulo, descripcion, tipo, unidad, cantidad,
    ubicacion, fecha_deseada, origen, creado_por
  ) values (
    v_cliente_id, trim(p_titulo), trim(p_descripcion), p_tipo, p_unidad, p_cantidad,
    nullif(trim(coalesce(p_ubicacion, '')), ''), p_fecha_deseada, 'CLIENTE', auth.uid()
  )
  returning id into v_id;

  return v_id;
end
$$;

create or replace function public.preciar_solicitud_servicio(
  p_solicitud_id uuid,
  p_precio numeric,
  p_ingeniero_id uuid default null,
  p_observacion text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_ingeniero_id uuid;
begin
  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada.';
  end if;
  if v_solicitud.estado not in ('PENDIENTE_PRECIO', 'COTIZADA') then
    raise exception 'La solicitud ya fue % y no se puede precio.', v_solicitud.estado;
  end if;
  if p_precio is null or p_precio <= 0 then
    raise exception 'El precio debe ser mayor a cero.';
  end if;
  if not public.es_gerente() and not public.tiene_permiso('solicitud.preciar') then
    raise exception 'No autorizado para preciar solicitudes de servicio.';
  end if;

  v_ingeniero_id := coalesce(p_ingeniero_id, v_solicitud.ingeniero_responsable_id);

  if public.es_gerente() then
    if v_ingeniero_id is not null
       and not exists (select 1 from public.staff_profiles where id = v_ingeniero_id) then
      raise exception 'El ingeniero responsable no existe.';
    end if;
  else
    if v_solicitud.ingeniero_responsable_id is not null
       and v_solicitud.ingeniero_responsable_id <> auth.uid() then
      raise exception 'Esta solicitud está asignada a otro ingeniero.';
    end if;
    v_ingeniero_id := auth.uid();
  end if;

  update public.solicitudes_servicio
  set precio_ingeniero = round(p_precio, 2),
      precio_observacion = nullif(trim(coalesce(p_observacion, '')), ''),
      ingeniero_responsable_id = v_ingeniero_id,
      estado = 'COTIZADA',
      preciado_por = auth.uid(),
      preciado_en = now(),
      updated_at = now()
  where id = p_solicitud_id;
end
$$;

create or replace function public.aprobar_precio_solicitud_servicio(
  p_solicitud_id uuid,
  p_precio_final numeric default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_precio numeric(14,2);
  v_subtotal numeric(14,2);
  v_service_line text;
  v_quotation_id uuid;
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede aprobar el precio de una solicitud.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada.';
  end if;
  if v_solicitud.estado <> 'COTIZADA' then
    raise exception 'La solicitud debe estar COTIZADA antes de aprobar el precio.';
  end if;

  v_precio := round(coalesce(p_precio_final, v_solicitud.precio_ingeniero), 2);
  if v_precio is null or v_precio <= 0 then
    raise exception 'El precio aprobado debe ser mayor a cero.';
  end if;

  v_subtotal := round(v_precio * v_solicitud.cantidad, 2);

  v_service_line := case v_solicitud.tipo
    when 'BIM' then 'consultoria'
    when 'OBRA' then 'obra'
    when 'ALQUILER' then 'alquiler'
    else 'mixto'
  end;

  insert into public.quotations (
    client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  ) values (
    v_solicitud.cliente_id, v_solicitud.tipo, v_service_line, v_solicitud.titulo,
    v_solicitud.descripcion, 'General', v_solicitud.cantidad, 'en_revision', 'ENVIADA',
    v_solicitud.moneda, v_subtotal, round(v_subtotal * 0.18, 2), v_subtotal + round(v_subtotal * 0.18, 2),
    'SOLICITUD-SERVICIO', v_solicitud.titulo, v_solicitud.unidad, v_precio,
    auth.uid(), v_solicitud.id, now(), now()
  )
  returning id into v_quotation_id;

  update public.solicitudes_servicio
  set estado = 'APROBADA',
      precio_aprobado = v_precio,
      cotizacion_id = v_quotation_id,
      aprobado_por = auth.uid(),
      aprobado_en = now(),
      updated_at = now()
  where id = p_solicitud_id;

  return v_quotation_id;
end
$$;

create or replace function public.rechazar_solicitud_servicio(
  p_solicitud_id uuid,
  p_motivo text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede rechazar una solicitud.';
  end if;
  if p_motivo is null or char_length(trim(p_motivo)) < 5 then
    raise exception 'Indica el motivo del rechazo.';
  end if;

  update public.solicitudes_servicio
  set estado = 'RECHAZADA',
      motivo_rechazo = trim(p_motivo),
      aprobado_por = auth.uid(),
      aprobado_en = now(),
      updated_at = now()
  where id = p_solicitud_id
    and estado in ('PENDIENTE_PRECIO', 'COTIZADA');

  if not found then
    raise exception 'La solicitud ya fue procesada.';
  end if;
end
$$;

grant select, insert, update, delete on public.solicitudes_servicio to authenticated;
grant execute on function public.cliente_solicitar_servicio(text, text, text, text, numeric, text, date, uuid) to authenticated;
grant execute on function public.preciar_solicitud_servicio(uuid, numeric, uuid, text) to authenticated;
grant execute on function public.aprobar_precio_solicitud_servicio(uuid, numeric) to authenticated;
grant execute on function public.rechazar_solicitud_servicio(uuid, text) to authenticated;

notify pgrst, 'reload schema';

commit;
