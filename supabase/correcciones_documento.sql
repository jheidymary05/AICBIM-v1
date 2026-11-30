-- ============================================================================
-- AIC BIM · CORRECCIONES DEL DOCUMENTO DE CORRECCIONES (C1-C22)
-- ============================================================================
-- Este script complementa las Partes 1 a 10. Es idempotente y debe ejecutarse
-- DESPUÉS de: roles_permisos_aprobacion.sql, consultoria_bim.sql,
-- obras_civiles.sql, maquinaria_equipos.sql, logistica_personal.sql,
-- finanzas_reportes.sql y complementos_parte10.sql.
--
-- No elimina projects.tipo físicamente todavía: se conserva como columna
-- legada de compatibilidad. La fuente de verdad pasa a ser linea_negocio.
-- Cuando el frontend deje de escribir projects.tipo, ejecutar:
--   alter table public.projects drop column if exists tipo;
-- ============================================================================

begin;

-- ============================================================================
-- C1. IDs GENERADOS EN EL DISPOSITIVO
-- ============================================================================
do $$
declare
  r record;
begin
  -- Tablas sincronizables: si tienen sync_status, el id UUID lo genera el
  -- dispositivo. Se elimina el default gen_random_uuid().
  for r in
    select c.table_name
    from information_schema.columns c
    join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name
    where c.table_schema = 'public'
      and c.column_name = 'id'
      and c.data_type = 'uuid'
      and c.column_default like 'gen_random_uuid%'
      and t.table_type = 'BASE TABLE'
      and exists (
        select 1 from information_schema.columns s
        where s.table_schema = c.table_schema
          and s.table_name = c.table_name
          and s.column_name = 'sync_status'
      )
  loop
    null; -- NO se quita el default gen_random_uuid(): el servidor también inserta filas sin id (C1)
  end loop;
end $$;

do $$
declare
  v_table text;
begin
  foreach v_table in array array['clients', 'contracts', 'quotations', 'payment_milestones'] loop
    if to_regclass('public.' || v_table) is not null then
      null; -- ídem: se conserva el default
    end if;
  end loop;
end $$;

-- ============================================================================
-- C3. LÍNEA DE NEGOCIO ÚNICA
-- ============================================================================
alter table public.clients
  add column if not exists linea_negocio text not null default 'BIM';

alter table public.clients drop constraint if exists clients_linea_negocio_check;
alter table public.clients
  add constraint clients_linea_negocio_check
  check (linea_negocio in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO'));

alter table public.contracts
  add column if not exists linea_negocio text,
  add column if not exists modalidad text not null default 'SUMA_ALZADA';

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'contracts' and column_name = 'service_line'
  ) then
    execute $sql$
      update public.contracts
      set linea_negocio = case
        when linea_negocio is not null then linea_negocio
        when service_line = 'consultoria' then 'BIM'
        when service_line = 'obra' then 'OBRA'
        when service_line = 'alquiler' then 'ALQUILER'
        when service_line = 'mixto' then 'MIXTO'
        else 'BIM'
      end
      where linea_negocio is null
    $sql$;
  else
    update public.contracts set linea_negocio = coalesce(linea_negocio, 'BIM');
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'contracts' and column_name = 'tipo'
  ) then
    execute $sql$
      update public.contracts
      set modalidad = case
        when modalidad is distinct from 'SUMA_ALZADA' then modalidad
        when tipo in ('ALQUILER', 'ALQUILER_MAQUINARIA') then 'ALQUILER'
        when tipo in ('POR_HORAS', 'HORAS') then 'POR_HORAS'
        when tipo in ('PRECIOS_UNITARIOS', 'UNITARIOS') then 'PRECIOS_UNITARIOS'
        else 'SUMA_ALZADA'
      end
    $sql$;
  end if;
end $$;

update public.contracts set linea_negocio = 'BIM' where linea_negocio is null;
update public.contracts
set modalidad = 'ALQUILER'
where linea_negocio = 'ALQUILER' and modalidad <> 'ALQUILER';

