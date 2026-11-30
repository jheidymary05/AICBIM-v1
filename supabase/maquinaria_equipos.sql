-- ============================================================================
-- PARTE 6 · MAQUINARIA Y EQUIPOS
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. este archivo
--   6. supabase/maquinaria_equipos_verificacion.sql
--
-- Incluye ficha de flota, documentos, asignaciones, partes diarios,
-- combustible, mantenimiento, alquileres, costos, eventos e indicadores.
-- ============================================================================

begin;

-- ================================================================
-- 1. PROVEEDORES Y PARÁMETROS DEL MÓDULO
-- ================================================================
create table if not exists public.proveedores (
  id uuid primary key default gen_random_uuid(),
  ruc text,
  razon_social text not null,
  nombre_comercial text,
  tipo text not null default 'OTRO'
    check (tipo in ('PROPIETARIO', 'ALQUILER', 'MANTENIMIENTO', 'COMBUSTIBLE', 'SERVICIOS', 'OTRO')),
  contacto text,
  telefono text,
  email text,
  direccion text,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create unique index if not exists proveedores_ruc_uidx
  on public.proveedores (ruc)
  where ruc is not null and deleted_at is null;

create index if not exists proveedores_razon_idx
  on public.proveedores (razon_social);

alter table public.parametros
  add column if not exists desviacion_combustible_pct numeric(6,4)
    not null default 0.1500
    check (desviacion_combustible_pct >= 0 and desviacion_combustible_pct <= 1);

insert into public.detraccion_tipos (codigo, descripcion, porcentaje, monto_minimo)
values ('ARRENDAMIENTO_BIENES', 'Arrendamiento de bienes', 0.1000, 700.00)
on conflict (codigo) do update
set descripcion = excluded.descripcion,
    porcentaje = excluded.porcentaje,
    monto_minimo = excluded.monto_minimo,
    activo = true;

-- ================================================================
-- 2. FICHA DE MAQUINARIA
-- ================================================================
alter table public.maquinaria
  add column if not exists codigo_interno text,
  add column if not exists clase text,
  add column if not exists anio integer,
  add column if not exists serie_chasis text,
  add column if not exists placa text,
  add column if not exists foto_paths text[] not null default '{}'::text[],
  add column if not exists propiedad text not null default 'PROPIO',
  add column if not exists proveedor_id uuid references public.proveedores(id) on delete set null,
  add column if not exists valor_adquisicion numeric(14,2) not null default 0,
  add column if not exists vida_util integer,
  add column if not exists tipo_medidor text not null default 'HOROMETRO',
  add column if not exists lectura_actual numeric(14,2) not null default 0,
  add column if not exists ubicacion_actual text,
  add column if not exists obra_actual_id bigint references public.projects(id) on delete set null,
  add column if not exists tarifa_interna_hora numeric(14,4) not null default 0,
  add column if not exists tarifa_comercial_hora numeric(14,4) not null default 0,
  add column if not exists tarifa_comercial_dia numeric(14,4) not null default 0,
  add column if not exists costo_operador_hora numeric(14,4) not null default 0,
  add column if not exists costo_combustible_hora numeric(14,4) not null default 0,
  add column if not exists costo_mantenimiento_hora numeric(14,4) not null default 0,
  add column if not exists costo_depreciacion_hora numeric(14,4) not null default 0;

update public.maquinaria
set codigo_interno = codigo
where codigo_interno is null;

update public.maquinaria
set estado = case upper(coalesce(estado, 'OPERATIVO'))
    when 'OPERATIVO' then 'DISPONIBLE'
    when 'MANTENIMIENTO' then 'EN_MANTENIMIENTO'
    when 'INACTIVO' then 'DE_BAJA'
    else estado
  end
where estado not in (
  'DISPONIBLE', 'ASIGNADO', 'EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA'
);

update public.maquinaria
set tipo = case
    when tipo is null then null
    when upper(tipo) in (
      'EXCAVADORA', 'CARGADOR_FRONTAL', 'RETROEXCAVADORA', 'MOTONIVELADORA',
      'RODILLO_COMPACTADOR', 'MINICARGADOR', 'GRUA', 'CAMION', 'VOLQUETE',
      'CAMIONETA', 'FURGONETA', 'COMPRESORA', 'GENERADOR', 'MONTACARGA',
      'ANDAMIO', 'HERRAMIENTA', 'OTRO'
    ) then upper(tipo)
    else 'OTRO'
  end
where tipo is not null;

alter table public.maquinaria drop constraint if exists maquinaria_estado_check;
alter table public.maquinaria
  add constraint maquinaria_estado_check
  check (estado in ('DISPONIBLE', 'ASIGNADO', 'EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA'));

alter table public.maquinaria drop constraint if exists maquinaria_tipo_check;
alter table public.maquinaria
  add constraint maquinaria_tipo_check
  check (
    tipo is null or tipo in (
      'EXCAVADORA', 'CARGADOR_FRONTAL', 'RETROEXCAVADORA', 'MOTONIVELADORA',
      'RODILLO_COMPACTADOR', 'MINICARGADOR', 'GRUA', 'CAMION', 'VOLQUETE',
      'CAMIONETA', 'FURGONETA', 'COMPRESORA', 'GENERADOR', 'MONTACARGA',
      'ANDAMIO', 'HERRAMIENTA', 'OTRO'
    )
  );

alter table public.maquinaria drop constraint if exists maquinaria_propiedad_check;
alter table public.maquinaria
  add constraint maquinaria_propiedad_check
  check (propiedad in ('PROPIO', 'ALQUILADO_A_TERCERO', 'ALQUILADO_DE_TERCERO'));

alter table public.maquinaria drop constraint if exists maquinaria_medidor_check;
alter table public.maquinaria
  add constraint maquinaria_medidor_check
  check (tipo_medidor in ('HOROMETRO', 'KILOMETRAJE', 'DIAS'));

alter table public.maquinaria drop constraint if exists maquinaria_tarifas_check;
alter table public.maquinaria
  add constraint maquinaria_tarifas_check
  check (
    valor_adquisicion >= 0
    and lectura_actual >= 0
    and tarifa_interna_hora >= 0
    and tarifa_comercial_hora >= 0
    and tarifa_comercial_dia >= 0
    and costo_operador_hora >= 0
    and costo_combustible_hora >= 0
    and costo_mantenimiento_hora >= 0
    and costo_depreciacion_hora >= 0
    and (vida_util is null or vida_util > 0)
    and (anio is null or anio between 1900 and 2100)
  );

create unique index if not exists maquinaria_codigo_interno_uidx
  on public.maquinaria (codigo_interno)
  where codigo_interno is not null and deleted_at is null;

create index if not exists maquinaria_estado_idx
  on public.maquinaria (estado, tipo);

create index if not exists maquinaria_obra_actual_idx
  on public.maquinaria (obra_actual_id);

create or replace function public.preparar_maquinaria()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.codigo := nullif(trim(new.codigo), '');
  new.codigo_interno := coalesce(nullif(trim(new.codigo_interno), ''), new.codigo);
  new.codigo := coalesce(new.codigo, new.codigo_interno);
  new.propiedad := coalesce(new.propiedad, 'PROPIO');
  new.tipo_medidor := coalesce(new.tipo_medidor, 'HOROMETRO');
  new.lectura_actual := coalesce(new.lectura_actual, 0);

  if new.tarifa_interna_hora = 0 then
    new.tarifa_interna_hora := coalesce(new.costo_hora, 0);
  end if;
  if new.tarifa_comercial_hora = 0 then
    new.tarifa_comercial_hora := new.tarifa_interna_hora;
  end if;
  if new.tarifa_comercial_dia = 0 then
    new.tarifa_comercial_dia := round(new.tarifa_comercial_hora * 8, 4);
  end if;

  new.costo_hora := round(
    coalesce(new.tarifa_interna_hora, 0)
    + coalesce(new.costo_operador_hora, 0)
    + coalesce(new.costo_combustible_hora, 0)
    + coalesce(new.costo_mantenimiento_hora, 0)
    + coalesce(new.costo_depreciacion_hora, 0),
    4
  );
  return new;
end;
$$;

drop trigger if exists preparar_maquinaria on public.maquinaria;
create trigger preparar_maquinaria
  before insert or update on public.maquinaria
  for each row execute function public.preparar_maquinaria();

alter table public.trabajadores
  add column if not exists es_operador boolean not null default false,
  add column if not exists licencia_conducir text,
  add column if not exists licencia_categoria text,
  add column if not exists licencia_vigente_hasta date,
  add column if not exists proveedor_id uuid references public.proveedores(id) on delete set null;

create index if not exists trabajadores_operador_idx
  on public.trabajadores (es_operador, activo);

-- ================================================================
-- 3. DOCUMENTOS DEL EQUIPO
-- ================================================================
create table if not exists public.equipo_documentos (
  id uuid primary key default gen_random_uuid(),
  equipo_id uuid not null references public.maquinaria(id) on delete cascade,
  tipo text not null default 'OTRO'
    check (tipo in (
      'SOAT', 'REVISION_TECNICA', 'TARJETA_PROPIEDAD', 'CERTIFICADO',
      'SEGURO', 'PERMISO', 'CONTRATO', 'OTRO'
    )),
  nombre text not null,
  numero_documento text,
  entidad_emisora text,
  fecha_emision date,
  fecha_vencimiento date,
  storage_path text,
  obligatorio boolean not null default true,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (fecha_vencimiento is null or fecha_emision is null or fecha_vencimiento >= fecha_emision)
);

create index if not exists equipo_documentos_equipo_idx
  on public.equipo_documentos (equipo_id, tipo);

create index if not exists equipo_documentos_vencimiento_idx
  on public.equipo_documentos (fecha_vencimiento)
  where fecha_vencimiento is not null and deleted_at is null;

-- ================================================================
-- 4. ASIGNACIONES DE EQUIPO
-- ================================================================
create table if not exists public.asignacion_equipo (
  id uuid primary key default gen_random_uuid(),
  equipo_id uuid not null references public.maquinaria(id) on delete restrict,
  obra_id bigint references public.projects(id) on delete set null,
  cliente_id uuid references public.clients(id) on delete set null,
  proveedor_id uuid references public.proveedores(id) on delete set null,
  operador_id uuid references public.trabajadores(id) on delete set null,
  modalidad text not null default 'INTERNA'
    check (modalidad in ('INTERNA', 'ALQUILER_TERCERO', 'ALQUILER_RECIBIDO')),
  fecha_inicio date not null default current_date,
  fecha_fin_prevista date not null default (current_date + 1),
  fecha_fin_real date,
  tarifa_unidad numeric(14,4) not null default 0 check (tarifa_unidad >= 0),
  con_operador boolean not null default false,
  con_combustible boolean not null default false,
  estado text not null default 'ACTIVA'
    check (estado in ('ACTIVA', 'FINALIZADA', 'CANCELADA')),
  forzado_por_gerencia boolean not null default false,
  motivo_forzado text,
  forzado_por uuid references public.staff_profiles(id) on delete set null,
  forzado_en timestamptz,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (fecha_fin_prevista >= fecha_inicio),
  check (fecha_fin_real is null or fecha_fin_real >= fecha_inicio),
  check (
    (modalidad = 'INTERNA' and obra_id is not null and cliente_id is null and proveedor_id is null)
    or (modalidad = 'ALQUILER_TERCERO' and cliente_id is not null and obra_id is null)
    or (modalidad = 'ALQUILER_RECIBIDO' and proveedor_id is not null and obra_id is not null)
  ),
  check (not forzado_por_gerencia or motivo_forzado is not null)
);

create index if not exists asignacion_equipo_equipo_idx
  on public.asignacion_equipo (equipo_id, fecha_inicio desc);

create index if not exists asignacion_equipo_obra_idx
  on public.asignacion_equipo (obra_id, fecha_inicio desc);

create index if not exists asignacion_equipo_cliente_idx
  on public.asignacion_equipo (cliente_id, fecha_inicio desc);

create or replace function public.validar_asignacion_equipo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_doc_vencido record;
  v_operador record;
begin
  if new.estado = 'FINALIZADA' and new.fecha_fin_real is null then
    new.fecha_fin_real := current_date;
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
      and estado not in ('EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA');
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

-- ================================================================
-- 5. PARTES DIARIOS DE MAQUINARIA
-- ================================================================
create table if not exists public.partes_maquinaria (
  id uuid primary key default gen_random_uuid(),
  numero integer,
  equipo_id uuid not null references public.maquinaria(id) on delete restrict,
  operador_id uuid references public.trabajadores(id) on delete set null,
  obra_id bigint references public.projects(id) on delete set null,
  asignacion_id uuid references public.asignacion_equipo(id) on delete set null,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  frente_trabajo text,
  fecha date not null default current_date,
  horometro_inicial numeric(14,2) not null check (horometro_inicial >= 0),
  horometro_final numeric(14,2) not null check (horometro_final >= 0),
  horas_trabajadas numeric(6,2) not null default 0 check (horas_trabajadas >= 0 and horas_trabajadas <= 24),
  horas_espera numeric(6,2) not null default 0 check (horas_espera >= 0 and horas_espera <= 24),
  horas_paradas_falla numeric(6,2) not null default 0 check (horas_paradas_falla >= 0 and horas_paradas_falla <= 24),
  combustible_galones numeric(10,2) not null default 0 check (combustible_galones >= 0),
  actividades text,
  firma_operador_path text,
  firma_residente_path text,
  foto_horometro_path text,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_por uuid references public.staff_profiles(id) on delete set null,
  aprobado_en timestamptz,
  alerta_horometro boolean not null default false,
  alerta_detalle text,
  modalidad text not null default 'INTERNA'
    check (modalidad in ('INTERNA', 'ALQUILER_TERCERO', 'ALQUILER_RECIBIDO')),
  cliente_id uuid references public.clients(id) on delete set null,
  proveedor_id uuid references public.proveedores(id) on delete set null,
  tarifa_aplicada numeric(14,4) not null default 0,
  tarifa_facturable numeric(14,4) not null default 0,
  es_facturable boolean not null default false,
  costo_hora numeric(14,4) not null default 0,
  costo_total numeric(14,2) generated always as (round(horas_trabajadas * costo_hora, 2)) stored,
  monto_facturable numeric(14,2) generated always as (
    case when es_facturable then round(horas_trabajadas * tarifa_facturable, 2) else 0 end
  ) stored,
  centro_costo_id bigint generated always as (obra_id) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (horometro_final > horometro_inicial),
  check (horas_trabajadas + horas_espera + horas_paradas_falla <= 24),
  check (modalidad <> 'ALQUILER_TERCERO' or cliente_id is not null),
  unique (equipo_id, fecha)
);

create unique index if not exists partes_maquinaria_numero_uidx
  on public.partes_maquinaria (obra_id, numero)
  where numero is not null;

create index if not exists partes_maquinaria_equipo_idx
  on public.partes_maquinaria (equipo_id, fecha desc);

create index if not exists partes_maquinaria_obra_idx
  on public.partes_maquinaria (obra_id, fecha desc);

create index if not exists partes_maquinaria_cliente_idx
  on public.partes_maquinaria (cliente_id, fecha desc)
  where es_facturable;

create index if not exists partes_maquinaria_estado_idx
  on public.partes_maquinaria (estado, fecha desc);

create or replace function public.numerar_parte_maquinaria()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null then
    if new.obra_id is not null then
      select coalesce(max(numero), 0) + 1 into new.numero
      from public.partes_maquinaria
      where obra_id = new.obra_id;
    else
      select coalesce(max(numero), 0) + 1 into new.numero
      from public.partes_maquinaria
      where obra_id is null and cliente_id = new.cliente_id;
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.preparar_parte_maquinaria()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipo record;
  v_asignacion record;
  v_anterior record;
  v_operador record;
begin
  select * into v_equipo
  from public.maquinaria
  where id = new.equipo_id;

  if not found then
    raise exception 'El equipo no existe.';
  end if;

  if v_equipo.tipo_medidor = 'HOROMETRO' then
    new.horas_trabajadas := round(new.horometro_final - new.horometro_inicial, 2);
  else
    new.horas_trabajadas := coalesce(
      nullif(new.horas_trabajadas, 0),
      round(new.horometro_final - new.horometro_inicial, 2)
    );
  end if;

  if new.horas_trabajadas <= 0 or new.horas_trabajadas > 24 then
    raise exception 'Las horas trabajadas deben ser mayores a 0 y no superar 24.';
  end if;
  if new.horas_trabajadas + new.horas_espera + new.horas_paradas_falla > 24 then
    raise exception 'La suma de horas trabajadas, espera y falla no puede superar 24.';
  end if;

  if new.operador_id is not null then
    select * into v_operador from public.trabajadores where id = new.operador_id;
    if not found then
      raise exception 'El operador no existe.';
    end if;
    if v_operador.licencia_vigente_hasta is null
       or v_operador.licencia_vigente_hasta < new.fecha then
      raise exception 'El operador % no tiene licencia vigente para la fecha del parte.',
        v_operador.nombre;
    end if;
  end if;

  select * into v_anterior
  from public.partes_maquinaria
  where equipo_id = new.equipo_id
    and fecha < new.fecha
    and estado <> 'ANULADO'
    and id <> new.id
  order by fecha desc
  limit 1;

  if found and abs(v_anterior.horometro_final - new.horometro_inicial) > 0.01 then
    new.alerta_horometro := true;
    new.alerta_detalle := format(
      'El horómetro inicial (%s) no coincide con el cierre anterior (%s) del %s.',
      new.horometro_inicial,
      v_anterior.horometro_final,
      to_char(v_anterior.fecha, 'DD/MM/YYYY')
    );
  else
    new.alerta_horometro := false;
    new.alerta_detalle := null;
  end if;

  if new.asignacion_id is not null then
    select * into v_asignacion
    from public.asignacion_equipo
    where id = new.asignacion_id;

    if not found or v_asignacion.equipo_id <> new.equipo_id then
      raise exception 'La asignación no corresponde al equipo.';
    end if;
    if new.fecha < v_asignacion.fecha_inicio
       or new.fecha > coalesce(v_asignacion.fecha_fin_real, v_asignacion.fecha_fin_prevista) then
      raise exception 'La fecha del parte está fuera del rango de la asignación.';
    end if;
  else
    select * into v_asignacion
    from public.asignacion_equipo
    where equipo_id = new.equipo_id
      and estado = 'ACTIVA'
      and fecha_inicio <= new.fecha
      and coalesce(fecha_fin_real, fecha_fin_prevista) >= new.fecha
    order by fecha_inicio desc
    limit 1;

    if found then
      new.asignacion_id := v_asignacion.id;
    end if;
  end if;

  if new.asignacion_id is not null then
    new.modalidad := v_asignacion.modalidad;
    new.cliente_id := v_asignacion.cliente_id;
    new.proveedor_id := v_asignacion.proveedor_id;
    new.tarifa_aplicada := coalesce(
      nullif(v_asignacion.tarifa_unidad, 0),
      v_equipo.tarifa_interna_hora
    );
    new.es_facturable := v_asignacion.modalidad = 'ALQUILER_TERCERO';
    new.tarifa_facturable := case
      when v_asignacion.modalidad = 'ALQUILER_TERCERO'
        then coalesce(nullif(v_asignacion.tarifa_unidad, 0), v_equipo.tarifa_comercial_hora)
      else 0
    end;
    new.costo_hora := case
      when v_asignacion.modalidad = 'ALQUILER_RECIBIDO'
        then coalesce(nullif(v_asignacion.tarifa_unidad, 0), v_equipo.costo_hora)
      else coalesce(v_equipo.tarifa_interna_hora, v_equipo.costo_hora)
    end;
  else
    new.modalidad := 'INTERNA';
    new.cliente_id := null;
    new.proveedor_id := null;
    new.tarifa_aplicada := coalesce(v_equipo.tarifa_interna_hora, v_equipo.costo_hora);
    new.tarifa_facturable := 0;
    new.es_facturable := false;
    new.costo_hora := coalesce(v_equipo.tarifa_interna_hora, v_equipo.costo_hora);
  end if;

  if new.modalidad = 'ALQUILER_TERCERO' then
    new.obra_id := null;
    new.proveedor_id := null;
  elsif new.modalidad = 'ALQUILER_RECIBIDO' then
    new.cliente_id := null;
    if new.obra_id is null then
      raise exception 'El alquiler recibido debe estar asociado a una obra.';
    end if;
  else
    new.cliente_id := null;
    new.proveedor_id := null;
    if new.obra_id is null then
      raise exception 'El parte interno debe estar asociado a una obra.';
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.proteger_parte_maquinaria()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    if old.estado in ('EN_REVISION', 'APROBADO') and not public.es_gerente() then
      raise exception 'No se puede eliminar un parte en revisión o aprobado.';
    end if;
    return old;
  end if;

  if old.estado in ('EN_REVISION', 'APROBADO')
     and coalesce(current_setting('aicbim.parte_sync', true), 'off') <> 'on'
     and not public.es_gerente() then
    raise exception 'El parte está en revisión o aprobado y no puede modificarse.';
  end if;

  return new;
end;
$$;

drop trigger if exists numerar_parte_maquinaria on public.partes_maquinaria;
create trigger numerar_parte_maquinaria
  before insert on public.partes_maquinaria
  for each row execute function public.numerar_parte_maquinaria();

drop trigger if exists preparar_parte_maquinaria on public.partes_maquinaria;
create trigger preparar_parte_maquinaria
  before insert or update on public.partes_maquinaria
  for each row execute function public.preparar_parte_maquinaria();

drop trigger if exists proteger_parte_maquinaria on public.partes_maquinaria;
create trigger proteger_parte_maquinaria
  before update or delete on public.partes_maquinaria
  for each row execute function public.proteger_parte_maquinaria();

create or replace function public.enviar_parte_maquinaria_aprobacion(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_parte record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_parte
  from public.partes_maquinaria
  where id = p_id
  for update;

  if not found then
    raise exception 'El parte de maquinaria no existe.';
  end if;

  if not (
    (v_parte.obra_id is not null and public.puede_ejecutar_obra(v_parte.obra_id))
    or (v_parte.obra_id is null and public.puede_gestionar_maquinaria())
  ) then
    raise exception 'No autorizado para enviar este parte.';
  end if;

  if not (public.tiene_permiso('parte_maquinaria.enviar') or public.es_gerente()) then
    raise exception 'No autorizado para enviar partes de maquinaria a aprobación.';
  end if;

  if v_parte.estado not in ('BORRADOR', 'OBSERVADO') then
    raise exception 'El parte ya está en revisión o aprobado.';
  end if;

  if v_parte.aprobacion_id is not null then
    select estado into v_existente
    from public.aprobaciones
    where id = v_parte.aprobacion_id;
  end if;

  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para este parte.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'parte_maquinaria',
    p_id::text,
    'Parte de maquinaria N° ' || coalesce(v_parte.numero::text, 'sin número'),
    v_parte.obra_id
  );

  perform set_config('aicbim.parte_sync', 'on', true);
  update public.partes_maquinaria
  set aprobacion_id = v_aprobacion_id,
      estado = 'EN_REVISION'
  where id = p_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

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

create or replace function public.aprobacion_bigint(p_id text)
returns bigint
language sql
immutable
as $$
  select case when p_id ~ '^[0-9]+$' then p_id::bigint else null end
$$;

create or replace function public.maquinaria_sync_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.entidad <> 'parte_maquinaria' then
    return new;
  end if;

  perform set_config('aicbim.parte_sync', 'on', true);

  if new.estado in ('EN_REVISION', 'OBSERVADO') then
    update public.partes_maquinaria
    set estado = new.estado
    where id = public.aprobacion_uuid(new.entidad_id);
  elsif new.estado = 'APROBADO' then
    update public.partes_maquinaria
    set estado = 'APROBADO',
        aprobado_por = new.resuelto_por,
        aprobado_en = coalesce(new.resuelto_en, now())
    where id = public.aprobacion_uuid(new.entidad_id);
  elsif new.estado = 'ANULADO' then
    update public.partes_maquinaria
    set estado = 'ANULADO'
    where id = public.aprobacion_uuid(new.entidad_id);
  end if;

  return new;
end;
$$;

drop trigger if exists maquinaria_sync_aprobacion on public.aprobaciones;
create trigger maquinaria_sync_aprobacion
  after update of estado on public.aprobaciones
  for each row execute function public.maquinaria_sync_aprobacion();

create or replace function public.aplicar_parte_maquinaria_aprobado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_igv numeric(6,4) := 0.1800;
  v_cxp record;
begin
  if new.estado <> 'APROBADO' or old.estado = 'APROBADO' then
    return new;
  end if;

  update public.maquinaria e
  set lectura_actual = greatest(coalesce(e.lectura_actual, 0), new.horometro_final),
      estado = case
        when e.estado in ('EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA') then e.estado
        when exists (
          select 1
          from public.asignacion_equipo a
          where a.equipo_id = e.id
            and a.estado = 'ACTIVA'
            and a.fecha_inicio <= new.fecha
            and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= new.fecha
        ) then 'ASIGNADO'
        else 'DISPONIBLE'
      end
  where e.id = new.equipo_id;

  if new.obra_id is not null and new.costo_total > 0 then
    insert into public.costos_obra (
      obra_id, equipo_id, parte_id, origen, origen_id, fecha, categoria,
      descripcion, monto, created_by
    )
    values (
      new.obra_id,
      new.equipo_id,
      new.id,
      'PARTE_MAQUINARIA',
      new.id::text,
      new.fecha,
      'MAQUINARIA',
      'Parte de maquinaria N° ' || coalesce(new.numero::text, ''),
      new.costo_total,
      auth.uid()
    )
    on conflict (origen, origen_id) do update
    set monto = excluded.monto,
        fecha = excluded.fecha,
        descripcion = excluded.descripcion,
        updated_at = now();
  end if;

  if new.modalidad = 'ALQUILER_RECIBIDO' and new.proveedor_id is not null and new.costo_total > 0 then
    select igv_tasa into v_igv from public.parametros where id = 1;
    v_igv := coalesce(v_igv, 0.1800);

    insert into public.cuentas_por_pagar (
      proveedor_id, obra_id, origen, origen_id, fecha_emision,
      moneda, subtotal, igv, total, neto_pagar, estado, created_by
    )
    values (
      new.proveedor_id,
      new.obra_id,
      'PARTE_MAQUINARIA',
      new.id::text,
      new.fecha,
      'PEN',
      new.costo_total,
      round(new.costo_total * v_igv, 2),
      round(new.costo_total * (1 + v_igv), 2),
      round(new.costo_total * (1 + v_igv), 2),
      'PENDIENTE',
      auth.uid()
    )
    on conflict (origen, origen_id) do update
    set subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        neto_pagar = excluded.neto_pagar,
        updated_at = now();
  end if;

  insert into public.eventos_modulo (
    tipo, entidad, entidad_id, obra_id, payload, created_by
  )
  values (
    'parte_maquinaria.aprobado',
    'parte_maquinaria',
    new.id::text,
    new.obra_id,
    jsonb_build_object(
      'parte_id', new.id,
      'numero', new.numero,
      'equipo_id', new.equipo_id,
      'obra_id', new.obra_id,
      'cliente_id', new.cliente_id,
      'fecha', new.fecha,
      'horas', new.horas_trabajadas,
      'costo_total', new.costo_total,
      'monto_facturable', new.monto_facturable,
      'modalidad', new.modalidad
    ),
    auth.uid()
  );

  perform pg_notify(
    'parte_maquinaria.aprobado',
    jsonb_build_object(
      'parte_id', new.id,
      'obra_id', new.obra_id,
      'cliente_id', new.cliente_id,
      'monto_facturable', new.monto_facturable
    )::text
  );

  return new;
end;
$$;

drop trigger if exists aplicar_parte_maquinaria_aprobado on public.partes_maquinaria;
create trigger aplicar_parte_maquinaria_aprobado
  after update of estado on public.partes_maquinaria
  for each row execute function public.aplicar_parte_maquinaria_aprobado();

-- ================================================================
-- 6. COMBUSTIBLE
-- ================================================================
create table if not exists public.combustible_movimientos (
  id uuid primary key default gen_random_uuid(),
  equipo_id uuid not null references public.maquinaria(id) on delete cascade,
  obra_id bigint references public.projects(id) on delete set null,
  parte_id uuid references public.partes_maquinaria(id) on delete set null,
  proveedor_id uuid references public.proveedores(id) on delete set null,
  tipo text not null default 'DESPACHO'
    check (tipo in ('DESPACHO', 'INGRESO', 'AJUSTE')),
  fecha date not null default current_date,
  galones numeric(10,2) not null check (galones > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  monto numeric(14,2) generated always as (round(galones * precio_unitario, 2)) stored,
  lectura_medidor numeric(14,2),
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists combustible_equipo_idx
  on public.combustible_movimientos (equipo_id, fecha desc);

create index if not exists combustible_obra_idx
  on public.combustible_movimientos (obra_id, fecha desc);

create or replace function public.validar_combustible()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_parte record;
begin
  if new.parte_id is not null then
    select * into v_parte from public.partes_maquinaria where id = new.parte_id;
    if not found or v_parte.equipo_id <> new.equipo_id then
      raise exception 'El parte de combustible no corresponde al equipo.';
    end if;
    if new.obra_id is null then
      new.obra_id := v_parte.obra_id;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists validar_combustible on public.combustible_movimientos;
create trigger validar_combustible
  before insert or update on public.combustible_movimientos
  for each row execute function public.validar_combustible();

create or replace function public.registrar_costo_combustible()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.costos_obra
    where origen = 'COMBUSTIBLE' and origen_id = old.id::text;
    return old;
  end if;

  if new.tipo = 'DESPACHO' and new.obra_id is not null and new.monto > 0 then
    insert into public.costos_obra (
      obra_id, equipo_id, origen, origen_id, fecha, categoria,
      descripcion, monto, created_by
    )
    values (
      new.obra_id,
      new.equipo_id,
      'COMBUSTIBLE',
      new.id::text,
      new.fecha,
      'COMBUSTIBLE',
      'Despacho de combustible',
      new.monto,
      auth.uid()
    )
    on conflict (origen, origen_id) do update
    set monto = excluded.monto,
        fecha = excluded.fecha,
        updated_at = now();
  else
    delete from public.costos_obra
    where origen = 'COMBUSTIBLE' and origen_id = new.id::text;
  end if;

  return new;
end;
$$;

drop trigger if exists registrar_costo_combustible on public.combustible_movimientos;
create trigger registrar_costo_combustible
  after insert or update or delete on public.combustible_movimientos
  for each row execute function public.registrar_costo_combustible();

-- ================================================================
-- 7. MANTENIMIENTO
-- ================================================================
create table if not exists public.planes_mantenimiento (
  id uuid primary key default gen_random_uuid(),
  equipo_id uuid not null references public.maquinaria(id) on delete cascade,
  nombre text not null,
  tipo_intervalo text not null default 'HORAS'
    check (tipo_intervalo in ('HORAS', 'KILOMETROS', 'DIAS')),
  intervalo_valor numeric(14,2) not null check (intervalo_valor > 0),
  alerta_antes numeric(14,2) not null default 20 check (alerta_antes >= 0),
  ultimo_servicio_lectura numeric(14,2),
  ultimo_servicio_fecha date,
  proximo_servicio_lectura numeric(14,2),
  proximo_servicio_fecha date,
  activo boolean not null default true,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists planes_mantenimiento_equipo_idx
  on public.planes_mantenimiento (equipo_id, activo);

create or replace function public.preparar_plan_mantenimiento()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_lectura numeric(14,2);
begin
  select lectura_actual into v_lectura
  from public.maquinaria
  where id = new.equipo_id;

  if new.ultimo_servicio_lectura is null then
    new.ultimo_servicio_lectura := coalesce(v_lectura, 0);
  end if;
  if new.ultimo_servicio_fecha is null then
    new.ultimo_servicio_fecha := current_date;
  end if;

  if new.tipo_intervalo = 'DIAS' then
    new.proximo_servicio_lectura := null;
    new.proximo_servicio_fecha := new.ultimo_servicio_fecha + new.intervalo_valor::integer;
  else
    new.proximo_servicio_lectura := new.ultimo_servicio_lectura + new.intervalo_valor;
    new.proximo_servicio_fecha := null;
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_plan_mantenimiento on public.planes_mantenimiento;
create trigger preparar_plan_mantenimiento
  before insert or update on public.planes_mantenimiento
  for each row execute function public.preparar_plan_mantenimiento();

create table if not exists public.ordenes_trabajo (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  equipo_id uuid not null references public.maquinaria(id) on delete restrict,
  plan_id uuid references public.planes_mantenimiento(id) on delete set null,
  obra_id bigint references public.projects(id) on delete set null,
  proveedor_id uuid references public.proveedores(id) on delete set null,
  responsable_id uuid references public.trabajadores(id) on delete set null,
  tipo text not null default 'PREVENTIVO'
    check (tipo in ('PREVENTIVO', 'CORRECTIVO', 'INSPECCION')),
  estado text not null default 'ABIERTA'
    check (estado in ('ABIERTA', 'EN_PROCESO', 'CERRADA', 'ANULADA')),
  fecha_apertura date not null default current_date,
  fecha_cierre date,
  descripcion text not null,
  reporte_falla text,
  costo_repuestos numeric(14,2) not null default 0 check (costo_repuestos >= 0),
  costo_mano_obra numeric(14,2) not null default 0 check (costo_mano_obra >= 0),
  costo_total numeric(14,2) generated always as (round(costo_repuestos + costo_mano_obra, 2)) stored,
  dias_fuera_servicio integer,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (fecha_cierre is null or fecha_cierre >= fecha_apertura)
);

create index if not exists ordenes_trabajo_equipo_idx
  on public.ordenes_trabajo (equipo_id, fecha_apertura desc);

create index if not exists ordenes_trabajo_estado_idx
  on public.ordenes_trabajo (estado, fecha_apertura desc);

create table if not exists public.orden_trabajo_repuestos (
  id uuid primary key default gen_random_uuid(),
  orden_id uuid not null references public.ordenes_trabajo(id) on delete cascade,
  descripcion text not null,
  cantidad numeric(12,4) not null default 1 check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  costo numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists orden_repuestos_orden_idx
  on public.orden_trabajo_repuestos (orden_id);

create table if not exists public.orden_trabajo_mano_obra (
  id uuid primary key default gen_random_uuid(),
  orden_id uuid not null references public.ordenes_trabajo(id) on delete cascade,
  trabajador_id uuid references public.trabajadores(id) on delete set null,
  descripcion text not null,
  horas numeric(8,2) not null default 0 check (horas >= 0),
  costo_hora numeric(14,4) not null default 0 check (costo_hora >= 0),
  costo numeric(14,2) generated always as (round(horas * costo_hora, 2)) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists orden_mano_obra_orden_idx
  on public.orden_trabajo_mano_obra (orden_id);

create or replace function public.recalcular_orden_trabajo(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.ordenes_trabajo o
  set costo_repuestos = coalesce((
        select sum(r.costo)
        from public.orden_trabajo_repuestos r
        where r.orden_id = p_id and r.deleted_at is null
      ), 0),
      costo_mano_obra = coalesce((
        select sum(m.costo)
        from public.orden_trabajo_mano_obra m
        where m.orden_id = p_id and m.deleted_at is null
      ), 0)
  where o.id = p_id;
end;
$$;

create or replace function public.preparar_orden_trabajo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.codigo is null or trim(new.codigo) = '' then
    new.codigo := 'OT-' || to_char(now(), 'YYYYMMDDHH24MISS') || '-' ||
      upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 4));
  end if;

  if new.estado = 'CERRADA' and new.fecha_cierre is null then
    new.fecha_cierre := current_date;
  end if;

  if new.fecha_cierre is not null then
    new.dias_fuera_servicio := new.fecha_cierre - new.fecha_apertura;
  else
    new.dias_fuera_servicio := null;
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_orden_trabajo on public.ordenes_trabajo;
create trigger preparar_orden_trabajo
  before insert or update on public.ordenes_trabajo
  for each row execute function public.preparar_orden_trabajo();

create or replace function public.recalcular_orden_desde_detalle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_orden_id uuid;
begin
  v_orden_id := case when tg_op = 'DELETE' then old.orden_id else new.orden_id end;
  perform public.recalcular_orden_trabajo(v_orden_id);
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists recalcular_repuestos_orden on public.orden_trabajo_repuestos;
create trigger recalcular_repuestos_orden
  after insert or update or delete on public.orden_trabajo_repuestos
  for each row execute function public.recalcular_orden_desde_detalle();

drop trigger if exists recalcular_mano_obra_orden on public.orden_trabajo_mano_obra;
create trigger recalcular_mano_obra_orden
  after insert or update or delete on public.orden_trabajo_mano_obra
  for each row execute function public.recalcular_orden_desde_detalle();

create or replace function public.aplicar_orden_trabajo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipo_id uuid;
  v_plan_id uuid;
  v_lectura numeric(14,2);
  v_activa boolean;
  v_estado_equipo text;
begin
  if tg_op = 'DELETE' then
    v_equipo_id := old.equipo_id;
    v_plan_id := old.plan_id;
    v_lectura := null;
    v_estado_equipo := old.estado;
  else
    v_equipo_id := new.equipo_id;
    v_plan_id := new.plan_id;
    v_estado_equipo := new.estado;
  end if;

  select lectura_actual into v_lectura
  from public.maquinaria
  where id = v_equipo_id;

  if v_estado_equipo in ('ABIERTA', 'EN_PROCESO') then
    update public.maquinaria
    set estado = 'EN_MANTENIMIENTO'
    where id = v_equipo_id
      and estado <> 'DE_BAJA';
  else
    if v_plan_id is not null and tg_op <> 'DELETE' and new.estado = 'CERRADA' then
      update public.planes_mantenimiento
      set ultimo_servicio_lectura = coalesce(v_lectura, ultimo_servicio_lectura),
          ultimo_servicio_fecha = coalesce(new.fecha_cierre, current_date)
      where id = v_plan_id;
    end if;

    select exists (
      select 1
      from public.asignacion_equipo a
      where a.equipo_id = v_equipo_id
        and a.estado = 'ACTIVA'
        and a.fecha_inicio <= current_date
        and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
    ) into v_activa;

    update public.maquinaria
    set estado = case when v_activa then 'ASIGNADO' else 'DISPONIBLE' end
    where id = v_equipo_id
      and estado not in ('DE_BAJA', 'FUERA_SERVICIO');
  end if;

  if tg_op <> 'DELETE' and new.estado = 'CERRADA' and new.obra_id is not null and new.costo_total > 0 then
    insert into public.costos_obra (
      obra_id, equipo_id, origen, origen_id, fecha, categoria,
      descripcion, monto, created_by
    )
    values (
      new.obra_id,
      new.equipo_id,
      'MANTENIMIENTO',
      new.id::text,
      coalesce(new.fecha_cierre, current_date),
      'MANTENIMIENTO',
      'Orden de trabajo ' || new.codigo,
      new.costo_total,
      auth.uid()
    )
    on conflict (origen, origen_id) do update
    set monto = excluded.monto,
        fecha = excluded.fecha,
        descripcion = excluded.descripcion,
        updated_at = now();

    insert into public.eventos_modulo (
      tipo, entidad, entidad_id, obra_id, payload, created_by
    )
    values (
      'mantenimiento.cerrado',
      'orden_trabajo',
      new.id::text,
      new.obra_id,
      jsonb_build_object(
        'orden_id', new.id,
        'codigo', new.codigo,
        'equipo_id', new.equipo_id,
        'costo_total', new.costo_total
      ),
      auth.uid()
    );
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists aplicar_orden_trabajo on public.ordenes_trabajo;
create trigger aplicar_orden_trabajo
  after insert or update or delete on public.ordenes_trabajo
  for each row execute function public.aplicar_orden_trabajo();

-- ================================================================
-- 8. COSTOS, CUENTAS POR PAGAR Y EVENTOS
-- ================================================================
create table if not exists public.costos_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint references public.projects(id) on delete cascade,
  equipo_id uuid references public.maquinaria(id) on delete set null,
  parte_id uuid references public.partes_maquinaria(id) on delete set null,
  origen text not null,
  origen_id text not null,
  fecha date not null default current_date,
  categoria text not null default 'MAQUINARIA',
  descripcion text,
  monto numeric(14,2) not null check (monto >= 0),
  moneda char(3) not null default 'PEN',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (origen, origen_id)
);

create index if not exists costos_obra_obra_idx
  on public.costos_obra (obra_id, fecha desc);

create index if not exists costos_obra_equipo_idx
  on public.costos_obra (equipo_id, fecha desc);

create table if not exists public.cuentas_por_pagar (
  id uuid primary key default gen_random_uuid(),
  proveedor_id uuid not null references public.proveedores(id) on delete restrict,
  obra_id bigint references public.projects(id) on delete set null,
  origen text not null default 'PARTE_MAQUINARIA',
  origen_id text not null,
  fecha_emision date not null default current_date,
  fecha_vencimiento date,
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  detraccion numeric(14,2) not null default 0 check (detraccion >= 0),
  neto_pagar numeric(14,2) not null default 0 check (neto_pagar >= 0),
  estado text not null default 'PENDIENTE'
    check (estado in ('PENDIENTE', 'PAGADA', 'ANULADA')),
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (origen, origen_id)
);

create index if not exists cuentas_por_pagar_proveedor_idx
  on public.cuentas_por_pagar (proveedor_id, estado);

create table if not exists public.eventos_modulo (
  id uuid primary key default gen_random_uuid(),
  tipo text not null,
  entidad text not null,
  entidad_id text,
  obra_id bigint references public.projects(id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,
  leido boolean not null default false,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

create index if not exists eventos_modulo_tipo_idx
  on public.eventos_modulo (tipo, created_at desc);

create index if not exists eventos_modulo_obra_idx
  on public.eventos_modulo (obra_id, created_at desc);

-- ================================================================
-- 9. ALQUILERES A TERCEROS
-- ================================================================
create table if not exists public.cotizaciones_alquiler (
  id uuid primary key default gen_random_uuid(),
  numero text not null unique,
  cliente_id uuid not null references public.clients(id) on delete restrict,
  fecha date not null default current_date,
  validez_dias integer not null default 15 check (validez_dias > 0),
  moneda char(3) not null default 'PEN',
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'ENVIADA', 'APROBADA', 'RECHAZADA', 'ANULADA')),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists cotizaciones_alquiler_cliente_idx
  on public.cotizaciones_alquiler (cliente_id, fecha desc);

create table if not exists public.cotizacion_alquiler_items (
  id uuid primary key default gen_random_uuid(),
  cotizacion_id uuid not null references public.cotizaciones_alquiler(id) on delete cascade,
  equipo_id uuid not null references public.maquinaria(id) on delete restrict,
  descripcion text not null,
  unidad text not null default 'HORA' check (unidad in ('HORA', 'DIA', 'MES')),
  cantidad numeric(12,2) not null default 1 check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  importe numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists cotizacion_alquiler_items_cotizacion_idx
  on public.cotizacion_alquiler_items (cotizacion_id);

create or replace function public.recalcular_cotizacion_alquiler(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subtotal numeric(14,2);
  v_igv_tasa numeric(6,4);
begin
  select coalesce(sum(importe), 0) into v_subtotal
  from public.cotizacion_alquiler_items
  where cotizacion_id = p_id and deleted_at is null;

  select coalesce(igv_tasa, 0.18) into v_igv_tasa
  from public.parametros where id = 1;

  update public.cotizaciones_alquiler
  set subtotal = v_subtotal,
      igv = round(v_subtotal * coalesce(v_igv_tasa, 0.18), 2),
      total = round(v_subtotal * (1 + coalesce(v_igv_tasa, 0.18)), 2)
  where id = p_id;
end;
$$;

create or replace function public.recalcular_cotizacion_desde_item()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cotizacion_id uuid;
begin
  v_cotizacion_id := case when tg_op = 'DELETE' then old.cotizacion_id else new.cotizacion_id end;
  perform public.recalcular_cotizacion_alquiler(v_cotizacion_id);
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists recalcular_cotizacion_desde_item on public.cotizacion_alquiler_items;
create trigger recalcular_cotizacion_desde_item
  after insert or update or delete on public.cotizacion_alquiler_items
  for each row execute function public.recalcular_cotizacion_desde_item();

create table if not exists public.valorizaciones_alquiler (
  id bigint generated always as identity primary key,
  numero text not null unique,
  cliente_id uuid not null references public.clients(id) on delete restrict,
  periodo_inicio date not null,
  periodo_fin date not null,
  fecha_emision date not null default current_date,
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  detraccion_tipo_id uuid references public.detraccion_tipos(id) on delete set null,
  detraccion_pct numeric(6,4) not null default 0 check (detraccion_pct >= 0 and detraccion_pct <= 1),
  detraccion_monto numeric(14,2) not null default 0 check (detraccion_monto >= 0),
  neto_pagar numeric(14,2) not null default 0 check (neto_pagar >= 0),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'APROBADA', 'FACTURADA', 'ANULADA')),
  factura_id uuid,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (periodo_fin >= periodo_inicio),
  unique (cliente_id, periodo_inicio, periodo_fin)
);

create index if not exists valorizaciones_alquiler_cliente_idx
  on public.valorizaciones_alquiler (cliente_id, periodo_inicio desc);

create table if not exists public.valorizacion_alquiler_detalle (
  id uuid primary key default gen_random_uuid(),
  valorizacion_id bigint not null references public.valorizaciones_alquiler(id) on delete cascade,
  equipo_id uuid not null references public.maquinaria(id) on delete restrict,
  horas numeric(12,2) not null default 0 check (horas >= 0),
  tarifa numeric(14,4) not null default 0 check (tarifa >= 0),
  importe numeric(14,2) generated always as (round(horas * tarifa, 2)) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (valorizacion_id, equipo_id)
);

create index if not exists valorizacion_alquiler_detalle_idx
  on public.valorizacion_alquiler_detalle (valorizacion_id);

create table if not exists public.facturas_alquiler (
  id uuid primary key default gen_random_uuid(),
  valorizacion_id bigint not null unique references public.valorizaciones_alquiler(id) on delete restrict,
  cliente_id uuid not null references public.clients(id) on delete restrict,
  serie text not null,
  numero text not null,
  fecha_emision date not null default current_date,
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  detraccion_tipo_id uuid references public.detraccion_tipos(id) on delete set null,
  detraccion_pct numeric(6,4) not null default 0 check (detraccion_pct >= 0 and detraccion_pct <= 1),
  detraccion_monto numeric(14,2) not null default 0 check (detraccion_monto >= 0),
  neto_pagar numeric(14,2) not null default 0 check (neto_pagar >= 0),
  estado text not null default 'EMITIDA'
    check (estado in ('EMITIDA', 'ANULADA')),
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (serie, numero)
);

alter table public.valorizaciones_alquiler
  drop constraint if exists valorizaciones_alquiler_factura_id_fkey;
alter table public.valorizaciones_alquiler
  add constraint valorizaciones_alquiler_factura_id_fkey
  foreign key (factura_id) references public.facturas_alquiler(id) on delete set null;

create index if not exists facturas_alquiler_cliente_idx
  on public.facturas_alquiler (cliente_id, fecha_emision desc);

create or replace function public.generar_valorizacion_alquiler(
  p_cliente_id uuid,
  p_periodo_inicio date,
  p_periodo_fin date
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
  v_numero text;
  v_subtotal numeric(14,2);
  v_igv_tasa numeric(6,4);
  v_igv numeric(14,2);
  v_total numeric(14,2);
  v_det_tipo record;
  v_det_monto numeric(14,2) := 0;
  v_det_pct numeric(6,4) := 0;
  v_neto numeric(14,2);
  v_item record;
begin
  if not (
    public.es_gerente()
    or public.tiene_permiso('finanzas.crear')
    or public.tiene_permiso('maquinaria.editar')
  ) then
    raise exception 'No autorizado para generar valorizaciones de alquiler.';
  end if;

  if p_periodo_fin < p_periodo_inicio then
    raise exception 'El período de la valorización es inválido.';
  end if;

  if exists (
    select 1 from public.valorizaciones_alquiler
    where cliente_id = p_cliente_id
      and periodo_inicio = p_periodo_inicio
      and periodo_fin = p_periodo_fin
      and estado <> 'ANULADA'
  ) then
    raise exception 'Ya existe una valorización para ese cliente y período.';
  end if;

  v_numero := 'VAL-ALQ-' || to_char(p_periodo_fin, 'YYYYMM') || '-' ||
    lpad((
      select count(*) + 1
      from public.valorizaciones_alquiler
      where cliente_id = p_cliente_id
    )::text, 4, '0');

  insert into public.valorizaciones_alquiler (
    numero, cliente_id, periodo_inicio, periodo_fin, moneda, estado
  )
  values (v_numero, p_cliente_id, p_periodo_inicio, p_periodo_fin, 'PEN', 'BORRADOR')
  returning id into v_id;

  for v_item in
    select
      p.equipo_id,
      round(sum(p.horas_trabajadas), 2) as horas,
      max(p.tarifa_facturable) as tarifa,
      round(sum(p.monto_facturable), 2) as importe
    from public.partes_maquinaria p
    where p.cliente_id = p_cliente_id
      and p.estado = 'APROBADO'
      and p.es_facturable
      and p.fecha between p_periodo_inicio and p_periodo_fin
    group by p.equipo_id
    having sum(p.horas_trabajadas) > 0
  loop
    insert into public.valorizacion_alquiler_detalle (
      valorizacion_id, equipo_id, horas, tarifa
    )
    values (v_id, v_item.equipo_id, v_item.horas, v_item.tarifa);
  end loop;

  select coalesce(sum(importe), 0) into v_subtotal
  from public.valorizacion_alquiler_detalle
  where valorizacion_id = v_id and deleted_at is null;

  if v_subtotal = 0 then
    raise exception 'No hay partes facturables aprobados para ese cliente y período.';
  end if;

  select coalesce(igv_tasa, 0.18) into v_igv_tasa
  from public.parametros where id = 1;
  v_igv_tasa := coalesce(v_igv_tasa, 0.18);
  v_igv := round(v_subtotal * v_igv_tasa, 2);
  v_total := v_subtotal + v_igv;

  select * into v_det_tipo
  from public.detraccion_tipos
  where codigo = 'ARRENDAMIENTO_BIENES' and activo
  limit 1;

  if found then
    v_det_pct := v_det_tipo.porcentaje;
    if v_subtotal >= v_det_tipo.monto_minimo then
      v_det_monto := round(v_subtotal * v_det_pct, 2);
    end if;
  end if;

  v_neto := v_total - v_det_monto;

  update public.valorizaciones_alquiler
  set subtotal = v_subtotal,
      igv = v_igv,
      total = v_total,
      detraccion_tipo_id = v_det_tipo.id,
      detraccion_pct = v_det_pct,
      detraccion_monto = v_det_monto,
      neto_pagar = v_neto
  where id = v_id;

  return v_id;
end;
$$;

create or replace function public.emitir_factura_alquiler(
  p_valorizacion_id bigint,
  p_serie text,
  p_numero text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_val record;
  v_id uuid;
begin
  if not (
    public.es_gerente()
    or public.tiene_permiso('finanzas.crear')
    or public.tiene_permiso('comprobante.crear')
  ) then
    raise exception 'No autorizado para emitir facturas de alquiler.';
  end if;

  select * into v_val
  from public.valorizaciones_alquiler
  where id = p_valorizacion_id
  for update;

  if not found then
    raise exception 'La valorización de alquiler no existe.';
  end if;
  if v_val.estado = 'FACTURADA' then
    raise exception 'La valorización ya fue facturada.';
  end if;
  if v_val.estado = 'ANULADA' then
    raise exception 'La valorización está anulada.';
  end if;
  if v_val.subtotal <= 0 then
    raise exception 'La valorización no tiene importe facturable.';
  end if;

  insert into public.facturas_alquiler (
    valorizacion_id, cliente_id, serie, numero, fecha_emision, moneda,
    subtotal, igv, total, detraccion_tipo_id, detraccion_pct,
    detraccion_monto, neto_pagar, estado, created_by
  )
  values (
    v_val.id, v_val.cliente_id, trim(p_serie), trim(p_numero), current_date, v_val.moneda,
    v_val.subtotal, v_val.igv, v_val.total, v_val.detraccion_tipo_id, v_val.detraccion_pct,
    v_val.detraccion_monto, v_val.neto_pagar, 'EMITIDA', auth.uid()
  )
  returning id into v_id;

  update public.valorizaciones_alquiler
  set estado = 'FACTURADA',
      factura_id = v_id
  where id = p_valorizacion_id;

  return v_id;
end;
$$;

-- ================================================================
-- 10. SINCRONIZACIÓN Y AUDITORÍA DE LAS TABLAS NUEVAS
-- ================================================================
do $$
declare
  t text;
  nuevas text[] := array[
    'proveedores', 'equipo_documentos', 'asignacion_equipo', 'partes_maquinaria',
    'combustible_movimientos', 'planes_mantenimiento', 'ordenes_trabajo',
    'orden_trabajo_repuestos', 'orden_trabajo_mano_obra', 'costos_obra',
    'cuentas_por_pagar', 'cotizaciones_alquiler', 'cotizacion_alquiler_items',
    'valorizaciones_alquiler', 'valorizacion_alquiler_detalle', 'facturas_alquiler'
  ];
begin
  foreach t in array nuevas loop
    execute format('alter table public.%I add column if not exists created_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists created_by uuid default auth.uid()', t);
    execute format('alter table public.%I add column if not exists updated_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists updated_by uuid', t);
    execute format('alter table public.%I add column if not exists deleted_at timestamptz', t);
    execute format('alter table public.%I add column if not exists device_id text', t);
    execute format('alter table public.%I add column if not exists sync_status text not null default ''SINCRONIZADO''', t);
    execute format('alter table public.%I add column if not exists version integer not null default 1', t);

    execute format('drop trigger if exists %I on public.%I', 'touch_' || t, t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_sync_row()', 'touch_' || t, t);

    execute format('drop trigger if exists %I on public.%I', 'audit_' || t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.audit_trigger()', 'audit_' || t, t);
  end loop;
end $$;

-- ================================================================
-- 11. HELPERS DE PERMISOS
-- ================================================================
create or replace function public.puede_ver_maquinaria()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_staff()
      and (
        public.es_gerente()
        or public.tiene_permiso('maquinaria.leer')
        or public.tiene_permiso('parte_maquinaria.leer')
        or public.tiene_permiso('mantenimiento.leer')
        or public.tiene_permiso('finanzas.leer')
      );
$$;

create or replace function public.puede_gestionar_maquinaria()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('maquinaria.crear')
      or public.tiene_permiso('maquinaria.editar')
      or public.tiene_permiso('mantenimiento.crear')
      or public.tiene_permiso('mantenimiento.editar');
$$;

create or replace function public.puede_editar_parte_maquinaria(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (
        p_obra_id is not null
        and public.puede_ejecutar_obra(p_obra_id)
        and (
          public.tiene_permiso('parte_maquinaria.crear')
          or public.tiene_permiso('parte_maquinaria.editar')
        )
      )
      or (
        p_obra_id is null
        and public.puede_gestionar_maquinaria()
      );
$$;

create or replace function public.puede_gestionar_alquileres()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('finanzas.crear')
      or public.tiene_permiso('finanzas.editar')
      or public.tiene_permiso('maquinaria.editar');
$$;

revoke execute on function public.puede_ver_maquinaria() from public, anon;
revoke execute on function public.puede_gestionar_maquinaria() from public, anon;
revoke execute on function public.puede_editar_parte_maquinaria(bigint) from public, anon;
revoke execute on function public.puede_gestionar_alquileres() from public, anon;
grant execute on function public.puede_ver_maquinaria() to authenticated;
grant execute on function public.puede_gestionar_maquinaria() to authenticated;
grant execute on function public.puede_editar_parte_maquinaria(bigint) to authenticated;
grant execute on function public.puede_gestionar_alquileres() to authenticated;

-- ================================================================
-- 12. RLS
-- ================================================================
alter table public.proveedores enable row level security;
alter table public.equipo_documentos enable row level security;
alter table public.asignacion_equipo enable row level security;
alter table public.partes_maquinaria enable row level security;
alter table public.combustible_movimientos enable row level security;
alter table public.planes_mantenimiento enable row level security;
alter table public.ordenes_trabajo enable row level security;
alter table public.orden_trabajo_repuestos enable row level security;
alter table public.orden_trabajo_mano_obra enable row level security;
alter table public.costos_obra enable row level security;
alter table public.cuentas_por_pagar enable row level security;
alter table public.cotizaciones_alquiler enable row level security;
alter table public.cotizacion_alquiler_items enable row level security;
alter table public.valorizaciones_alquiler enable row level security;
alter table public.valorizacion_alquiler_detalle enable row level security;
alter table public.facturas_alquiler enable row level security;
alter table public.eventos_modulo enable row level security;

drop policy if exists proveedores_select on public.proveedores;
create policy proveedores_select on public.proveedores
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists proveedores_write on public.proveedores;
create policy proveedores_write on public.proveedores
  for all to authenticated
  using (public.puede_gestionar_maquinaria())
  with check (public.puede_gestionar_maquinaria());

drop policy if exists equipo_documentos_select on public.equipo_documentos;
create policy equipo_documentos_select on public.equipo_documentos
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists equipo_documentos_write on public.equipo_documentos;
create policy equipo_documentos_write on public.equipo_documentos
  for all to authenticated
  using (public.puede_gestionar_maquinaria())
  with check (public.puede_gestionar_maquinaria());

drop policy if exists asignacion_equipo_select on public.asignacion_equipo;
create policy asignacion_equipo_select on public.asignacion_equipo
  for select to authenticated
  using (
    public.puede_ver_maquinaria()
    and (obra_id is null or public.puede_ver_obra(obra_id))
  );

drop policy if exists asignacion_equipo_write on public.asignacion_equipo;
create policy asignacion_equipo_write on public.asignacion_equipo
  for all to authenticated
  using (public.puede_gestionar_maquinaria())
  with check (public.puede_gestionar_maquinaria());

drop policy if exists partes_maquinaria_select on public.partes_maquinaria;
create policy partes_maquinaria_select on public.partes_maquinaria
  for select to authenticated
  using (
    public.tiene_permiso('parte_maquinaria.leer')
    and (obra_id is null or public.puede_ver_obra(obra_id))
    and public.puede_ver_maquinaria()
  );

drop policy if exists partes_maquinaria_insert on public.partes_maquinaria;
create policy partes_maquinaria_insert on public.partes_maquinaria
  for insert to authenticated
  with check (public.puede_editar_parte_maquinaria(obra_id));

drop policy if exists partes_maquinaria_update on public.partes_maquinaria;
create policy partes_maquinaria_update on public.partes_maquinaria
  for update to authenticated
  using (public.puede_editar_parte_maquinaria(obra_id))
  with check (public.puede_editar_parte_maquinaria(obra_id));

drop policy if exists partes_maquinaria_delete on public.partes_maquinaria;
create policy partes_maquinaria_delete on public.partes_maquinaria
  for delete to authenticated
  using (public.puede_editar_parte_maquinaria(obra_id));

drop policy if exists combustible_movimientos_select on public.combustible_movimientos;
create policy combustible_movimientos_select on public.combustible_movimientos
  for select to authenticated
  using (
    public.puede_ver_maquinaria()
    and (obra_id is null or public.puede_ver_obra(obra_id))
  );

drop policy if exists combustible_movimientos_write on public.combustible_movimientos;
create policy combustible_movimientos_write on public.combustible_movimientos
  for all to authenticated
  using (
    public.puede_gestionar_maquinaria()
    or (obra_id is not null and public.puede_ejecutar_obra(obra_id))
  )
  with check (
    public.puede_gestionar_maquinaria()
    or (obra_id is not null and public.puede_ejecutar_obra(obra_id))
  );

drop policy if exists planes_mantenimiento_select on public.planes_mantenimiento;
create policy planes_mantenimiento_select on public.planes_mantenimiento
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists planes_mantenimiento_write on public.planes_mantenimiento;
create policy planes_mantenimiento_write on public.planes_mantenimiento
  for all to authenticated
  using (public.puede_gestionar_maquinaria())
  with check (public.puede_gestionar_maquinaria());

drop policy if exists ordenes_trabajo_select on public.ordenes_trabajo;
create policy ordenes_trabajo_select on public.ordenes_trabajo
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists ordenes_trabajo_write on public.ordenes_trabajo;
create policy ordenes_trabajo_write on public.ordenes_trabajo
  for all to authenticated
  using (public.puede_gestionar_maquinaria())
  with check (public.puede_gestionar_maquinaria());

drop policy if exists orden_repuestos_select on public.orden_trabajo_repuestos;
create policy orden_repuestos_select on public.orden_trabajo_repuestos
  for select to authenticated
  using (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_ver_maquinaria()
    )
  );

drop policy if exists orden_repuestos_write on public.orden_trabajo_repuestos;
create policy orden_repuestos_write on public.orden_trabajo_repuestos
  for all to authenticated
  using (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_gestionar_maquinaria()
    )
  )
  with check (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_gestionar_maquinaria()
    )
  );

drop policy if exists orden_mano_obra_select on public.orden_trabajo_mano_obra;
create policy orden_mano_obra_select on public.orden_trabajo_mano_obra
  for select to authenticated
  using (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_ver_maquinaria()
    )
  );

drop policy if exists orden_mano_obra_write on public.orden_trabajo_mano_obra;
create policy orden_mano_obra_write on public.orden_trabajo_mano_obra
  for all to authenticated
  using (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_gestionar_maquinaria()
    )
  )
  with check (
    exists (
      select 1 from public.ordenes_trabajo o
      where o.id = orden_id and public.puede_gestionar_maquinaria()
    )
  );

drop policy if exists costos_obra_select on public.costos_obra;
create policy costos_obra_select on public.costos_obra
  for select to authenticated
  using (
    (obra_id is not null and public.puede_ver_obra(obra_id))
    or (obra_id is null and public.puede_ver_maquinaria())
  );

drop policy if exists costos_obra_write on public.costos_obra;
create policy costos_obra_write on public.costos_obra
  for all to authenticated
  using (
    (obra_id is not null and public.puede_ejecutar_obra(obra_id))
    or (obra_id is null and public.puede_gestionar_maquinaria())
  )
  with check (
    (obra_id is not null and public.puede_ejecutar_obra(obra_id))
    or (obra_id is null and public.puede_gestionar_maquinaria())
  );

drop policy if exists cuentas_por_pagar_select on public.cuentas_por_pagar;
create policy cuentas_por_pagar_select on public.cuentas_por_pagar
  for select to authenticated
  using (
    public.es_gerente()
    or public.tiene_permiso('finanzas.leer')
    or public.tiene_permiso('logistica.leer')
  );

drop policy if exists cuentas_por_pagar_write on public.cuentas_por_pagar;
create policy cuentas_por_pagar_write on public.cuentas_por_pagar
  for all to authenticated
  using (public.puede_gestionar_alquileres() or public.tiene_permiso('logistica.editar'))
  with check (public.puede_gestionar_alquileres() or public.tiene_permiso('logistica.editar'));

drop policy if exists cotizaciones_alquiler_select on public.cotizaciones_alquiler;
create policy cotizaciones_alquiler_select on public.cotizaciones_alquiler
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists cotizaciones_alquiler_write on public.cotizaciones_alquiler;
create policy cotizaciones_alquiler_write on public.cotizaciones_alquiler
  for all to authenticated
  using (public.puede_gestionar_alquileres())
  with check (public.puede_gestionar_alquileres());

drop policy if exists cotizacion_alquiler_items_select on public.cotizacion_alquiler_items;
create policy cotizacion_alquiler_items_select on public.cotizacion_alquiler_items
  for select to authenticated
  using (
    exists (
      select 1 from public.cotizaciones_alquiler c
      where c.id = cotizacion_id and public.puede_ver_maquinaria()
    )
  );

drop policy if exists cotizacion_alquiler_items_write on public.cotizacion_alquiler_items;
create policy cotizacion_alquiler_items_write on public.cotizacion_alquiler_items
  for all to authenticated
  using (
    exists (
      select 1 from public.cotizaciones_alquiler c
      where c.id = cotizacion_id and public.puede_gestionar_alquileres()
    )
  )
  with check (
    exists (
      select 1 from public.cotizaciones_alquiler c
      where c.id = cotizacion_id and public.puede_gestionar_alquileres()
    )
  );

drop policy if exists valorizaciones_alquiler_select on public.valorizaciones_alquiler;
create policy valorizaciones_alquiler_select on public.valorizaciones_alquiler
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists valorizaciones_alquiler_write on public.valorizaciones_alquiler;
create policy valorizaciones_alquiler_write on public.valorizaciones_alquiler
  for all to authenticated
  using (public.puede_gestionar_alquileres())
  with check (public.puede_gestionar_alquileres());

drop policy if exists valorizacion_alquiler_detalle_select on public.valorizacion_alquiler_detalle;
create policy valorizacion_alquiler_detalle_select on public.valorizacion_alquiler_detalle
  for select to authenticated
  using (
    exists (
      select 1 from public.valorizaciones_alquiler v
      where v.id = valorizacion_id and public.puede_ver_maquinaria()
    )
  );

drop policy if exists valorizacion_alquiler_detalle_write on public.valorizacion_alquiler_detalle;
create policy valorizacion_alquiler_detalle_write on public.valorizacion_alquiler_detalle
  for all to authenticated
  using (
    exists (
      select 1 from public.valorizaciones_alquiler v
      where v.id = valorizacion_id and public.puede_gestionar_alquileres()
    )
  )
  with check (
    exists (
      select 1 from public.valorizaciones_alquiler v
      where v.id = valorizacion_id and public.puede_gestionar_alquileres()
    )
  );

drop policy if exists facturas_alquiler_select on public.facturas_alquiler;
create policy facturas_alquiler_select on public.facturas_alquiler
  for select to authenticated
  using (public.puede_ver_maquinaria());

drop policy if exists facturas_alquiler_write on public.facturas_alquiler;
create policy facturas_alquiler_write on public.facturas_alquiler
  for all to authenticated
  using (public.puede_gestionar_alquileres() or public.tiene_permiso('comprobante.crear'))
  with check (public.puede_gestionar_alquileres() or public.tiene_permiso('comprobante.crear'));

drop policy if exists eventos_modulo_select on public.eventos_modulo;
create policy eventos_modulo_select on public.eventos_modulo
  for select to authenticated
  using (
    public.is_staff()
    and (obra_id is null or public.puede_ver_obra(obra_id))
  );

-- ================================================================
-- 13. VISTAS E INDICADORES
-- ================================================================
create or replace view public.vw_documentos_equipo_alertas as
select
  d.id,
  d.equipo_id,
  e.codigo_interno,
  e.nombre as equipo,
  d.tipo,
  d.nombre as documento,
  d.fecha_vencimiento,
  (d.fecha_vencimiento - current_date) as dias_restantes,
  case
    when d.fecha_vencimiento < current_date then 'VENCIDO'
    when d.fecha_vencimiento - current_date <= 5 then 'CRITICO'
    when d.fecha_vencimiento - current_date <= 15 then 'ALTO'
    when d.fecha_vencimiento - current_date <= 30 then 'MEDIO'
    else 'VIGENTE'
  end as nivel_alerta,
  d.obligatorio,
  d.storage_path
from public.equipo_documentos d
join public.maquinaria e on e.id = d.equipo_id
where d.deleted_at is null
  and d.fecha_vencimiento is not null;

grant select on public.vw_documentos_equipo_alertas to authenticated;

create or replace view public.vw_mantenimiento_alertas as
select
  p.id,
  p.equipo_id,
  e.codigo_interno,
  e.nombre as equipo,
  p.nombre as plan,
  p.tipo_intervalo,
  p.intervalo_valor,
  p.alerta_antes,
  p.ultimo_servicio_lectura,
  p.ultimo_servicio_fecha,
  p.proximo_servicio_lectura,
  p.proximo_servicio_fecha,
  case
    when p.tipo_intervalo = 'DIAS'
      then p.proximo_servicio_fecha - current_date
    else p.proximo_servicio_lectura - e.lectura_actual
  end as faltan,
  case
    when p.tipo_intervalo = 'DIAS'
      then (p.proximo_servicio_fecha - current_date) <= p.alerta_antes
    else (p.proximo_servicio_lectura - e.lectura_actual) <= p.alerta_antes
  end as alerta
from public.planes_mantenimiento p
join public.maquinaria e on e.id = p.equipo_id
where p.activo and p.deleted_at is null;

grant select on public.vw_mantenimiento_alertas to authenticated;

create or replace view public.vw_flota_calendario as
select
  a.id,
  a.equipo_id,
  e.codigo_interno,
  e.nombre as equipo,
  e.tipo,
  a.fecha_inicio,
  coalesce(a.fecha_fin_real, a.fecha_fin_prevista) as fecha_fin,
  a.modalidad,
  a.estado,
  a.obra_id,
  p.title as obra,
  a.cliente_id,
  coalesce(c.company_name, c.full_name) as cliente,
  a.proveedor_id,
  pr.razon_social as proveedor,
  a.operador_id,
  t.nombre as operador
from public.asignacion_equipo a
join public.maquinaria e on e.id = a.equipo_id
left join public.projects p on p.id = a.obra_id
left join public.clients c on c.id = a.cliente_id
left join public.proveedores pr on pr.id = a.proveedor_id
left join public.trabajadores t on t.id = a.operador_id
where a.estado <> 'CANCELADA' and a.deleted_at is null;

grant select on public.vw_flota_calendario to authenticated;

create or replace view public.vw_combustible_rendimiento as
with partes as (
  select
    equipo_id,
    sum(case when fecha >= current_date - 30 then horas_trabajadas else 0 end) as horas_30d,
    sum(case when fecha < current_date - 30 then horas_trabajadas else 0 end) as horas_hist
  from public.partes_maquinaria
  where estado = 'APROBADO' and deleted_at is null
  group by equipo_id
),
combustible as (
  select
    equipo_id,
    sum(case when fecha >= current_date - 30 then galones else 0 end) as galones_30d,
    sum(case when fecha < current_date - 30 then galones else 0 end) as galones_hist
  from public.combustible_movimientos
  where tipo = 'DESPACHO' and deleted_at is null
  group by equipo_id
),
base as (
  select
    e.id as equipo_id,
    e.codigo_interno,
    e.nombre as equipo,
    coalesce(p.horas_30d, 0) as horas_30d,
    coalesce(p.horas_hist, 0) as horas_hist,
    coalesce(c.galones_30d, 0) as galones_30d,
    coalesce(c.galones_hist, 0) as galones_hist
  from public.maquinaria e
  left join partes p on p.equipo_id = e.id
  left join combustible c on c.equipo_id = e.id
),
rendimiento as (
  select
    b.*,
    case when b.horas_30d > 0 then b.galones_30d / b.horas_30d else null end as galones_hora_30d,
    case when b.horas_hist > 0 then b.galones_hist / b.horas_hist else null end as galones_hora_hist
  from base b
)
select
  r.equipo_id,
  r.codigo_interno,
  r.equipo,
  round(r.horas_30d, 2) as horas_30d,
  round(r.galones_30d, 2) as galones_30d,
  round(r.galones_hora_30d, 4) as galones_hora_30d,
  round(r.galones_hora_hist, 4) as galones_hora_hist,
  case
    when r.galones_hora_hist is null or r.galones_hora_hist = 0 then 0
    else round(((coalesce(r.galones_hora_30d, 0) - r.galones_hora_hist) / r.galones_hora_hist) * 100, 2)
  end as desviacion_pct,
  case
    when r.galones_hora_hist is null or r.galones_hora_hist = 0 then false
    else abs((coalesce(r.galones_hora_30d, 0) - r.galones_hora_hist) / r.galones_hora_hist)
      > coalesce((select desviacion_combustible_pct from public.parametros where id = 1), 0.15)
  end as alerta
from rendimiento r;

grant select on public.vw_combustible_rendimiento to authenticated;

create or replace view public.vw_alquiler_facturable as
select
  p.cliente_id,
  coalesce(c.company_name, c.full_name) as cliente,
  p.equipo_id,
  e.codigo_interno,
  e.nombre as equipo,
  date_trunc('month', p.fecha)::date as periodo,
  round(sum(p.horas_trabajadas), 2) as horas,
  round(sum(p.monto_facturable), 2) as importe
from public.partes_maquinaria p
join public.maquinaria e on e.id = p.equipo_id
join public.clients c on c.id = p.cliente_id
where p.estado = 'APROBADO'
  and p.es_facturable
  and p.deleted_at is null
group by p.cliente_id, c.company_name, c.full_name, p.equipo_id, e.codigo_interno, e.nombre, date_trunc('month', p.fecha);

grant select on public.vw_alquiler_facturable to authenticated;

create or replace view public.vw_flota_resumen as
select
  e.id,
  e.codigo_interno,
  e.codigo,
  e.nombre,
  e.tipo,
  e.marca,
  e.modelo,
  e.placa,
  e.estado,
  e.propiedad,
  e.tipo_medidor,
  e.lectura_actual,
  e.tarifa_interna_hora,
  e.tarifa_comercial_hora,
  e.ubicacion_actual,
  e.obra_actual_id,
  p.title as obra_actual,
  (
    select coalesce(c.company_name, c.full_name)
    from public.asignacion_equipo a
    join public.clients c on c.id = a.cliente_id
    where a.equipo_id = e.id
      and a.estado = 'ACTIVA'
      and a.fecha_inicio <= current_date
      and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
    order by a.fecha_inicio desc
    limit 1
  ) as cliente_actual,
  (
    select count(*)
    from public.equipo_documentos d
    where d.equipo_id = e.id
      and d.deleted_at is null
      and d.obligatorio
      and d.fecha_vencimiento is not null
      and d.fecha_vencimiento < current_date
  ) as documentos_vencidos,
  (
    select count(*)
    from public.ordenes_trabajo o
    where o.equipo_id = e.id
      and o.estado in ('ABIERTA', 'EN_PROCESO')
      and o.deleted_at is null
  ) as ordenes_abiertas,
  coalesce((
    select round(sum(p.horas_trabajadas), 2)
    from public.partes_maquinaria p
    where p.equipo_id = e.id
      and p.estado = 'APROBADO'
      and p.fecha >= date_trunc('month', current_date)::date
  ), 0) as horas_mes,
  coalesce((
    select round(sum(c.galones), 2)
    from public.combustible_movimientos c
    where c.equipo_id = e.id
      and c.tipo = 'DESPACHO'
      and c.fecha >= date_trunc('month', current_date)::date
  ), 0) as galones_mes,
  coalesce((
    select round(sum(co.monto), 2)
    from public.costos_obra co
    where co.equipo_id = e.id
      and co.fecha >= date_trunc('month', current_date)::date
  ), 0) as costo_mes,
  coalesce((
    select round(sum(p.monto_facturable), 2)
    from public.partes_maquinaria p
    where p.equipo_id = e.id
      and p.estado = 'APROBADO'
      and p.es_facturable
      and p.fecha >= date_trunc('month', current_date)::date
  ), 0) as ingreso_mes,
  (
    select round(min(
      case when m.tipo_intervalo = 'DIAS'
        then m.proximo_servicio_fecha - current_date
        else m.proximo_servicio_lectura - e.lectura_actual
      end
    ), 2)
    from public.planes_mantenimiento m
    where m.equipo_id = e.id and m.activo and m.deleted_at is null
  ) as proximo_mantenimiento
from public.maquinaria e
left join public.projects p on p.id = e.obra_actual_id
where e.deleted_at is null;

grant select on public.vw_flota_resumen to authenticated;

create or replace view public.vw_equipo_costos as
select
  co.equipo_id,
  e.codigo_interno,
  e.nombre as equipo,
  date_trunc('month', co.fecha)::date as periodo,
  co.categoria,
  round(sum(co.monto), 2) as monto
from public.costos_obra co
join public.maquinaria e on e.id = co.equipo_id
where co.equipo_id is not null and co.deleted_at is null
group by co.equipo_id, e.codigo_interno, e.nombre, date_trunc('month', co.fecha), co.categoria;

grant select on public.vw_equipo_costos to authenticated;

-- ================================================================
-- 14. STORAGE DE MAQUINARIA
-- ================================================================
insert into storage.buckets (id, name, public)
values ('maquinaria', 'maquinaria', false)
on conflict (id) do update set public = false;

drop policy if exists maquinaria_storage_select on storage.objects;
create policy maquinaria_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'maquinaria'
    and public.puede_ver_maquinaria()
  );

drop policy if exists maquinaria_storage_insert on storage.objects;
create policy maquinaria_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'maquinaria'
    and (
      public.puede_gestionar_maquinaria()
      or public.tiene_permiso('parte_maquinaria.crear')
      or public.tiene_permiso('parte_maquinaria.editar')
    )
  );

drop policy if exists maquinaria_storage_update on storage.objects;
create policy maquinaria_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'maquinaria'
    and (
      public.puede_gestionar_maquinaria()
      or public.tiene_permiso('parte_maquinaria.crear')
      or public.tiene_permiso('parte_maquinaria.editar')
    )
  );

drop policy if exists maquinaria_storage_delete on storage.objects;
create policy maquinaria_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'maquinaria'
    and (
      public.puede_gestionar_maquinaria()
      or public.tiene_permiso('parte_maquinaria.editar')
    )
  );

commit;