alter table public.contracts alter column linea_negocio set not null;
alter table public.contracts drop constraint if exists contracts_linea_negocio_check;
alter table public.contracts
  add constraint contracts_linea_negocio_check
  check (linea_negocio in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO'));
alter table public.contracts drop constraint if exists contracts_modalidad_check;
alter table public.contracts
  add constraint contracts_modalidad_check
  check (modalidad in ('SUMA_ALZADA', 'PRECIOS_UNITARIOS', 'POR_HORAS', 'ALQUILER'));

-- service_line legado de contratos: se amplía para no bloquear ALQUILER/MIXTO.
do $$
declare
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.contracts'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%service_line%'
  loop
    execute format('alter table public.contracts drop constraint %I', r.conname);
  end loop;
end $$;
update public.contracts
set service_line = case linea_negocio
  when 'OBRA' then 'obra'
  when 'ALQUILER' then 'alquiler'
  when 'MIXTO' then 'mixto'
  else 'consultoria'
end
where service_line is distinct from case linea_negocio
  when 'OBRA' then 'obra'
  when 'ALQUILER' then 'alquiler'
  when 'MIXTO' then 'mixto'
  else 'consultoria'
end;

alter table public.contracts
  add constraint contracts_service_line_check
  check (service_line in ('consultoria', 'obra', 'alquiler', 'mixto'));

-- service_line legado de proyectos y cotizaciones: también debe aceptar las
-- líneas nuevas para no romper la compatibilidad mientras Angular migra.
do $$
declare
  r record;
  v_tabla text;
begin
  foreach v_tabla in array array['projects', 'quotations'] loop
    for r in
      select conname
      from pg_constraint
      where conrelid = ('public.' || v_tabla)::regclass
        and contype = 'c'
        and pg_get_constraintdef(oid) ilike '%service_line%'
    loop
      execute format('alter table public.%I drop constraint %I', v_tabla, r.conname);
    end loop;
  end loop;
end $$;

update public.projects
set service_line = case
  when service_line in ('consultoria', 'obra', 'alquiler', 'mixto') then service_line
  when service_line in ('mixta', 'mixto') then 'mixto'
  when service_line ilike 'alquiler%' then 'alquiler'
  else 'consultoria'
end
where service_line is not null
  and service_line not in ('consultoria', 'obra', 'alquiler', 'mixto');

update public.quotations
set service_line = case
  when service_line in ('consultoria', 'obra', 'alquiler', 'mixto') then service_line
  when service_line in ('mixta', 'mixto') then 'mixto'
  when service_line ilike 'alquiler%' then 'alquiler'
  else 'consultoria'
end
where service_line is not null
  and service_line not in ('consultoria', 'obra', 'alquiler', 'mixto');

alter table public.projects
  add constraint projects_service_line_check
  check (service_line in ('consultoria', 'obra', 'alquiler', 'mixto'));
alter table public.quotations
  add constraint quotations_service_line_check
  check (service_line in ('consultoria', 'obra', 'alquiler', 'mixto'));

alter table public.quotations
  add column if not exists tipo text,
  add column if not exists estado_comercial text,
  add column if not exists fecha_vencimiento_comercial date,
  add column if not exists version_comercial integer not null default 1,
  add column if not exists publicada_en timestamptz,
  add column if not exists moneda char(3) not null default 'PEN',
  add column if not exists subtotal numeric(14,2) not null default 0,
  add column if not exists igv numeric(14,2) not null default 0,
  add column if not exists total numeric(14,2) not null default 0,
  add column if not exists servicio_detraccion_id uuid references public.detraccion_tipos(id) on delete set null;

update public.quotations
set tipo = case
  when tipo in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then tipo
  when tipo in ('CONSULTORIA', 'CONSULTORÍA') then 'BIM'
  when tipo in ('OBRA', 'OBRA_CIVIL') then 'OBRA'
  when tipo in ('ALQUILER_MAQUINARIA', 'MAQUINARIA', 'ALQUILER') then 'ALQUILER'
  when tipo in ('MIXTA', 'MIXTO') then 'MIXTO'
  when service_line = 'consultoria' then 'BIM'
  when service_line = 'obra' then 'OBRA'
  when service_line = 'alquiler' then 'ALQUILER'
  else 'BIM'
end
where tipo is null or tipo not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO');

alter table public.quotations alter column tipo set not null;
alter table public.quotations drop constraint if exists quotations_tipo_check;
alter table public.quotations
  add constraint quotations_tipo_check
  check (tipo in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO'));
update public.quotations
set estado_comercial = case
  when upper(trim(estado_comercial)) in ('ENVIADO', 'ENVIADA_CLIENTE', 'PENDIENTE', 'PENDIENTE_CLIENTE') then 'ENVIADA'
  when upper(trim(estado_comercial)) in ('ACEPTADO', 'CONFORME') then 'ACEPTADA_CLIENTE'
  when upper(trim(estado_comercial)) in ('RECHAZADO', 'OBSERVADO') then 'RECHAZADA_CLIENTE'
  else null
end
where estado_comercial is not null
  and estado_comercial not in (
    'EN_REVISION', 'ENVIADA', 'OBSERVADA_POR_CLIENTE',
    'ACEPTADA', 'RECHAZADA', 'VENCIDA',
    'ACEPTADA_CLIENTE', 'RECHAZADA_CLIENTE'
  );

alter table public.quotations drop constraint if exists quotations_estado_comercial_check;
alter table public.quotations
  add constraint quotations_estado_comercial_check
  check (
    estado_comercial is null
    or estado_comercial in (
      'EN_REVISION', 'ENVIADA', 'OBSERVADA_POR_CLIENTE',
      'ACEPTADA', 'RECHAZADA', 'VENCIDA',
      'ACEPTADA_CLIENTE', 'RECHAZADA_CLIENTE'
    )
  );

-- Compatibilidad de escritura: las pantallas antiguas siguen enviando
-- service_line. El trigger completa linea_negocio/modalidad o tipo sin romper
-- el contrato nuevo. La fuente de verdad sigue siendo linea_negocio/tipo.
create or replace function public.preparar_contrato_linea()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.linea_negocio is null or new.linea_negocio not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then
    new.linea_negocio := case new.service_line
      when 'obra' then 'OBRA'
      when 'alquiler' then 'ALQUILER'
      when 'mixto' then 'MIXTO'
      else 'BIM'
    end;
  end if;

  new.service_line := case new.linea_negocio
    when 'OBRA' then 'obra'
    when 'ALQUILER' then 'alquiler'
    when 'MIXTO' then 'mixto'
    else 'consultoria'
  end;

  if new.linea_negocio = 'ALQUILER' then
    new.modalidad := 'ALQUILER';
  elsif new.modalidad is null or new.modalidad not in ('SUMA_ALZADA', 'PRECIOS_UNITARIOS', 'POR_HORAS', 'ALQUILER') then
    new.modalidad := 'SUMA_ALZADA';
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_contrato_linea on public.contracts;
create trigger preparar_contrato_linea
  before insert or update on public.contracts
  for each row execute function public.preparar_contrato_linea();

create or replace function public.preparar_cotizacion_linea()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.tipo is null or new.tipo not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then
    new.tipo := case new.service_line
      when 'obra' then 'OBRA'
      when 'alquiler' then 'ALQUILER'
      when 'mixto' then 'MIXTO'
      else 'BIM'
    end;
  end if;

  new.service_line := case new.tipo
    when 'OBRA' then 'obra'
    when 'ALQUILER' then 'alquiler'
    when 'MIXTO' then 'mixto'
    else 'consultoria'
  end;

  return new;
end;
$$;

drop trigger if exists preparar_cotizacion_linea on public.quotations;
create trigger preparar_cotizacion_linea
  before insert or update on public.quotations
  for each row execute function public.preparar_cotizacion_linea();

do $$
declare
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.servicios_catalogo'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%linea_negocio%'
  loop
    execute format('alter table public.servicios_catalogo drop constraint %I', r.conname);
  end loop;
end $$;
update public.servicios_catalogo
set linea_negocio = 'ALQUILER'
where linea_negocio = 'MAQUINARIA';
alter table public.servicios_catalogo
  add constraint servicios_catalogo_linea_negocio_check
  check (linea_negocio in ('BIM', 'OBRA', 'ALQUILER'));

-- ============================================================================
-- C2. PROYECTO PADRE Y OBRA HIJA
-- ============================================================================
alter table public.projects
  add column if not exists linea_negocio text;

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'projects' and column_name = 'tipo'
  ) then
    execute $sql$
      update public.projects
      set linea_negocio = case
        when linea_negocio in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then linea_negocio
        when tipo = 'OBRA' then 'OBRA'
        when tipo = 'MIXTO' then 'MIXTO'
        when tipo = 'CONSULTORIA' then 'BIM'
        when service_line = 'obra' then 'OBRA'
        when service_line = 'consultoria' then 'BIM'
        when service_line = 'alquiler' then 'ALQUILER'
        when service_line = 'mixto' then 'MIXTO'
        else 'BIM'
      end
      where linea_negocio is null or linea_negocio not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO')
    $sql$;
  else
    execute $sql$
      update public.projects
      set linea_negocio = case
        when linea_negocio in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then linea_negocio
        when service_line = 'obra' then 'OBRA'
        when service_line = 'alquiler' then 'ALQUILER'
        when service_line = 'mixto' then 'MIXTO'
        else 'BIM'
      end
      where linea_negocio is null or linea_negocio not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO')
    $sql$;
  end if;
end $$;

alter table public.projects alter column linea_negocio set not null;
alter table public.projects drop constraint if exists projects_linea_negocio_check;
alter table public.projects
  add constraint projects_linea_negocio_check
  check (linea_negocio in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO'));

create table if not exists public.obras (
  id bigint primary key references public.projects(id) on delete cascade,
  proyecto_id bigint not null unique references public.projects(id) on delete cascade,
  codigo text,
  nombre text,
  residente_id uuid references public.staff_profiles(id) on delete set null,
  supervisor_externo text,
  plazo_dias integer,
  fecha_inicio date,
  fecha_fin date,
  fecha_entrega_terreno date,
  monto_contrato numeric(14,2) not null default 0 check (monto_contrato >= 0),
  estado text not null default 'PLANIFICADO'
    check (estado in ('PLANIFICADO', 'EN_EJECUCION', 'PAUSADO', 'CERRADO', 'CANCELADO')),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO'
    check (sync_status in ('PENDIENTE', 'SINCRONIZADO', 'CONFLICTO')),
  version integer not null default 1
);

create index if not exists obras_proyecto_idx on public.obras (proyecto_id);
create index if not exists obras_estado_idx on public.obras (estado);

insert into public.obras
  (id, proyecto_id, codigo, nombre, residente_id, supervisor_externo, plazo_dias,
   fecha_inicio, fecha_fin, fecha_entrega_terreno, monto_contrato, estado)
select
  p.id,
  p.id,
  p.project_code,
  p.title,
  p.residente_id,
  p.supervisor_externo,
  p.plazo_dias,
  p.fecha_inicio,
  p.fecha_fin,
  p.fecha_entrega_terreno,
  coalesce(p.monto_contrato, 0),
  case
    when p.estado = 'CERRADO' then 'CERRADO'
    when p.estado = 'PAUSADO' then 'PAUSADO'
    when p.estado = 'CANCELADO' then 'CANCELADO'
    when p.estado = 'EN_EJECUCION' then 'EN_EJECUCION'
    else 'PLANIFICADO'
  end
from public.projects p
where p.deleted_at is null
  and p.linea_negocio in ('OBRA', 'MIXTO')
on conflict (id) do nothing;

create or replace function public.crear_obra_para_proyecto(p_proyecto_id bigint)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_project public.projects%rowtype;
  v_obra_id bigint;
begin
  select * into v_project
  from public.projects
  where id = p_proyecto_id and deleted_at is null;

  if not found then
    raise exception 'El proyecto % no existe.', p_proyecto_id;
  end if;

  if v_project.linea_negocio not in ('OBRA', 'MIXTO') then
    raise exception 'Solo un proyecto OBRA o MIXTO puede tener una obra asociada.';
  end if;

  insert into public.obras
    (id, proyecto_id, codigo, nombre, residente_id, supervisor_externo, plazo_dias,
     fecha_inicio, fecha_fin, fecha_entrega_terreno, monto_contrato, estado, created_by)
  values
    (v_project.id, v_project.id, v_project.project_code, v_project.title,
     v_project.residente_id, v_project.supervisor_externo, v_project.plazo_dias,
     v_project.fecha_inicio, v_project.fecha_fin, v_project.fecha_entrega_terreno,
     coalesce(v_project.monto_contrato, 0),
     case
       when v_project.estado = 'CERRADO' then 'CERRADO'
       when v_project.estado = 'PAUSADO' then 'PAUSADO'
       when v_project.estado = 'CANCELADO' then 'CANCELADO'
       when v_project.estado = 'EN_EJECUCION' then 'EN_EJECUCION'
       else 'PLANIFICADO'
     end,
     auth.uid())
  on conflict (proyecto_id) do update
  set nombre = excluded.nombre,
      codigo = excluded.codigo,
      updated_at = now(),
      updated_by = auth.uid()
  returning id into v_obra_id;

  insert into public.centros_costo (tipo, ref_id, nombre)
  values ('OBRA', v_obra_id::text, v_project.title)
  on conflict (tipo, ref_id) do nothing;

  if v_project.linea_negocio = 'MIXTO' then
    insert into public.centros_costo (tipo, ref_id, nombre)
    values ('PROYECTO_BIM', v_project.id::text, v_project.title)
    on conflict (tipo, ref_id) do nothing;
  end if;

  return v_obra_id;
end;
$$;

-- Trigger de compatibilidad: linea_negocio manda; tipo queda como espejo.
create or replace function public.sync_proyecto_estado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.centro_costo_id := coalesce(new.centro_costo_id, new.id);

  if new.linea_negocio is null or new.linea_negocio not in ('BIM', 'OBRA', 'ALQUILER', 'MIXTO') then
    new.linea_negocio := case
      when new.service_line = 'obra' then 'OBRA'
      when new.service_line = 'alquiler' then 'ALQUILER'
      when new.service_line = 'mixto' then 'MIXTO'
      else 'BIM'
    end;
  end if;

  -- Columna legada. No es la fuente de verdad.
  new.tipo := case new.linea_negocio
    when 'BIM' then 'CONSULTORIA'
    when 'OBRA' then 'OBRA'
    when 'ALQUILER' then 'CONSULTORIA'
    when 'MIXTO' then 'MIXTO'
    else 'CONSULTORIA'
  end;

  new.service_line := case new.linea_negocio
    when 'OBRA' then 'obra'
    when 'ALQUILER' then 'alquiler'
    when 'MIXTO' then 'mixto'
    else 'consultoria'
  end;

  if tg_op = 'INSERT' then
    new.estado := coalesce(
      new.estado,
      case new.status
        when 'En revisión' then 'PLANIFICADO'
        when 'En progreso' then 'EN_EJECUCION'
        when 'Aprobado' then 'EN_EJECUCION'
        when 'Completado' then 'CERRADO'
        when 'Suspendido' then 'PAUSADO'
        else 'PLANIFICADO'
      end
    );
    new.status := coalesce(new.status, case new.estado
        when 'PLANIFICADO' then 'En revisión'
        when 'EN_EJECUCION' then 'En progreso'
        when 'EN_REVISION' then 'En progreso'
        when 'PAUSADO' then 'Suspendido'
        when 'CERRADO' then 'Completado'
        when 'CANCELADO' then 'Completado'
        else 'En progreso'
      end);
  else
    if new.estado is distinct from old.estado then
      new.status := case new.estado
        when 'PLANIFICADO' then 'En revisión'
        when 'EN_EJECUCION' then 'En progreso'
        when 'EN_REVISION' then 'En progreso'
        when 'PAUSADO' then 'Suspendido'
        when 'CERRADO' then 'Completado'
        when 'CANCELADO' then 'Completado'
        else new.status
      end;
    elsif new.status is distinct from old.status then
      new.estado := case new.status
        when 'En revisión' then 'PLANIFICADO'
        when 'En progreso' then 'EN_EJECUCION'
        when 'Aprobado' then 'EN_EJECUCION'
        when 'Completado' then 'CERRADO'
        when 'Suspendido' then 'PAUSADO'
        else new.estado
      end;
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists sync_proyecto_estado on public.projects;
create trigger sync_proyecto_estado
  before insert or update on public.projects
  for each row execute function public.sync_proyecto_estado();

-- ============================================================================
-- C5. CENTROS DE COSTO
-- ============================================================================
create table if not exists public.centros_costo (
  id bigint generated always as identity primary key,
  tipo text not null
    check (tipo in ('PROYECTO_BIM', 'OBRA', 'CONTRATO_ALQUILER', 'GENERAL')),
  ref_id text not null,
  nombre text,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tipo, ref_id)
);

insert into public.centros_costo (tipo, ref_id, nombre)
values ('GENERAL', 'GENERAL', 'Gastos generales de oficina')
on conflict (tipo, ref_id) do nothing;

insert into public.centros_costo (tipo, ref_id, nombre)
select 'PROYECTO_BIM', p.id::text, p.title
from public.projects p
where p.linea_negocio in ('BIM', 'MIXTO') and p.deleted_at is null
on conflict (tipo, ref_id) do nothing;

insert into public.centros_costo (tipo, ref_id, nombre)
select 'OBRA', o.id::text, o.nombre
from public.obras o
where o.deleted_at is null
on conflict (tipo, ref_id) do nothing;

insert into public.centros_costo (tipo, ref_id, nombre)
select 'CONTRATO_ALQUILER', c.id::text, c.title
from public.contracts c
where c.linea_negocio = 'ALQUILER'
on conflict (tipo, ref_id) do nothing;

create or replace function public.centro_costo_id(p_tipo text, p_ref_id text)
returns bigint
language sql
stable
security definer
set search_path = public
as $$
  select id
  from public.centros_costo
  where tipo = p_tipo and ref_id = p_ref_id
  limit 1;
$$;

alter table public.costos_obra
  add column if not exists centro_costo_id bigint references public.centros_costo(id) on delete set null;

update public.costos_obra c
set centro_costo_id = cc.id
from public.centros_costo cc
where c.centro_costo_id is null
  and c.obra_id is not null
  and cc.tipo = 'OBRA'
  and cc.ref_id = c.obra_id::text;

create index if not exists costos_obra_centro_idx
  on public.costos_obra (centro_costo_id, fecha desc);

-- ============================================================================
-- C4. CONTRATOS DE ALQUILER
-- ============================================================================
alter table public.asignacion_equipo
  add column if not exists contrato_id uuid references public.contracts(id) on delete set null;

alter table public.partes_maquinaria
  add column if not exists contrato_id uuid references public.contracts(id) on delete set null,
  add column if not exists centro_costo_contrato_id bigint references public.centros_costo(id) on delete set null;

do $$
begin
  if to_regclass('public.cotizaciones_alquiler') is not null then
    execute 'alter table public.cotizaciones_alquiler add column if not exists contrato_id uuid references public.contracts(id) on delete set null';
  end if;
  if to_regclass('public.valorizaciones_alquiler') is not null then
    execute 'alter table public.valorizaciones_alquiler add column if not exists contrato_id uuid references public.contracts(id) on delete set null';
    execute 'alter table public.valorizaciones_alquiler add column if not exists conformidad_cliente boolean not null default false';
    execute 'alter table public.valorizaciones_alquiler add column if not exists conformidad_registrada_por uuid references auth.users(id) on delete set null';
    execute 'alter table public.valorizaciones_alquiler add column if not exists conformidad_registrada_en timestamptz';
  end if;
  if to_regclass('public.facturas_alquiler') is not null then
    execute 'alter table public.facturas_alquiler add column if not exists contrato_id uuid references public.contracts(id) on delete set null';
  end if;
end $$;

create or replace function public.asignar_centro_costo_parte_alquiler()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cc bigint;
begin
  if new.modalidad = 'ALQUILER_TERCERO' and new.contrato_id is not null then
    select public.centro_costo_id('CONTRATO_ALQUILER', new.contrato_id::text)
    into v_cc;

    if v_cc is null then
      insert into public.centros_costo (tipo, ref_id, nombre)
      select 'CONTRATO_ALQUILER', new.contrato_id::text, c.title
      from public.contracts c
      where c.id = new.contrato_id
      on conflict (tipo, ref_id) do nothing;

      select public.centro_costo_id('CONTRATO_ALQUILER', new.contrato_id::text)
      into v_cc;
    end if;
  end if;

  new.centro_costo_contrato_id := v_cc;
  return new;
end;
$$;

drop trigger if exists asignar_centro_costo_parte_alquiler on public.partes_maquinaria;
create trigger asignar_centro_costo_parte_alquiler
  before insert or update of modalidad, contrato_id on public.partes_maquinaria
  for each row execute function public.asignar_centro_costo_parte_alquiler();

create or replace function public.aplicar_costo_parte_alquiler()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.estado = 'APROBADO'
     and new.modalidad = 'ALQUILER_TERCERO'
     and new.contrato_id is not null
     and new.costo_total > 0 then
    insert into public.costos_obra
      (obra_id, centro_costo_id, equipo_id, parte_id, origen, origen_id, fecha,
       categoria, descripcion, monto, created_by)
    values
      (null, new.centro_costo_contrato_id, new.equipo_id, new.id,
       'PARTE_MAQUINARIA_ALQUILER', new.id::text, new.fecha, 'MAQUINARIA',
       'Parte de maquinaria de alquiler N° ' || coalesce(new.numero::text, ''),
       new.costo_total, auth.uid())
    on conflict (origen, origen_id) do update
    set centro_costo_id = excluded.centro_costo_id,
        monto = excluded.monto,
        fecha = excluded.fecha,
        descripcion = excluded.descripcion,
        updated_at = now();
  end if;
  return new;
end;
$$;

drop trigger if exists aplicar_costo_parte_alquiler on public.partes_maquinaria;
create trigger aplicar_costo_parte_alquiler
  after insert or update of estado, costo_total, contrato_id
  on public.partes_maquinaria
  for each row execute function public.aplicar_costo_parte_alquiler();

-- ============================================================================
-- C6. REVISIÓN TÉCNICA PREVIA
-- ============================================================================
alter table public.tipos_documento_config
  add column if not exists revisor_previo_rol text;

alter table public.aprobaciones
  add column if not exists revision_tecnica_por uuid,
  add column if not exists revision_tecnica_en timestamptz,
  add column if not exists revision_tecnica_comentario text;

do $$
declare
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.aprobaciones'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%estado%'
  loop
    execute format('alter table public.aprobaciones drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.aprobaciones
  add constraint aprobaciones_estado_check
  check (estado in (
    'BORRADOR', 'REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO',
    'APROBADO', 'PUBLICADO', 'ANULADO'
  ));

update public.tipos_documento_config
set revisor_previo_rol = 'ING'
where tipo in ('valorizacion', 'subcontrato_valorizacion');

create or replace function public.tiene_rol_codigo(p_rol text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.usuario_rol
    where usuario_id = auth.uid() and rol_codigo = p_rol and activo
  )
  or (
    not exists (select 1 from public.usuario_rol where usuario_id = auth.uid() and activo)
    and exists (
      select 1 from public.staff_profiles
      where id = auth.uid()
        and (
          (p_rol = 'GER' and role in ('admin', 'gerencia'))
          or (p_rol = 'ADM' and role = 'admin')
          or (p_rol = 'ING' and role in ('coordinador', 'especialista_bim'))
          or (p_rol = 'RES' and role in ('residente_obra', 'supervisor'))
        )
    )
  );
$$;

create or replace function public.puede_revisar_tecnica(p_tipo text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.tipos_documento_config c
    where c.tipo = p_tipo
      and c.activo
      and c.revisor_previo_rol is not null
      and public.tiene_rol_codigo(c.revisor_previo_rol)
  );
$$;

create or replace function public.validar_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_config public.tipos_documento_config%rowtype;
begin
  if auth.uid() is null then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.estado := coalesce(new.estado, 'BORRADOR');
    if new.estado <> 'BORRADOR' then
      raise exception 'Una aprobación nueva debe nacer en BORRADOR';
    end if;
    new.solicitado_por := coalesce(new.solicitado_por, auth.uid());
    new.created_at := coalesce(new.created_at, now());
    new.updated_at := now();
    return new;
  end if;

  new.entidad := old.entidad;
  new.entidad_id := old.entidad_id;
  new.version := old.version;
  new.solicitado_por := old.solicitado_por;
  new.created_at := old.created_at;
  new.updated_at := now();

  if new.estado is not distinct from old.estado then
    return new;
  end if;

  select * into v_config
  from public.tipos_documento_config
  where tipo = old.entidad;

  if not (
    (old.estado = 'BORRADOR' and new.estado in ('REVISION_TECNICA', 'EN_REVISION', 'ANULADO')) or
    (old.estado = 'REVISION_TECNICA' and new.estado in ('EN_REVISION', 'OBSERVADO', 'ANULADO')) or
    (old.estado = 'EN_REVISION' and new.estado in ('OBSERVADO', 'APROBADO', 'ANULADO')) or
    (old.estado = 'OBSERVADO' and new.estado in ('BORRADOR', 'REVISION_TECNICA', 'EN_REVISION', 'ANULADO')) or
    (old.estado = 'APROBADO' and new.estado in ('PUBLICADO', 'ANULADO')) or
    (old.estado = 'PUBLICADO' and new.estado = 'ANULADO')
  ) then
    raise exception 'Transición de % a % no permitida', old.estado, new.estado;
  end if;

  if new.estado in ('OBSERVADO', 'ANULADO')
     and coalesce(btrim(new.comentario), '') = '' then
    raise exception 'El comentario o motivo es obligatorio para %', new.estado;
  end if;

  if new.estado = 'REVISION_TECNICA' then
    if old.estado not in ('BORRADOR', 'OBSERVADO') then
      raise exception 'Solo un documento en borrador u observado puede ir a revisión técnica';
    end if;
    if coalesce(v_config.revisor_previo_rol, '') = '' then
      raise exception 'El tipo de documento % no tiene revisor técnico configurado', old.entidad;
    end if;
    if auth.uid() <> old.solicitado_por and not public.es_gerente() then
      raise exception 'Solo el autor puede enviar el documento a revisión técnica';
    end if;
    new.solicitado_en := coalesce(new.solicitado_en, now());
    return new;
  end if;

  if new.estado = 'EN_REVISION' then
    if old.estado = 'REVISION_TECNICA' then
      if not public.puede_revisar_tecnica(old.entidad) then
        raise exception 'No autorizado para la revisión técnica de %', old.entidad;
      end if;
      new.revision_tecnica_por := coalesce(new.revision_tecnica_por, auth.uid());
      new.revision_tecnica_en := coalesce(new.revision_tecnica_en, now());
    else
      if coalesce(v_config.revisor_previo_rol, '') <> '' then
        raise exception 'El documento % requiere revisión técnica previa', old.entidad;
      end if;
      if auth.uid() <> old.solicitado_por and not public.es_gerente() then
        raise exception 'Solo el autor puede enviar el documento a revisión';
      end if;
    end if;
    new.solicitado_en := coalesce(new.solicitado_en, now());
    return new;
  end if;

  if new.estado = 'OBSERVADO' and old.estado = 'REVISION_TECNICA' then
    if not public.puede_revisar_tecnica(old.entidad) then
      raise exception 'No autorizado para observar en revisión técnica';
    end if;
    new.revision_tecnica_por := coalesce(new.revision_tecnica_por, auth.uid());
    new.revision_tecnica_en := coalesce(new.revision_tecnica_en, now());
    new.revision_tecnica_comentario := new.comentario;
    new.resuelto_por := coalesce(new.resuelto_por, auth.uid());
    new.resuelto_en := coalesce(new.resuelto_en, now());
    return new;
  end if;

  if new.estado in ('OBSERVADO', 'APROBADO', 'ANULADO') then
    if not public.puede_aprobar(old.entidad, old.solicitado_por) then
      raise exception 'No autorizado a resolver esta aprobación';
    end if;
    new.resuelto_por := coalesce(new.resuelto_por, auth.uid());
    new.resuelto_en := coalesce(new.resuelto_en, now());
  end if;

  if new.estado = 'PUBLICADO' then
    if not public.puede_publicar(old.entidad) then
      raise exception 'No autorizado a publicar este tipo de documento';
    end if;
    new.resuelto_por := coalesce(new.resuelto_por, auth.uid());
    new.resuelto_en := coalesce(new.resuelto_en, now());
  end if;

  return new;
end;
$$;

drop trigger if exists trg_validar_aprobacion on public.aprobaciones;
create trigger trg_validar_aprobacion
before insert or update on public.aprobaciones
for each row execute function public.validar_aprobacion();

create or replace function public.enviar_aprobacion(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tipo text;
  v_estado text;
  v_revisor text;
begin
  select a.entidad,
         case when c.revisor_previo_rol is null then 'EN_REVISION' else 'REVISION_TECNICA' end
  into v_tipo, v_estado
  from public.aprobaciones a
  left join public.tipos_documento_config c on c.tipo = a.entidad
  where a.id = p_id
    and a.solicitado_por = auth.uid()
    and a.estado in ('BORRADOR', 'OBSERVADO');

  if v_tipo is null then
    raise exception 'No se encontró una aprobación propia en estado editable';
  end if;

  update public.aprobaciones
  set estado = v_estado, solicitado_en = coalesce(solicitado_en, now())
  where id = p_id;
end;
$$;

create or replace function public.revisar_aprobacion_tecnica(
  p_id uuid,
  p_aprobar boolean,
  p_comentario text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ap public.aprobaciones%rowtype;
begin
  select * into v_ap from public.aprobaciones where id = p_id for update;
  if not found then
    raise exception 'Aprobación no encontrada';
  end if;
  if v_ap.estado <> 'REVISION_TECNICA' then
    raise exception 'La aprobación no está en revisión técnica';
  end if;
  if not public.puede_revisar_tecnica(v_ap.entidad) then
    raise exception 'No autorizado para la revisión técnica de %', v_ap.entidad;
  end if;
  if not p_aprobar and coalesce(btrim(p_comentario), '') = '' then
    raise exception 'Indica el motivo de la observación técnica';
  end if;

  update public.aprobaciones
  set estado = case when p_aprobar then 'EN_REVISION' else 'OBSERVADO' end,
      comentario = case when p_aprobar then comentario else p_comentario end,
      revision_tecnica_por = auth.uid(),
      revision_tecnica_en = now(),
      revision_tecnica_comentario = p_comentario,
      resuelto_por = case when p_aprobar then null else auth.uid() end,
      resuelto_en = case when p_aprobar then null else now() end
  where id = p_id;
end;
$$;

create or replace function public.observar_aprobacion(
  p_id uuid,
  p_comentario text,
  p_observaciones jsonb default '[]'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_aprobacion record;
  v_item jsonb;
begin
  if coalesce(btrim(p_comentario), '') = '' then
    raise exception 'El comentario de la observación es obligatorio';
  end if;

  select * into v_aprobacion from public.aprobaciones where id = p_id for update;
  if not found then
    raise exception 'Aprobación no encontrada';
  end if;
  if v_aprobacion.estado not in ('REVISION_TECNICA', 'EN_REVISION') then
    raise exception 'Solo se puede observar un documento en revisión';
  end if;
  if v_aprobacion.estado = 'REVISION_TECNICA' then
    if not public.puede_revisar_tecnica(v_aprobacion.entidad) then
      raise exception 'No autorizado a observar en revisión técnica';
    end if;
  elsif not public.puede_aprobar(v_aprobacion.entidad, v_aprobacion.solicitado_por) then
    raise exception 'No autorizado a observar este documento';
  end if;

  update public.aprobaciones
  set estado = 'OBSERVADO',
      comentario = p_comentario,
      resuelto_por = auth.uid(),
      resuelto_en = now(),
      revision_tecnica_comentario = case
        when v_aprobacion.estado = 'REVISION_TECNICA' then p_comentario
        else revision_tecnica_comentario
      end
  where id = p_id;

  for v_item in select value from jsonb_array_elements(coalesce(p_observaciones, '[]'::jsonb)) loop
    insert into public.observaciones (aprobacion_id, seccion_o_campo, texto, created_by)
    values (
      p_id,
      nullif(v_item ->> 'seccion_o_campo', ''),
      coalesce(nullif(v_item ->> 'texto', ''), p_comentario),
      auth.uid()
    );
  end loop;
end;
$$;

create or replace function public.aprobar_aprobacion(
  p_id uuid,
  p_comentario text default null,
  p_snapshot jsonb default null,
  p_archivos jsonb default '[]'::jsonb,
  p_cliente_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_aprobacion record;
  v_config record;
  v_estado text := 'APROBADO';
  v_publicacion_id uuid;
begin
  select * into v_aprobacion
  from public.aprobaciones
  where id = p_id
  for update;

  if not found then
    raise exception 'Aprobación no encontrada';
  end if;
  if v_aprobacion.estado <> 'EN_REVISION' then
    raise exception 'Solo se puede aprobar un documento EN_REVISION';
  end if;
  if not public.puede_aprobar(v_aprobacion.entidad, v_aprobacion.solicitado_por) then
    raise exception 'No autorizado a aprobar este documento';
  end if;

  select * into v_config from public.tipos_documento_config where tipo = v_aprobacion.entidad;
  if v_config.auto_publicar_al_aprobar
     and p_snapshot is not null
     and p_cliente_id is not null
     and public.puede_publicar(v_aprobacion.entidad) then
    v_estado := 'PUBLICADO';
  end if;

  -- La máquina de estados solo permite EN_REVISION -> APROBADO y
  -- APROBADO -> PUBLICADO. Por eso la publicación automática se hace en dos
  -- pasos dentro de la misma transacción.
  update public.aprobaciones
  set estado = 'APROBADO',
      comentario = coalesce(p_comentario, comentario),
      resuelto_por = auth.uid(),
      resuelto_en = now(),
      solicitado_en = coalesce(solicitado_en, now())
  where id = p_id;

  if v_estado = 'PUBLICADO' then
    update public.aprobaciones
    set estado = 'PUBLICADO',
        resuelto_por = auth.uid(),
        resuelto_en = now()
    where id = p_id;

    insert into public.publicaciones
      (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo, snapshot_json, archivos_json, publicado_por)
    values
      (p_id, v_aprobacion.entidad, v_aprobacion.entidad_id, v_aprobacion.version,
       p_cliente_id, v_aprobacion.obra_id, v_aprobacion.titulo, p_snapshot, coalesce(p_archivos, '[]'::jsonb), auth.uid())
    returning id into v_publicacion_id;
  end if;

  return v_estado;
end;
$$;

create or replace function public.aprobar_aprobaciones_lote(
  p_ids uuid[],
  p_comentario text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_aprobacion record;
  v_count integer := 0;
begin
  foreach v_id in array p_ids loop
    select * into v_aprobacion from public.aprobaciones where id = v_id for update;
    if not found or v_aprobacion.estado <> 'EN_REVISION' then
      continue;
    end if;
    if not public.puede_aprobar(v_aprobacion.entidad, v_aprobacion.solicitado_por) then
      raise exception 'No autorizado a aprobar la aprobación %', v_id;
    end if;

    update public.aprobaciones
    set estado = 'APROBADO',
        comentario = coalesce(p_comentario, comentario),
        resuelto_por = auth.uid(),
        resuelto_en = now()
    where id = v_id;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

-- C8: bandeja visible solo para GER, delegados del tipo y revisores técnicos.
drop function if exists public.aprobaciones_pendientes(text, bigint);
create function public.aprobaciones_pendientes(
  p_entidad text default null,
  p_obra_id bigint default null
)
returns table (
  id uuid,
  entidad text,
  entidad_id text,
  version integer,
  estado text,
  titulo text,
  obra_id bigint,
  obra_titulo text,
  service_line text,
  project_code text,
  equipo_id uuid,
  solicitado_por uuid,
  solicitante_nombre text,
  solicitado_en timestamptz,
  comentario text,
  puede_aprobar boolean,
  puede_publicar boolean,
  puede_revisar_tecnica boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select
    a.id,
    a.entidad,
    a.entidad_id,
    a.version,
    a.estado,
    a.titulo,
    a.obra_id,
    p.title as obra_titulo,
    p.service_line,
    p.project_code,
    (select pm.equipo_id from public.partes_maquinaria pm
      where a.entidad = 'parte_maquinaria' and pm.id::text = a.entidad_id
      limit 1) as equipo_id,
    a.solicitado_por,
    coalesce(s.full_name, 'Usuario ' || left(a.solicitado_por::text, 8)) as solicitante_nombre,
    a.solicitado_en,
    a.comentario,
    public.puede_aprobar(a.entidad, a.solicitado_por) as puede_aprobar,
    public.puede_publicar(a.entidad) as puede_publicar,
    public.puede_revisar_tecnica(a.entidad) as puede_revisar_tecnica
  from public.aprobaciones a
  left join public.projects p on p.id = a.obra_id
  left join public.staff_profiles s on s.id = a.solicitado_por
  where a.estado in ('REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO', 'APROBADO')
    and (p_entidad is null or a.entidad = p_entidad)
    and (p_obra_id is null or a.obra_id = p_obra_id)
    and (
      public.es_gerente()
      or (a.estado = 'REVISION_TECNICA' and public.puede_revisar_tecnica(a.entidad))
      or (a.estado = 'EN_REVISION' and public.es_delegado(a.entidad))
    )
  order by a.solicitado_en asc nulls last, a.created_at asc;
$$;

grant execute on function public.aprobaciones_pendientes(text, bigint) to authenticated;

-- ============================================================================
-- C7. APROBACIÓN OFFLINE CON VERSIÓN Y PUBLICACIÓN EN COLA
-- ============================================================================
create table if not exists public.publicaciones_pendientes (
  id uuid primary key default gen_random_uuid(),
  aprobacion_id uuid not null references public.aprobaciones(id) on delete cascade,
  entidad text not null,
  entidad_id text not null,
  version integer not null,
  cliente_id uuid references public.clients(id) on delete set null,
  obra_id bigint,
  titulo text,
  snapshot_json jsonb,
  archivos_json jsonb not null default '[]'::jsonb,
  estado text not null default 'PENDIENTE'
    check (estado in ('PENDIENTE', 'PUBLICADA', 'ERROR')),
  error text,
  created_at timestamptz not null default now(),
  procesado_en timestamptz,
  unique (aprobacion_id)
);

create index if not exists publicaciones_pendientes_estado_idx
  on public.publicaciones_pendientes (estado, created_at);

create or replace function public.sincronizar_aprobacion_offline(
  p_id uuid,
  p_version integer,
  p_estado text,
  p_comentario text default null,
  p_snapshot jsonb default null,
  p_archivos jsonb default '[]'::jsonb,
  p_cliente_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ap public.aprobaciones%rowtype;
  v_config public.tipos_documento_config%rowtype;
  v_final text;
begin
  select * into v_ap from public.aprobaciones where id = p_id for update;
  if not found then
    raise exception 'Aprobación no encontrada';
  end if;

  if v_ap.version <> p_version then
    insert into public.sync_conflictos
      (entidad, entidad_id, campo, valor_local, valor_servidor,
       version_local, version_servidor, usuario_id, estado)
    values
      ('aprobacion', p_id::text, 'version',
       jsonb_build_object('version', p_version, 'estado', p_estado),
       jsonb_build_object('version', v_ap.version, 'estado', v_ap.estado),
       p_version, v_ap.version, auth.uid(), 'pendiente');

    -- No se lanza excepción: el conflicto debe quedar persistido para que la
    -- cola local lo muestre y no se revierta el insert.
    return 'CONFLICTO';
  end if;

  if p_estado not in ('REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'ANULADO') then
    raise exception 'Estado offline no soportado: %', p_estado;
  end if;

  select * into v_config from public.tipos_documento_config where tipo = v_ap.entidad;

  v_final := p_estado;

  if p_estado = 'APROBADO'
     and coalesce(v_config.auto_publicar_al_aprobar, false)
     and public.puede_publicar(v_ap.entidad) then
    if p_snapshot is not null and p_cliente_id is not null then
      v_final := 'PUBLICADO';
    else
      insert into public.publicaciones_pendientes
        (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
         snapshot_json, archivos_json, estado)
      values
        (p_id, v_ap.entidad, v_ap.entidad_id, v_ap.version, p_cliente_id,
         v_ap.obra_id, v_ap.titulo, p_snapshot, coalesce(p_archivos, '[]'::jsonb), 'PENDIENTE')
      on conflict (aprobacion_id) do update
      set snapshot_json = excluded.snapshot_json,
          cliente_id = excluded.cliente_id,
          archivos_json = excluded.archivos_json,
          estado = 'PENDIENTE',
          error = null;
    end if;
  end if;

  update public.aprobaciones
  set estado = case when v_final = 'PUBLICADO' then 'APROBADO' else v_final end,
      comentario = coalesce(p_comentario, comentario),
      resuelto_por = case when v_final in ('OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO') then auth.uid() else resuelto_por end,
      resuelto_en = case when v_final in ('OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO') then now() else resuelto_en end,
      revision_tecnica_por = case when v_final = 'EN_REVISION' and v_ap.estado = 'REVISION_TECNICA' then auth.uid() else revision_tecnica_por end,
      revision_tecnica_en = case when v_final = 'EN_REVISION' and v_ap.estado = 'REVISION_TECNICA' then now() else revision_tecnica_en end
  where id = p_id;

  if v_final = 'PUBLICADO' then
    update public.aprobaciones
    set estado = 'PUBLICADO',
        resuelto_por = auth.uid(),
        resuelto_en = now()
    where id = p_id;

    insert into public.publicaciones
      (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
       snapshot_json, archivos_json, publicado_por)
    values
      (p_id, v_ap.entidad, v_ap.entidad_id, v_ap.version, p_cliente_id,
       v_ap.obra_id, v_ap.titulo, p_snapshot, coalesce(p_archivos, '[]'::jsonb), auth.uid())
    on conflict (aprobacion_id) do nothing;
  end if;

  return v_final;
end;
$$;

create or replace function public.procesar_publicaciones_pendientes()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pub record;
  v_count integer := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' and not public.es_gerente() then
    raise exception 'Solo Gerencia o el proceso del sistema pueden publicar la cola pendiente.';
  end if;

  for v_pub in
    select *
    from public.publicaciones_pendientes
    where estado = 'PENDIENTE' and snapshot_json is not null
    order by created_at
    for update skip locked
  loop
    begin
      insert into public.publicaciones
        (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
         snapshot_json, archivos_json, publicado_por)
      values
        (v_pub.aprobacion_id, v_pub.entidad, v_pub.entidad_id, v_pub.version,
         v_pub.cliente_id, v_pub.obra_id, v_pub.titulo,
         v_pub.snapshot_json, v_pub.archivos_json, auth.uid())
      on conflict (aprobacion_id) do nothing;

      update public.aprobaciones
      set estado = 'PUBLICADO', resuelto_por = auth.uid(), resuelto_en = now()
      where id = v_pub.aprobacion_id and estado = 'APROBADO';

      update public.publicaciones_pendientes
      set estado = 'PUBLICADA', procesado_en = now(), error = null
      where id = v_pub.id;

      v_count := v_count + 1;
    exception when others then
      update public.publicaciones_pendientes
      set estado = 'ERROR', error = sqlerrm, procesado_en = now()
      where id = v_pub.id;
    end;
  end loop;

  return v_count;
end;
$$;

-- ============================================================================
-- C9. FACTURACIÓN: ORIGEN APROBADO, CONFORMIDAD Y DETRACCIÓN
-- ============================================================================
alter table public.comprobantes
  add column if not exists aprobado_ger_por uuid references auth.users(id) on delete set null,
  add column if not exists aprobado_ger_en timestamptz,
  add column if not exists origen_aprobado_en timestamptz,
  add column if not exists conformidad_cliente boolean not null default false,
  add column if not exists conformidad_registrada_por uuid references auth.users(id) on delete set null,
  add column if not exists conformidad_registrada_en timestamptz;

alter table public.comprobante_items
  add column if not exists detraccion_tipo_id uuid references public.detraccion_tipos(id) on delete set null,
  add column if not exists detraccion_codigo text,
  add column if not exists detraccion_pct numeric(6,4) not null default 0
    check (detraccion_pct >= 0 and detraccion_pct <= 1),
  add column if not exists detraccion_monto numeric(14,2) not null default 0
    check (detraccion_monto >= 0);

do $$
begin
  if to_regclass('public.payment_milestones') is not null then
    execute 'alter table public.payment_milestones add column if not exists aprobado_ger_por uuid references auth.users(id) on delete set null';
    execute 'alter table public.payment_milestones add column if not exists aprobado_ger_en timestamptz';
    execute 'alter table public.payment_milestones add column if not exists conformidad_cliente boolean not null default false';
    execute 'alter table public.payment_milestones add column if not exists conformidad_registrada_por uuid references auth.users(id) on delete set null';
    execute 'alter table public.payment_milestones add column if not exists conformidad_registrada_en timestamptz';
  end if;

  if to_regclass('public.valorizaciones') is not null then
    execute 'alter table public.valorizaciones add column if not exists conformidad_registrada_por uuid references auth.users(id) on delete set null';
    execute 'alter table public.valorizaciones add column if not exists conformidad_registrada_en timestamptz';
  end if;
end $$;

create or replace function public.registrar_conformidad_cliente(
  p_origen text,
  p_origen_id text,
  p_conformidad boolean default true,
  p_observacion text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (public.es_gerente() or public.tiene_permiso('finanzas.editar') or public.tiene_permiso('comprobante.editar')) then
    raise exception 'No autorizado para registrar la conformidad del cliente';
  end if;

  if p_origen = 'VALORIZACION' then
    update public.valorizaciones
    set cliente_estado = case when p_conformidad then 'CONFORME' else 'OBSERVADO' end,
        conformidad_registrada_por = auth.uid(),
        conformidad_registrada_en = now(),
        updated_at = now(),
        updated_by = auth.uid()
    where id = p_origen_id::bigint;

  elsif p_origen = 'ALQUILER' then
    update public.valorizaciones_alquiler
    set conformidad_cliente = p_conformidad,
        conformidad_registrada_por = auth.uid(),
        conformidad_registrada_en = now(),
        updated_at = now(),
        updated_by = auth.uid()
    where id = p_origen_id::bigint;

  elsif p_origen = 'HITO' then
    update public.payment_milestones
    set conformidad_cliente = p_conformidad,
        conformidad_registrada_por = auth.uid(),
        conformidad_registrada_en = now()
    where id = p_origen_id::uuid;

  else
    raise exception 'Origen no soportado: %', p_origen;
  end if;
end;
$$;

create or replace function public.aprobar_hito_ger(p_hito_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede aprobar un hito de pago';
  end if;

  update public.payment_milestones
  set aprobado_ger_por = auth.uid(),
      aprobado_ger_en = now()
  where id = p_hito_id;

  if not found then
    raise exception 'Hito de pago no encontrado';
  end if;
end;
$$;

create or replace function public.aprobar_comprobante_ger(p_comprobante_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede aprobar un comprobante';
  end if;

  update public.comprobantes
  set aprobado_ger_por = auth.uid(),
      aprobado_ger_en = now(),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_comprobante_id;

  if not found then
    raise exception 'Comprobante no encontrado';
  end if;
end;
$$;

create or replace function public.validar_detraccion_item()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Basta con que exista otro ítem del mismo comprobante con un tipo distinto.
  if exists (
    select 1
    from public.comprobante_items i
    where i.comprobante_id = new.comprobante_id
      and (tg_op = 'INSERT' or i.id <> new.id)
      and coalesce(i.detraccion_tipo_id::text, 'SIN_DETRACCION')
          <> coalesce(new.detraccion_tipo_id::text, 'SIN_DETRACCION')
  ) then
    raise exception 'El comprobante mezcla ítems con distinto tipo de detracción. Sepáralos en comprobantes distintos.';
  end if;

  return new;
end;
$$;

drop trigger if exists validar_detraccion_item on public.comprobante_items;
create trigger validar_detraccion_item
  before insert or update of comprobante_id, detraccion_tipo_id on public.comprobante_items
  for each row execute function public.validar_detraccion_item();

create or replace function public.validar_comprobante_origen()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_val record;
  v_alq record;
  v_hito record;
begin
  -- En INSERT se valida el origen desde el inicio. En UPDATE se vuelve a
  -- validar siempre que el comprobante quede EMITIDA, no solo en la transición.
  if tg_op = 'INSERT' or (tg_op = 'UPDATE' and new.estado = 'EMITIDA') then
    if new.origen = 'VALORIZACION' then
      if new.valorizacion_id is null then
        raise exception 'El comprobante de valorización no tiene valorizacion_id';
      end if;

      select estado, cliente_estado
      into v_val
      from public.valorizaciones
      where id = new.valorizacion_id and deleted_at is null;

      if not found then
        raise exception 'La valorización de origen no existe';
      end if;
      if v_val.estado not in ('APROBADO', 'PUBLICADO') then
        raise exception 'La valorización debe estar aprobada por Gerencia antes de facturar';
      end if;
      if v_val.cliente_estado is distinct from 'CONFORME' then
        raise exception 'La valorización no tiene conformidad del cliente';
      end if;

      new.origen_aprobado_en := coalesce(new.origen_aprobado_en, now());
      new.conformidad_cliente := true;

    elsif new.origen = 'ALQUILER' then
      if new.valorizacion_alquiler_id is null then
        raise exception 'El comprobante de alquiler no tiene valorizacion_alquiler_id';
      end if;

      select estado, conformidad_cliente
      into v_alq
      from public.valorizaciones_alquiler
      where id = new.valorizacion_alquiler_id and deleted_at is null;

      if not found then
        raise exception 'La valorización de alquiler no existe';
      end if;
      if v_alq.estado <> 'APROBADA' then
        raise exception 'La valorización de alquiler debe estar aprobada por Gerencia';
      end if;
      if not coalesce(v_alq.conformidad_cliente, false) then
        raise exception 'La valorización de alquiler no tiene conformidad del cliente';
      end if;

      new.origen_aprobado_en := coalesce(new.origen_aprobado_en, now());
      new.conformidad_cliente := true;

    elsif new.origen = 'HITO' then
      if new.origen_id is null then
        raise exception 'El comprobante de hito no tiene origen_id';
      end if;

      select aprobado_ger_en, conformidad_cliente
      into v_hito
      from public.payment_milestones
      where id = new.origen_id::uuid;

      if not found then
        raise exception 'El hito de pago no existe';
      end if;
      if v_hito.aprobado_ger_en is null then
        raise exception 'El hito de pago debe estar aprobado por Gerencia';
      end if;
      if not coalesce(v_hito.conformidad_cliente, false) then
        raise exception 'El hito de pago no tiene conformidad del cliente';
      end if;

      new.origen_aprobado_en := coalesce(new.origen_aprobado_en, now());
      new.conformidad_cliente := true;

    elsif new.origen = 'VENTA_DIRECTA' then
      if new.estado = 'EMITIDA' and new.aprobado_ger_en is null then
        raise exception 'La venta directa requiere aprobación de Gerencia antes de emitirse';
      end if;

    else
      raise exception 'Origen de comprobante no soportado: %', new.origen;
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists validar_comprobante_origen on public.comprobantes;
create trigger validar_comprobante_origen
  before insert or update of estado, origen, valorizacion_id, valorizacion_alquiler_id, origen_id, aprobado_ger_en
  on public.comprobantes
  for each row execute function public.validar_comprobante_origen();

-- ============================================================================
-- C10/C11. DATOS MAESTROS Y MATRIZ DE PERMISOS
-- ============================================================================
insert into public.permisos (codigo, modulo, accion, descripcion)
values
  ('costo.leer', 'costo', 'leer', 'Ver pestañas de costos'),
  ('combustible.crear', 'combustible', 'crear', 'Registrar combustible'),
  ('combustible.leer', 'combustible', 'leer', 'Leer combustible'),
  ('combustible.editar', 'combustible', 'editar', 'Editar combustible'),
  ('combustible.enviar', 'combustible', 'enviar', 'Enviar combustible'),
  ('combustible.aprobar', 'combustible', 'aprobar', 'Aprobar combustible'),
  ('asignacion_equipo.crear', 'asignacion_equipo', 'crear', 'Crear asignación de equipo'),
  ('asignacion_equipo.leer', 'asignacion_equipo', 'leer', 'Leer asignaciones de equipo'),
  ('asignacion_equipo.editar', 'asignacion_equipo', 'editar', 'Editar asignación de equipo'),
  ('asignacion_equipo.enviar', 'asignacion_equipo', 'enviar', 'Enviar asignación de equipo'),
  ('asignacion_equipo.anular', 'asignacion_equipo', 'anular', 'Anular asignación de equipo'),
  ('valorizacion.revisar', 'valorizacion', 'revisar', 'Revisión técnica de valorización'),
  ('subcontrato_valorizacion.revisar', 'subcontrato_valorizacion', 'revisar', 'Revisión técnica de valorización de subcontrato')
on conflict (codigo) do nothing;

-- GER no aprueba datos maestros.
delete from public.rol_permiso
where rol_codigo = 'GER'
  and permiso_codigo in (
    'cliente.aprobar', 'cliente.enviar', 'cliente.publicar',
    'maquinaria.aprobar', 'maquinaria.publicar', 'maquinaria.enviar',
    'parte_maquinaria.crear', 'parte_maquinaria.editar', 'parte_maquinaria.enviar',
    'valorizacion.crear', 'valorizacion.editar', 'valorizacion.enviar',
    'personal.crear', 'personal.editar', 'personal.enviar',
    'tareo.crear', 'tareo.editar', 'tareo.enviar'
  );

-- ADM: lectura de valorizaciones, sin editar; partes de maquinaria solo lectura.
delete from public.rol_permiso
where rol_codigo = 'ADM'
  and permiso_codigo in (
    'cliente.enviar', 'maquinaria.enviar',
    'valorizacion.editar', 'valorizacion.crear', 'valorizacion.enviar',
    'parte_maquinaria.crear', 'parte_maquinaria.editar', 'parte_maquinaria.enviar',
    'personal.enviar'
  );

-- ING: valorizaciones solo lectura + revisión técnica; sin personal.
delete from public.rol_permiso
where rol_codigo = 'ING'
  and permiso_codigo in ('valorizacion.editar', 'valorizacion.crear', 'valorizacion.enviar', 'personal.leer');

insert into public.rol_permiso (rol_codigo, permiso_codigo)
values
  ('GER', 'costo.leer'),
  ('ADM', 'costo.leer'),
  ('GER', 'combustible.leer'),
  ('ADM', 'combustible.crear'), ('ADM', 'combustible.leer'), ('ADM', 'combustible.editar'),
  ('RES', 'combustible.crear'), ('RES', 'combustible.leer'),
  ('GER', 'asignacion_equipo.crear'), ('GER', 'asignacion_equipo.leer'),
  ('GER', 'asignacion_equipo.editar'), ('GER', 'asignacion_equipo.anular'),
  ('ADM', 'asignacion_equipo.crear'), ('ADM', 'asignacion_equipo.leer'), ('ADM', 'asignacion_equipo.editar'),
  ('ING', 'asignacion_equipo.leer'),
  ('RES', 'asignacion_equipo.leer'),
  ('ING', 'valorizacion.revisar'),
  ('ING', 'subcontrato_valorizacion.revisar')
on conflict do nothing;

-- ============================================================================
-- C14. ESTADOS DEL EQUIPO
-- ============================================================================
do $$
declare
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.maquinaria'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%estado%'
  loop
    execute format('alter table public.maquinaria drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.maquinaria
  add constraint maquinaria_estado_check
  check (estado in ('DISPONIBLE', 'ASIGNADO', 'AVERIADO', 'EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA'));

-- El valor por defecto original ('OPERATIVO') ya no cumple el CHECK; sin esto fallaba todo alta sin estado
alter table public.maquinaria alter column estado set default 'DISPONIBLE';

create or replace function public.reportar_falla_equipo(
  p_equipo_id uuid,
  p_descripcion text,
  p_obra_id bigint default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (public.es_gerente() or public.tiene_permiso('mantenimiento.crear') or public.tiene_permiso('parte_maquinaria.crear')) then
    raise exception 'No autorizado para reportar fallas de equipo';
  end if;
  if coalesce(btrim(p_descripcion), '') = '' then
    raise exception 'Describe la falla del equipo';
  end if;

  update public.maquinaria
  set estado = 'AVERIADO'
  where id = p_equipo_id and estado <> 'DE_BAJA';

  if not found then
    raise exception 'Equipo no encontrado o dado de baja';
  end if;

  insert into public.eventos_modulo (tipo, entidad, entidad_id, obra_id, payload, created_by)
  values ('equipo.falla_reportada', 'maquinaria', p_equipo_id::text, p_obra_id,
          jsonb_build_object('descripcion', p_descripcion), auth.uid());
end;
$$;

create or replace function public.preservar_estado_equipo_averiado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.estado = 'APROBADO' then
    update public.maquinaria
    set estado = 'AVERIADO'
    where id = new.equipo_id and estado = 'AVERIADO';
  end if;
  return new;
end;
$$;

drop trigger if exists preservar_estado_equipo_averiado on public.partes_maquinaria;
create trigger preservar_estado_equipo_averiado
  after update of estado on public.partes_maquinaria
  for each row execute function public.preservar_estado_equipo_averiado();

-- ============================================================================
-- C15. DOCUMENTOS OBLIGATORIOS POR CLASE DE EQUIPO
-- ============================================================================
do $$
declare
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.equipo_documentos'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%tipo%'
  loop
    execute format('alter table public.equipo_documentos drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.equipo_documentos
  add constraint equipo_documentos_tipo_check
  check (tipo in (
    'SOAT', 'REVISION_TECNICA', 'TARJETA_PROPIEDAD', 'CERTIFICADO',
    'SEGURO', 'POLIZA', 'PERMISO', 'CONTRATO', 'CALIBRACION',
    'CERTIFICADO_OPERATIVIDAD', 'OTRO'
  ));

create table if not exists public.documentos_requeridos (
  id uuid primary key default gen_random_uuid(),
  clase_equipo text not null,
  tipo_documento text not null,
  requiere_placa boolean,
  activo boolean not null default true,
  created_at timestamptz not null default now()
);

-- Unicidad con null: requiere_placa null y false representan el mismo caso
-- para el seed y para la validación de documentos obligatorios.
delete from public.documentos_requeridos a
using public.documentos_requeridos b
where a.ctid < b.ctid
  and a.clase_equipo = b.clase_equipo
  and a.tipo_documento = b.tipo_documento
  and coalesce(a.requiere_placa, false) = coalesce(b.requiere_placa, false);

alter table public.documentos_requeridos
  drop constraint if exists documentos_requeridos_clase_equipo_tipo_documento_requiere_placa_key;
create unique index if not exists documentos_requeridos_clase_tipo_placa_idx
  on public.documentos_requeridos (clase_equipo, tipo_documento, coalesce(requiere_placa, false));

insert into public.documentos_requeridos (clase_equipo, tipo_documento, requiere_placa)
select v.clase_equipo, v.tipo_documento, v.requiere_placa
from (values
  ('VEHICULO', 'SOAT', null::boolean),
  ('VEHICULO', 'REVISION_TECNICA', null::boolean),
  ('VEHICULO', 'POLIZA', null::boolean),
  ('PESADO', 'SOAT', true),
  ('PESADO', 'REVISION_TECNICA', true),
  ('PESADO', 'POLIZA', true),
  ('PESADO', 'POLIZA', false),
  ('PESADO', 'CERTIFICADO_OPERATIVIDAD', false),
  ('TOPOGRAFIA', 'CALIBRACION', null::boolean)
) as v(clase_equipo, tipo_documento, requiere_placa)
where not exists (
  select 1
  from public.documentos_requeridos d
  where d.clase_equipo = v.clase_equipo
    and d.tipo_documento = v.tipo_documento
    and coalesce(d.requiere_placa, false) = coalesce(v.requiere_placa, false)
);

create or replace function public.validar_asignacion_equipo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipo record;
  v_doc_vencido record;
  v_doc_faltante record;
  v_operador record;
begin
  if new.estado = 'FINALIZADA' and new.fecha_fin_real is null then
    new.fecha_fin_real := current_date;
  end if;

  select * into v_equipo
  from public.maquinaria
  where id = new.equipo_id;

  if not found then
    raise exception 'El equipo no existe.';
  end if;

  if new.estado <> 'CANCELADA'
     and v_equipo.estado in ('EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA', 'AVERIADO') then
    raise exception 'No se puede asignar un equipo en estado %.', v_equipo.estado;
  end if;

  if new.modalidad = 'ALQUILER_TERCERO'
     and new.cliente_id is not null
     and new.contrato_id is null then
    raise exception 'La asignación de alquiler a terceros debe estar vinculada a un contrato de alquiler.';
  end if;

  if new.estado <> 'CANCELADA' and exists (
    select 1
    from public.asignacion_equipo a
    where a.equipo_id = new.equipo_id
      and a.id <> new.id
      and a.estado <> 'CANCELADA'
      and daterange(
        a.fecha_inicio,
        coalesce(a.fecha_fin_real, a.fecha_fin_prevista),
        '[]'
      ) && daterange(
        new.fecha_inicio,
        coalesce(new.fecha_fin_real, new.fecha_fin_prevista),
        '[]'
      )
  ) then
    raise exception 'El equipo ya tiene una asignación que se cruza con esas fechas.';
  end if;

  -- Documentos obligatorios de la clase, según placa.
  select dr.tipo_documento
  into v_doc_faltante
  from public.documentos_requeridos dr
  where dr.activo
    and dr.clase_equipo = v_equipo.clase
    and (
      dr.requiere_placa is null
      or dr.requiere_placa = (v_equipo.placa is not null)
    )
    and not exists (
      select 1
      from public.equipo_documentos d
      where d.equipo_id = new.equipo_id
        and d.tipo = dr.tipo_documento
        and d.deleted_at is null
        and (d.fecha_vencimiento is null or d.fecha_vencimiento >= new.fecha_inicio)
    )
  order by dr.tipo_documento
  limit 1;

  if found then
    raise exception 'No se puede asignar el equipo: falta el documento obligatorio "%" vigente para la clase %.',
      v_doc_faltante.tipo_documento, coalesce(v_equipo.clase, 'SIN_CLASE');
  end if;

  select d.nombre, d.fecha_vencimiento
  into v_doc_vencido
  from public.equipo_documentos d
  where d.equipo_id = new.equipo_id
    and d.obligatorio
    and d.deleted_at is null
    and d.fecha_vencimiento is not null
    and d.fecha_vencimiento < new.fecha_inicio
  order by d.fecha_vencimiento
  limit 1;

  if found then
    if not new.forzado_por_gerencia then
      raise exception 'No se puede asignar el equipo: el documento obligatorio "%" venció el %.',
        v_doc_vencido.nombre, to_char(v_doc_vencido.fecha_vencimiento, 'DD/MM/YYYY');
    end if;
    if not public.es_gerente() then
      raise exception 'Solo Gerencia puede forzar una asignación con documentos vencidos.';
    end if;
    if nullif(trim(new.motivo_forzado), '') is null then
      raise exception 'Indica el motivo de la autorización excepcional.';
    end if;

    new.forzado_por := auth.uid();
    new.forzado_en := now();

    insert into public.auditoria (
      usuario_id, accion, entidad, entidad_id, despues_json, fecha
    )
    values (
      auth.uid(),
      'forzar_asignacion',
      'asignacion_equipo',
      new.id::text,
      jsonb_build_object(
        'equipo_id', new.equipo_id,
        'documento', v_doc_vencido.nombre,
        'vencimiento', v_doc_vencido.fecha_vencimiento,
        'motivo', new.motivo_forzado
      ),
      now()
    );
  end if;

  if new.operador_id is not null then
    select * into v_operador
    from public.trabajadores
    where id = new.operador_id;

    if not found then
      raise exception 'El operador no existe.';
    end if;
    if v_operador.licencia_vigente_hasta is null
       or v_operador.licencia_vigente_hasta < new.fecha_inicio then
      raise exception 'El operador % no tiene licencia vigente para la fecha de asignación.',
        v_operador.nombre;
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists validar_asignacion_equipo on public.asignacion_equipo;
create trigger validar_asignacion_equipo
  before insert or update on public.asignacion_equipo
  for each row execute function public.validar_asignacion_equipo();

create or replace function public.aplicar_asignacion_equipo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipo_id uuid;
  v_activa boolean;
  v_ubicacion text;
  v_obra_id bigint;
begin
  v_equipo_id := case when tg_op = 'DELETE' then old.equipo_id else new.equipo_id end;

  select exists (
    select 1
    from public.asignacion_equipo a
    where a.equipo_id = v_equipo_id
      and a.estado = 'ACTIVA'
      and a.fecha_inicio <= current_date
      and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
  ) into v_activa;

  if v_activa then
    select
      coalesce(
        (select p.title from public.projects p where p.id = a.obra_id),
        (select coalesce(c.company_name, c.full_name) from public.clients c where c.id = a.cliente_id),
        'Asignado'
      ),
      a.obra_id
    into v_ubicacion, v_obra_id
    from public.asignacion_equipo a
    where a.equipo_id = v_equipo_id
      and a.estado = 'ACTIVA'
      and a.fecha_inicio <= current_date
      and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
    order by a.fecha_inicio desc
    limit 1;

    update public.maquinaria
    set estado = 'ASIGNADO',
        ubicacion_actual = v_ubicacion,
        obra_actual_id = v_obra_id
    where id = v_equipo_id
      and estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA');
  else
    update public.maquinaria
    set estado = 'DISPONIBLE',
        ubicacion_actual = null,
        obra_actual_id = null
    where id = v_equipo_id
      and estado = 'ASIGNADO';
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists aplicar_asignacion_equipo on public.asignacion_equipo;
create trigger aplicar_asignacion_equipo
  after insert or update or delete on public.asignacion_equipo
  for each row execute function public.aplicar_asignacion_equipo();

-- ============================================================================
-- C16. ESTADOS COMERCIALES DE LA COTIZACIÓN
-- ============================================================================
create or replace function public.aprobacion_uuid(p_id text)
returns uuid
language sql
immutable
as $$
  select case
    when p_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p_id::uuid
    else null
  end
$$;

create or replace function public.marcar_cotizacion_enviada()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.entidad = 'cotizacion' then
    update public.quotations
    set estado_comercial = 'ENVIADA',
        publicada_en = coalesce(publicada_en, now()),
        version_comercial = greatest(coalesce(version_comercial, 1), new.version),
        fecha_vencimiento_comercial = coalesce(fecha_vencimiento_comercial, current_date + 30)
    where id = public.aprobacion_uuid(new.entidad_id);
  end if;
  return new;
end;
$$;

drop trigger if exists marcar_cotizacion_enviada on public.publicaciones;
create trigger marcar_cotizacion_enviada
  after insert on public.publicaciones
  for each row execute function public.marcar_cotizacion_enviada();

create or replace function public.marcar_cotizaciones_vencidas()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  update public.quotations
  set estado_comercial = 'VENCIDA'
  where estado_comercial = 'ENVIADA'
    and fecha_vencimiento_comercial is not null
    and fecha_vencimiento_comercial < current_date;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('marcar_cotizaciones_vencidas');
    exception when others then
      null;
    end;
    begin
      perform cron.schedule(
        'marcar_cotizaciones_vencidas',
        '0 2 * * *',
        'select public.marcar_cotizaciones_vencidas();'
      );
    exception when others then
      null;
    end;
  end if;
end $$;

create table if not exists public.cotizacion_items (
  id uuid primary key,
  cotizacion_id uuid not null references public.quotations(id) on delete cascade,
  orden integer not null default 1 check (orden > 0),
  servicio_id uuid references public.servicios_catalogo(id) on delete set null,
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14,4) not null default 1 check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  detraccion_tipo_id uuid references public.detraccion_tipos(id) on delete set null,
  subtotal numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO'
    check (sync_status in ('PENDIENTE', 'SINCRONIZADO', 'CONFLICTO')),
  version integer not null default 1
);

alter table public.cotizacion_items alter column id drop default;

create index if not exists cotizacion_items_cotizacion_idx
  on public.cotizacion_items (cotizacion_id, orden);

create or replace function public.recalcular_cotizacion_items()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_subtotal numeric(14,2);
  v_igv_tasa numeric(6,4);
begin
  v_id := case when tg_op = 'DELETE' then old.cotizacion_id else new.cotizacion_id end;

  select coalesce(sum(subtotal), 0) into v_subtotal
  from public.cotizacion_items
  where cotizacion_id = v_id and deleted_at is null;

  select coalesce(igv_tasa, 0.18) into v_igv_tasa
  from public.parametros where id = 1;

  update public.quotations
  set subtotal = v_subtotal,
      igv = round(v_subtotal * coalesce(v_igv_tasa, 0.18), 2),
      total = round(v_subtotal * (1 + coalesce(v_igv_tasa, 0.18)), 2)
  where id = v_id;

  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

drop trigger if exists recalcular_cotizacion_items on public.cotizacion_items;
create trigger recalcular_cotizacion_items
  after insert or update or delete on public.cotizacion_items
  for each row execute function public.recalcular_cotizacion_items();

-- ============================================================================
-- C17. USUARIO INTERNO -> TRABAJADOR
-- ============================================================================
do $$
begin
  if to_regclass('public.trabajadores') is not null then
    execute 'alter table public.staff_profiles add column if not exists trabajador_id uuid references public.trabajadores(id) on delete set null';
    execute 'create index if not exists staff_profiles_trabajador_idx on public.staff_profiles (trabajador_id)';
  end if;
end $$;

-- ============================================================================
-- C18. DINERO Y CANTIDADES
-- ============================================================================
do $$
begin
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='partes_maquinaria' and column_name='horometro_inicial') then
    alter table public.partes_maquinaria
      alter column horometro_inicial type numeric(14,4),
      alter column horometro_final type numeric(14,4),
      alter column horas_espera type numeric(14,4),
      alter column horas_paradas_falla type numeric(14,4),
      alter column combustible_galones type numeric(14,4);
  end if;

  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='comprobantes' and column_name='tipo_cambio') then
    alter table public.comprobantes alter column tipo_cambio type numeric(14,4);
  end if;
end $$;

-- ============================================================================
-- C20. DASHBOARD DE GERENCIA
-- ============================================================================
drop view if exists public.vw_dashboard_finanzas;
drop view if exists public.vw_rentabilidad_centro_costo;
create or replace view public.vw_rentabilidad_centro_costo as
select
  cc.id as centro_costo_id,
  cc.tipo,
  cc.ref_id,
  coalesce(cc.nombre, cc.ref_id) as nombre,
  coalesce((
    select sum(c.monto)
    from public.costos_obra c
    where c.centro_costo_id = cc.id and c.deleted_at is null
  ), 0) as costos,
  coalesce((
    select sum(c.total)
    from public.comprobantes c
    where c.obra_id = case
        when cc.tipo = 'OBRA' and cc.ref_id ~ '^[0-9]+$' then cc.ref_id::bigint
        else null
      end
      and c.estado = 'EMITIDA'
      and c.deleted_at is null
  ), 0) as ingresos
from public.centros_costo cc
where cc.activo;

grant select on public.vw_rentabilidad_centro_costo to authenticated;

-- El orden de las primeras 9 columnas se conserva para que
-- create or replace view funcione sobre instalaciones con Parte 10 aplicada.
-- El drop permite reejecutar el script si una versión previa creó otro orden.
drop view if exists public.vw_dashboard_finanzas;
create view public.vw_dashboard_finanzas as
select
  (
    select count(*) from public.aprobaciones
    where estado in ('REVISION_TECNICA', 'EN_REVISION')
  ) as aprobaciones_pendientes,
  (
    select count(*) from public.projects
    where fecha_fin is not null and fecha_fin < current_date
      and coalesce(estado::text, '') not in ('CERRADO', 'CANCELADO')
      and deleted_at is null
  ) as obras_atrasadas,
  (
    select coalesce(sum(monto), 0) from public.cobros_comprobante
    where fecha >= date_trunc('month', current_date) and deleted_at is null
  ) as cobros_mes,
  (
    select coalesce(sum(monto), 0) from public.pagos_cuenta_pagar
    where estado = 'PAGADO' and fecha_pago >= date_trunc('month', current_date) and deleted_at is null
  ) as pagos_mes,
  (
    select coalesce(sum(saldo), 0) from public.vw_cuentas_por_cobrar
    where estado_cobranza = 'VENCIDA'
  ) as cxc_vencidas,
  (
    select count(*) from public.maquinaria
    where estado = 'DISPONIBLE' and deleted_at is null
  ) as equipos_disponibles,
  (
    select count(*) from public.vw_documentos_equipo_alertas
    where nivel_alerta in ('VENCIDO', 'CRITICO', 'ALTO')
  ) as documentos_por_vencer,
  (
    select count(*) from public.comprobantes
    where estado = 'PENDIENTE_EMISION' and deleted_at is null
  ) as comprobantes_por_emitir,
  (
    select count(*) from public.vw_garantias_alertas
    where dias_restantes <= 30
  ) as garantias_por_vencer,
  (
    select coalesce(sum(monto), 0) from public.cobros_comprobante
    where fecha >= date_trunc('month', current_date) and deleted_at is null
  ) - (
    select coalesce(sum(monto), 0) from public.pagos_cuenta_pagar
    where estado = 'PAGADO' and fecha_pago >= date_trunc('month', current_date) and deleted_at is null
  ) as flujo_caja_mes,
  (
    select count(*) from public.maquinaria
    where estado in ('AVERIADO', 'EN_MANTENIMIENTO', 'FUERA_SERVICIO')
      and deleted_at is null
  ) as equipos_parados_averiados,
  (
    select count(*) from public.vw_documentos_equipo_alertas
    where nivel_alerta in ('VENCIDO', 'CRITICO', 'ALTO')
  ) as documentos_equipos_por_vencer,
  (
    select count(*) from public.vw_licencias_obra_alertas
    where dias_restantes <= 30
  ) as licencias_por_vencer,
  (
    select count(*) from public.sync_conflictos
    where estado = 'pendiente'
  ) as conflictos_sync,
  coalesce((
    select jsonb_agg(to_jsonb(r))
    from public.vw_rentabilidad_centro_costo r
  ), '[]'::jsonb) as rentabilidad_centro_costo;

grant select on public.vw_dashboard_finanzas to authenticated;

-- ============================================================================
-- C21. CATÁLOGO DE SERVICIOS: DETRACCIÓN CONGELADA EN COTIZACIONES
-- ============================================================================
alter table public.quotations
  add column if not exists servicio_detraccion_id uuid references public.detraccion_tipos(id) on delete set null;

create or replace function public.congelar_servicio_cotizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_servicio public.servicios_catalogo%rowtype;
begin
  if new.servicio_id is null then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.servicio_id is not distinct from old.servicio_id
     and new.servicio_codigo is not null then
    return new;
  end if;

  select * into v_servicio
  from public.servicios_catalogo
  where id = new.servicio_id and deleted_at is null;

  if not found then
    raise exception 'El servicio del catálogo no existe o está inactivo.';
  end if;

  new.servicio_codigo := v_servicio.codigo;
  new.servicio_nombre := v_servicio.nombre;
  new.servicio_unidad := v_servicio.unidad;
  new.servicio_precio_referencial := v_servicio.precio_referencial;
  new.servicio_detraccion_id := v_servicio.tipo_detraccion_id;

  return new;
end;
$$;

drop trigger if exists congelar_servicio_cotizacion on public.quotations;
create trigger congelar_servicio_cotizacion
  before insert or update of servicio_id on public.quotations
  for each row execute function public.congelar_servicio_cotizacion();

-- ============================================================================
-- C2/C4. CREACIÓN DE PROYECTO/OBRA DESDE CONTRATO
-- ============================================================================
create or replace function public.crear_obra_desde_contrato(
  p_contract_id uuid,
  p_nombre text default null,
  p_fecha_inicio date default current_date,
  p_plazo_dias integer default 30,
  p_monto_contrato numeric default 0
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_contrato record;
  v_proyecto_id bigint;
  v_obra_id bigint;
  v_codigo text;
begin
  if not (public.es_gerente() or public.tiene_permiso('contrato.editar') or public.tiene_permiso('proyecto.crear')) then
    raise exception 'No autorizado para crear obras desde contratos.';
  end if;

  select * into v_contrato from public.contracts where id = p_contract_id;
  if not found then
    raise exception 'El contrato no existe.';
  end if;
  if v_contrato.linea_negocio not in ('OBRA', 'MIXTO') then
    raise exception 'Solo un contrato OBRA o MIXTO genera proyecto y obra (línea actual: %).',
      v_contrato.linea_negocio;
  end if;
  if exists (
    select 1
    from public.projects p
    where p.contract_id = p_contract_id
      and p.deleted_at is null
      and p.linea_negocio in ('OBRA', 'MIXTO')
  ) then
    raise exception 'El contrato ya tiene un proyecto de obra asociado.';
  end if;

  if exists (
    select 1
    from public.obras o
    join public.projects p on p.id = o.proyecto_id
    where p.contract_id = p_contract_id
  ) then
    raise exception 'El contrato ya tiene una obra asociada.';
  end if;

  v_codigo := 'OBR-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into public.projects
    (project_code, title, discipline, status, progress, user_id, client_id,
     service_line, linea_negocio, contract_id, contract_number, estado,
     fecha_inicio, fecha_fin, plazo_dias, monto_contrato,
     fecha_entrega_terreno, centro_costo_id)
  select
    v_codigo,
    coalesce(nullif(btrim(p_nombre), ''), v_contrato.title),
    'Obras Civiles',
    'En progreso',
    0,
    c.auth_user_id,
    v_contrato.client_id,
    'obra',
    case when v_contrato.linea_negocio = 'MIXTO' then 'MIXTO' else 'OBRA' end,
    v_contrato.id,
    v_contrato.contract_number,
    'EN_EJECUCION',
    coalesce(p_fecha_inicio, current_date),
    coalesce(p_fecha_inicio, current_date) + greatest(coalesce(p_plazo_dias, 30), 1),
    greatest(coalesce(p_plazo_dias, 30), 1),
    greatest(coalesce(p_monto_contrato, 0), 0),
    coalesce(p_fecha_inicio, current_date),
    null
  from public.clients c
  where c.id = v_contrato.client_id
  returning id into v_proyecto_id;

  if v_proyecto_id is null then
    raise exception 'No se pudo crear la obra: el contrato no tiene cliente válido.';
  end if;

  update public.projects set centro_costo_id = v_proyecto_id where id = v_proyecto_id;
  v_obra_id := public.crear_obra_para_proyecto(v_proyecto_id);

  insert into public.centros_costo (tipo, ref_id, nombre)
  values ('OBRA', v_obra_id::text, coalesce(p_nombre, v_contrato.title))
  on conflict (tipo, ref_id) do nothing;

  if v_contrato.linea_negocio = 'MIXTO' then
    insert into public.centros_costo (tipo, ref_id, nombre)
    values ('PROYECTO_BIM', v_proyecto_id::text, v_contrato.title)
    on conflict (tipo, ref_id) do nothing;
  end if;

  return v_obra_id;
end;
$$;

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
  v_contract_id uuid;
  v_project_id bigint;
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

  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % anteriormente', v_quotation.status;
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
     total_amount, status)
  values
    (v_quotation.client_id, p_contract_number, v_service_line, v_linea,
     case when v_linea = 'ALQUILER' then 'ALQUILER' else 'SUMA_ALZADA' end,
     v_quotation.title, coalesce(v_quotation.total, 0), 'activo')
  returning id into v_contract_id;

  -- Alquiler: no crea proyecto ni obra.
  if v_linea <> 'ALQUILER' then
    v_project_code := upper(left(v_linea, 3)) || '-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

    insert into public.projects (
      project_code, title, discipline, status, progress, user_id, client_id,
      service_line, linea_negocio, contract_id, contract_number, coordinator_name, coordinator_phone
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
      p_coordinator_name,
      p_coordinator_phone
    )
    returning id into v_project_id;

    update public.projects set centro_costo_id = v_project_id where id = v_project_id;

    insert into public.centros_costo (tipo, ref_id, nombre)
    select 'PROYECTO_BIM', v_project_id::text, v_quotation.title
    where v_linea in ('BIM', 'MIXTO')
    on conflict (tipo, ref_id) do nothing;

    if v_linea in ('OBRA', 'MIXTO') then
      perform public.crear_obra_para_proyecto(v_project_id);
      insert into public.centros_costo (tipo, ref_id, nombre)
      values ('OBRA', v_project_id::text, v_quotation.title)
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

  return v_contract_id;
end;
$$;

-- ============================================================================
-- GRANTS Y RECARGA DE ESQUEMA
-- ============================================================================
grant select, insert, update, delete on public.obras to authenticated;
grant select, insert, update, delete on public.centros_costo to authenticated;
grant select, insert, update, delete on public.documentos_requeridos to authenticated;
grant select, insert, update, delete on public.cotizacion_items to authenticated;
grant select, insert, update, delete on public.publicaciones_pendientes to authenticated;
grant select on public.vw_rentabilidad_centro_costo to authenticated;

grant execute on function public.crear_obra_para_proyecto(bigint) to authenticated;
grant execute on function public.crear_obra_desde_contrato(uuid, text, date, integer, numeric) to authenticated;
grant execute on function public.centro_costo_id(text, text) to authenticated;
grant execute on function public.tiene_rol_codigo(text) to authenticated;
grant execute on function public.puede_revisar_tecnica(text) to authenticated;
grant execute on function public.revisar_aprobacion_tecnica(uuid, boolean, text) to authenticated;
grant execute on function public.sincronizar_aprobacion_offline(uuid, integer, text, text, jsonb, jsonb, uuid) to authenticated;
grant execute on function public.procesar_publicaciones_pendientes() to authenticated;
grant execute on function public.registrar_conformidad_cliente(text, text, boolean, text) to authenticated;
grant execute on function public.aprobar_hito_ger(uuid) to authenticated;
grant execute on function public.aprobar_comprobante_ger(uuid) to authenticated;
grant execute on function public.reportar_falla_equipo(uuid, text, bigint) to authenticated;
grant execute on function public.marcar_cotizaciones_vencidas() to authenticated;

notify pgrst, 'reload schema';

commit;
