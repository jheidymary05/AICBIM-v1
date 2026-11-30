-- ============================================================================
-- AIC BIM · BLOQUE ÚNICO DESDE MAQUINARIA / LOGÍSTICA / PERSONAL HASTA EL FINAL
-- Pegar completo en Supabase → SQL Editor → Run
-- ============================================================================
-- Corrige: Could not find the table 'public.comprobantes' in the schema cache
-- Causa: finanzas_reportes.sql (que crea public.comprobantes) no estaba aplicado
--        y PostgREST tiene la caché vieja. Al terminar va el `notify pgrst`.
-- Incluye los pasos 10 a 14 (idempotentes: se pueden volver a ejecutar):
--   maquinaria_equipos → logistica_personal → finanzas_reportes →
--   complementos_parte10 → correcciones_documento (ÚLTIMO).
-- NO incluye portal_solo_publicaciones.sql (Fase 5).
-- ============================================================================


-- ============================================================================
-- PASO 10/14: maquinaria_equipos.sql
-- ============================================================================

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

-- ============================================================================
-- PASO 11/14: logistica_personal.sql
-- ============================================================================

-- ============================================================================
-- PARTE 7 · LOGÍSTICA Y PERSONAL
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. supabase/maquinaria_equipos.sql
--   6. este archivo
--   7. supabase/logistica_personal_verificacion.sql
--
-- Incluye proveedores, requerimientos con ítems, cotizaciones comparativas,
-- órdenes de compra/servicio, almacenes, kardex valorizado, herramientas,
-- trabajadores, tareo diario offline, EPP y alertas de personal.
-- ============================================================================

begin;

-- ================================================================
-- 1. EXTENSIONES DE TABLAS EXISTENTES
-- ================================================================
alter table public.proveedores
  add column if not exists rubro text,
  add column if not exists es_buen_contribuyente boolean not null default false,
  add column if not exists es_agente_retencion boolean not null default false,
  add column if not exists calificacion_puntualidad numeric(3,2) not null default 0
    check (calificacion_puntualidad >= 0 and calificacion_puntualidad <= 5),
  add column if not exists calificacion_calidad numeric(3,2) not null default 0
    check (calificacion_calidad >= 0 and calificacion_calidad <= 5),
  add column if not exists observacion text;

alter table public.trabajadores
  add column if not exists tipo text not null default 'PLANILLA',
  add column if not exists categoria text,
  add column if not exists tarifa_diaria numeric(14,4) not null default 0
    check (tarifa_diaria >= 0),
  add column if not exists tarifa_horaria numeric(14,4) not null default 0
    check (tarifa_horaria >= 0),
  add column if not exists sctr_vencimiento date;

alter table public.trabajadores drop constraint if exists trabajadores_tipo_check;
alter table public.trabajadores
  add constraint trabajadores_tipo_check
  check (tipo in ('PLANILLA', 'RECIBO_HONORARIOS', 'CONSTRUCCION_CIVIL'));

alter table public.trabajadores drop constraint if exists trabajadores_categoria_check;
alter table public.trabajadores
  add constraint trabajadores_categoria_check
  check (
    categoria is null or categoria in (
      'OPERARIO', 'OFICIAL', 'PEON', 'OPERADOR_MAQUINARIA',
      'CHOFER', 'INGENIERO', 'TECNICO', 'ADMINISTRATIVO', 'OTRO'
    )
  );

update public.trabajadores
set tarifa_horaria = costo_hora
where tarifa_horaria = 0 and costo_hora > 0;

update public.trabajadores
set tarifa_diaria = round(costo_hora * 8, 4)
where tarifa_diaria = 0 and costo_hora > 0;

alter table public.insumos
  add column if not exists stock_minimo numeric(14,4) not null default 0
    check (stock_minimo >= 0),
  add column if not exists punto_pedido numeric(14,4) not null default 0
    check (punto_pedido >= 0),
  add column if not exists categoria text;

alter table public.requerimientos
  add column if not exists justificacion text,
  add column if not exists monto_estimado numeric(14,2) not null default 0
    check (monto_estimado >= 0);

alter table public.epp_entregas
  add column if not exists firma_path text,
  add column if not exists fecha_reposicion date,
  add column if not exists insumo_id uuid references public.insumos(id) on delete set null,
  add column if not exists costo numeric(14,2) not null default 0 check (costo >= 0);

alter table public.costos_obra
  add column if not exists partida_id uuid references public.presupuesto_partidas(id) on delete set null;

alter table public.parametros
  add column if not exists factor_hora_extra numeric(6,4) not null default 1.2500
    check (factor_hora_extra >= 1 and factor_hora_extra <= 3),
  add column if not exists min_cotizaciones integer not null default 3
    check (min_cotizaciones >= 1 and min_cotizaciones <= 10),
  add column if not exists limite_cotizaciones_monto numeric(14,2) not null default 0
    check (limite_cotizaciones_monto >= 0);

-- ================================================================
-- 2. PROVEEDORES: CONTACTOS Y CUENTAS
-- ================================================================
create table if not exists public.proveedor_contactos (
  id uuid primary key default gen_random_uuid(),
  proveedor_id uuid not null references public.proveedores(id) on delete cascade,
  nombre text not null,
  cargo text,
  telefono text,
  email text,
  principal boolean not null default false,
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

create index if not exists proveedor_contactos_proveedor_idx
  on public.proveedor_contactos (proveedor_id)
  where deleted_at is null;

create table if not exists public.proveedor_cuentas (
  id uuid primary key default gen_random_uuid(),
  proveedor_id uuid not null references public.proveedores(id) on delete cascade,
  banco text not null,
  moneda char(3) not null default 'PEN',
  numero_cuenta text not null,
  cci text,
  principal boolean not null default false,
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

create index if not exists proveedor_cuentas_proveedor_idx
  on public.proveedor_cuentas (proveedor_id)
  where deleted_at is null;

-- ================================================================
-- 3. TRABAJADORES: CERTIFICACIONES
-- ================================================================
create table if not exists public.trabajador_certificaciones (
  id uuid primary key default gen_random_uuid(),
  trabajador_id uuid not null references public.trabajadores(id) on delete cascade,
  tipo text not null default 'OTRO'
    check (tipo in ('TRABAJO_ALTURA', 'OPERADOR_CERTIFICADO', 'SOLDADOR', 'PRIMEROS_AUXILIOS', 'OTRO')),
  nombre text not null,
  entidad_emisora text,
  fecha_emision date,
  fecha_vencimiento date,
  archivo_path text,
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

create index if not exists trabajador_certificaciones_trabajador_idx
  on public.trabajador_certificaciones (trabajador_id, fecha_vencimiento)
  where deleted_at is null;

-- ================================================================
-- 4. REQUERIMIENTOS: ÍTEMS
-- ================================================================
create table if not exists public.requerimiento_items (
  id uuid primary key default gen_random_uuid(),
  requerimiento_id uuid not null references public.requerimientos(id) on delete cascade,
  insumo_id uuid references public.insumos(id) on delete set null,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14,4) not null check (cantidad > 0),
  precio_estimado numeric(14,4) not null default 0 check (precio_estimado >= 0),
  fecha_requerida date,
  centro_costo_id bigint references public.projects(id) on delete set null,
  orden integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists requerimiento_items_req_idx
  on public.requerimiento_items (requerimiento_id)
  where deleted_at is null;

create or replace function public.preparar_requerimiento_item()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.centro_costo_id is null then
    select obra_id into new.centro_costo_id
    from public.requerimientos
    where id = new.requerimiento_id;
  end if;
  return new;
end;
$$;

drop trigger if exists preparar_requerimiento_item on public.requerimiento_items;
create trigger preparar_requerimiento_item
  before insert or update on public.requerimiento_items
  for each row execute function public.preparar_requerimiento_item();

-- ================================================================
-- 5. COTIZACIONES DE PROVEEDORES
-- ================================================================
create table if not exists public.cotizaciones_proveedor (
  id uuid primary key default gen_random_uuid(),
  numero text unique,
  requerimiento_id uuid not null references public.requerimientos(id) on delete cascade,
  proveedor_id uuid not null references public.proveedores(id) on delete restrict,
  fecha date not null default current_date,
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  plazo_dias integer not null default 0 check (plazo_dias >= 0),
  validez_dias integer not null default 15 check (validez_dias >= 0),
  archivo_path text,
  estado text not null default 'RECIBIDA'
    check (estado in ('RECIBIDA', 'SELECCIONADA', 'DESCARTADA')),
  observacion text,
  centro_costo_id bigint references public.projects(id) on delete set null,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists cotizaciones_proveedor_req_idx
  on public.cotizaciones_proveedor (requerimiento_id, total)
  where deleted_at is null;

create table if not exists public.cotizacion_proveedor_items (
  id uuid primary key default gen_random_uuid(),
  cotizacion_id uuid not null references public.cotizaciones_proveedor(id) on delete cascade,
  requerimiento_item_id uuid references public.requerimiento_items(id) on delete set null,
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14,4) not null check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  subtotal numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  orden integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists cotizacion_proveedor_items_cot_idx
  on public.cotizacion_proveedor_items (cotizacion_id)
  where deleted_at is null;

create or replace function public.preparar_cotizacion_proveedor()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or btrim(new.numero) = '' then
    new.numero := 'COT-' || to_char(now(), 'YYYYMMDDHH24MISS') || '-' ||
      upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 4));
  end if;
  if new.centro_costo_id is null then
    select obra_id into new.centro_costo_id
    from public.requerimientos
    where id = new.requerimiento_id;
  end if;
  return new;
end;
$$;

drop trigger if exists preparar_cotizacion_proveedor on public.cotizaciones_proveedor;
create trigger preparar_cotizacion_proveedor
  before insert or update on public.cotizaciones_proveedor
  for each row execute function public.preparar_cotizacion_proveedor();

-- ================================================================
-- 6. ÓRDENES DE COMPRA Y SERVICIO
-- ================================================================
create table if not exists public.ordenes_compra (
  id uuid primary key default gen_random_uuid(),
  numero text unique,
  requerimiento_id uuid references public.requerimientos(id) on delete set null,
  cotizacion_id uuid references public.cotizaciones_proveedor(id) on delete set null,
  proveedor_id uuid not null references public.proveedores(id) on delete restrict,
  tipo text not null default 'COMPRA' check (tipo in ('COMPRA', 'SERVICIO')),
  fecha_emision date not null default current_date,
  fecha_entrega date,
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  estado text not null default 'EMITIDA'
    check (estado in ('EMITIDA', 'RECIBIDA_PARCIAL', 'RECIBIDA', 'ANULADA')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_por uuid references public.staff_profiles(id) on delete set null,
  aprobado_en timestamptz,
  observacion text,
  centro_costo_id bigint references public.projects(id) on delete set null,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists ordenes_compra_estado_idx
  on public.ordenes_compra (estado, fecha_emision desc);

create index if not exists ordenes_compra_req_idx
  on public.ordenes_compra (requerimiento_id);

create table if not exists public.orden_compra_items (
  id uuid primary key default gen_random_uuid(),
  orden_id uuid not null references public.ordenes_compra(id) on delete cascade,
  requerimiento_item_id uuid references public.requerimiento_items(id) on delete set null,
  insumo_id uuid references public.insumos(id) on delete set null,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14,4) not null check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  cantidad_recibida numeric(14,4) not null default 0
    check (cantidad_recibida >= 0 and cantidad_recibida <= cantidad),
  subtotal numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  centro_costo_id bigint references public.projects(id) on delete set null,
  orden integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

create index if not exists orden_compra_items_orden_idx
  on public.orden_compra_items (orden_id)
  where deleted_at is null;

create or replace function public.preparar_orden_compra()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or btrim(new.numero) = '' then
    perform pg_advisory_xact_lock(hashtext('orden_compra'));
    select 'OC-' || lpad((coalesce(max(
      case when numero ~ '-[0-9]+$' then substring(numero from '([0-9]+)$')::integer end
    ), 0) + 1)::text, 5, '0')
    into new.numero
    from public.ordenes_compra
    where numero like 'OC-%';
  end if;

  if new.centro_costo_id is null and new.requerimiento_id is not null then
    select obra_id into new.centro_costo_id
    from public.requerimientos
    where id = new.requerimiento_id;
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_orden_compra on public.ordenes_compra;
create trigger preparar_orden_compra
  before insert or update on public.ordenes_compra
  for each row execute function public.preparar_orden_compra();

create or replace function public.preparar_orden_compra_item()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.centro_costo_id is null then
    select centro_costo_id into new.centro_costo_id
    from public.ordenes_compra
    where id = new.orden_id;
  end if;
  return new;
end;
$$;

drop trigger if exists preparar_orden_compra_item on public.orden_compra_items;
create trigger preparar_orden_compra_item
  before insert or update on public.orden_compra_items
  for each row execute function public.preparar_orden_compra_item();

-- ================================================================
-- 7. ALMACENES, STOCK, MOVIMIENTOS Y KARDEX
-- ================================================================
create table if not exists public.almacenes (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  nombre text not null,
  tipo text not null default 'OBRA' check (tipo in ('CENTRAL', 'OBRA')),
  obra_id bigint references public.projects(id) on delete cascade,
  centro_costo_id bigint generated always as (obra_id) stored,
  direccion text,
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check ((tipo = 'CENTRAL' and obra_id is null) or (tipo = 'OBRA' and obra_id is not null))
);

create index if not exists almacenes_obra_idx
  on public.almacenes (obra_id)
  where deleted_at is null;

insert into public.almacenes (codigo, nombre, tipo)
values ('ALM-CENTRAL', 'Almacén central', 'CENTRAL')
on conflict (codigo) do nothing;

create or replace function public.crear_almacen_obra()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.almacenes (codigo, nombre, tipo, obra_id)
  values (
    'ALM-' || coalesce(new.project_code, new.id::text),
    'Almacén ' || coalesce(new.title, 'obra ' || new.id::text),
    'OBRA',
    new.id
  )
  on conflict (codigo) do nothing;
  return new;
end;
$$;

drop trigger if exists crear_almacen_obra on public.projects;
create trigger crear_almacen_obra
  after insert on public.projects
  for each row execute function public.crear_almacen_obra();

insert into public.almacenes (codigo, nombre, tipo, obra_id)
select
  'ALM-' || coalesce(p.project_code, p.id::text),
  'Almacén ' || coalesce(p.title, 'obra ' || p.id::text),
  'OBRA',
  p.id
from public.projects p
where not exists (
  select 1 from public.almacenes a
  where a.obra_id = p.id and a.tipo = 'OBRA' and a.deleted_at is null
)
on conflict (codigo) do nothing;

create table if not exists public.almacen_stock (
  id uuid primary key default gen_random_uuid(),
  almacen_id uuid not null references public.almacenes(id) on delete cascade,
  insumo_id uuid not null references public.insumos(id) on delete cascade,
  cantidad numeric(14,4) not null default 0 check (cantidad >= 0),
  costo_promedio numeric(14,4) not null default 0 check (costo_promedio >= 0),
  valor_total numeric(14,2) generated always as (round(cantidad * costo_promedio, 2)) stored,
  updated_at timestamptz not null default now(),
  unique (almacen_id, insumo_id)
);

create index if not exists almacen_stock_insumo_idx
  on public.almacen_stock (insumo_id);

create table if not exists public.movimientos_almacen (
  id uuid primary key default gen_random_uuid(),
  tipo text not null
    check (tipo in ('INGRESO', 'SALIDA', 'TRANSFERENCIA', 'AJUSTE', 'DEVOLUCION')),
  fecha date not null default current_date,
  almacen_origen_id uuid references public.almacenes(id) on delete restrict,
  almacen_destino_id uuid references public.almacenes(id) on delete restrict,
  insumo_id uuid not null references public.insumos(id) on delete restrict,
  cantidad numeric(14,4) not null check (cantidad > 0),
  costo_unitario numeric(14,4) not null default 0 check (costo_unitario >= 0),
  costo_total numeric(14,2) not null default 0 check (costo_total >= 0),
  centro_costo_id bigint references public.projects(id) on delete set null,
  obra_id bigint references public.projects(id) on delete set null,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  orden_trabajo_id uuid references public.ordenes_trabajo(id) on delete set null,
  orden_compra_id uuid references public.ordenes_compra(id) on delete set null,
  requerimiento_id uuid references public.requerimientos(id) on delete set null,
  documento_tipo text,
  documento_id text,
  guia text,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (
    (tipo in ('INGRESO', 'DEVOLUCION') and almacen_destino_id is not null)
    or (tipo = 'SALIDA' and almacen_origen_id is not null)
    or (tipo = 'TRANSFERENCIA' and almacen_origen_id is not null and almacen_destino_id is not null)
    or (tipo = 'AJUSTE' and (almacen_origen_id is not null or almacen_destino_id is not null))
  )
);

create index if not exists movimientos_almacen_fecha_idx
  on public.movimientos_almacen (fecha desc);

create index if not exists movimientos_almacen_insumo_idx
  on public.movimientos_almacen (insumo_id, fecha desc);

create index if not exists movimientos_almacen_obra_idx
  on public.movimientos_almacen (obra_id, fecha desc);

create table if not exists public.kardex_movimientos (
  id uuid primary key default gen_random_uuid(),
  movimiento_id uuid not null references public.movimientos_almacen(id) on delete cascade,
  almacen_id uuid not null references public.almacenes(id) on delete cascade,
  insumo_id uuid not null references public.insumos(id) on delete cascade,
  fecha date not null,
  tipo text not null,
  cantidad numeric(14,4) not null,
  costo_unitario numeric(14,4) not null default 0,
  costo_total numeric(14,2) not null default 0,
  saldo_cantidad numeric(14,4) not null default 0,
  saldo_costo_promedio numeric(14,4) not null default 0,
  saldo_valor numeric(14,2) not null default 0,
  centro_costo_id bigint references public.projects(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists kardex_almacen_insumo_idx
  on public.kardex_movimientos (almacen_id, insumo_id, fecha, created_at);

-- Agrega el vínculo de repuestos de mantenimiento con el almacén.
alter table public.orden_trabajo_repuestos
  add column if not exists insumo_id uuid references public.insumos(id) on delete set null,
  add column if not exists movimiento_id uuid references public.movimientos_almacen(id) on delete set null;

create unique index if not exists orden_repuestos_movimiento_uidx
  on public.orden_trabajo_repuestos (movimiento_id)
  where movimiento_id is not null;

-- ================================================================
-- 8. HERRAMIENTAS Y EQUIPOS MENORES
-- ================================================================
create table if not exists public.herramientas (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  nombre text not null,
  insumo_id uuid references public.insumos(id) on delete set null,
  marca text,
  modelo text,
  serie text,
  costo numeric(14,2) not null default 0 check (costo >= 0),
  estado text not null default 'DISPONIBLE'
    check (estado in ('DISPONIBLE', 'PRESTADA', 'MANTENIMIENTO', 'BAJA')),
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

create table if not exists public.herramienta_entregas (
  id uuid primary key default gen_random_uuid(),
  herramienta_id uuid not null references public.herramientas(id) on delete restrict,
  trabajador_id uuid not null references public.trabajadores(id) on delete restrict,
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha_entrega date not null default current_date,
  fecha_devolucion date,
  estado text not null default 'PRESTADA' check (estado in ('PRESTADA', 'DEVUELTA', 'PERDIDA')),
  cargo_path text,
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (fecha_devolucion is null or fecha_devolucion >= fecha_entrega)
);

create index if not exists herramienta_entregas_herramienta_idx
  on public.herramienta_entregas (herramienta_id, estado)
  where deleted_at is null;

create or replace function public.aplicar_entrega_herramienta()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    update public.herramientas
    set estado = 'DISPONIBLE'
    where id = old.herramienta_id and estado = 'PRESTADA';
    return old;
  end if;

  if new.estado = 'PRESTADA' then
    update public.herramientas
    set estado = 'PRESTADA'
    where id = new.herramienta_id;
  elsif new.estado = 'DEVUELTA' then
    update public.herramientas
    set estado = 'DISPONIBLE'
    where id = new.herramienta_id;
  elsif new.estado = 'PERDIDA' then
    update public.herramientas
    set estado = 'BAJA'
    where id = new.herramienta_id;
  end if;
  return new;
end;
$$;

drop trigger if exists aplicar_entrega_herramienta on public.herramienta_entregas;
create trigger aplicar_entrega_herramienta
  after insert or update or delete on public.herramienta_entregas
  for each row execute function public.aplicar_entrega_herramienta();

-- ================================================================
-- 9. TAREO DIARIO
-- ================================================================
create table if not exists public.tareos (
  id uuid primary key default gen_random_uuid(),
  numero integer,
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'APROBADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_por uuid references public.staff_profiles(id) on delete set null,
  aprobado_en timestamptz,
  costo_total numeric(14,2) not null default 0 check (costo_total >= 0),
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (obra_id, fecha)
);

create index if not exists tareos_obra_fecha_idx
  on public.tareos (obra_id, fecha desc);

create table if not exists public.tareo_detalle (
  id uuid primary key default gen_random_uuid(),
  tareo_id uuid not null references public.tareos(id) on delete cascade,
  trabajador_id uuid not null references public.trabajadores(id) on delete restrict,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  horas_normales numeric(8,2) not null default 0 check (horas_normales >= 0),
  horas_extra numeric(8,2) not null default 0 check (horas_extra >= 0),
  costo_hora numeric(14,4) not null default 0 check (costo_hora >= 0),
  costo_total numeric(14,2) not null default 0 check (costo_total >= 0),
  centro_costo_id bigint references public.projects(id) on delete set null,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  unique (tareo_id, trabajador_id, partida_id)
);

create index if not exists tareo_detalle_tareo_idx
  on public.tareo_detalle (tareo_id)
  where deleted_at is null;

create or replace function public.preparar_tareo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null then
    perform pg_advisory_xact_lock(hashtext('tareo:' || new.obra_id::text));
    select coalesce(max(numero), 0) + 1 into new.numero
    from public.tareos
    where obra_id = new.obra_id;
  end if;
  return new;
end;
$$;

drop trigger if exists preparar_tareo on public.tareos;
create trigger preparar_tareo
  before insert on public.tareos
  for each row execute function public.preparar_tareo();

create or replace function public.preparar_tareo_detalle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_factor numeric(6,4) := 1.2500;
  v_costo_hora numeric(14,4);
begin
  if new.centro_costo_id is null then
    select obra_id into new.centro_costo_id
    from public.tareos
    where id = new.tareo_id;
  end if;

  if new.costo_hora = 0 then
    select coalesce(nullif(tarifa_horaria, 0), nullif(costo_hora, 0), nullif(tarifa_diaria, 0) / 8, 0)
    into v_costo_hora
    from public.trabajadores
    where id = new.trabajador_id;
    new.costo_hora := coalesce(v_costo_hora, 0);
  end if;

  select factor_hora_extra into v_factor
  from public.parametros
  where id = 1;
  v_factor := coalesce(v_factor, 1.2500);

  new.costo_total := round(
    (coalesce(new.horas_normales, 0) + coalesce(new.horas_extra, 0) * v_factor)
    * coalesce(new.costo_hora, 0),
    2
  );
  return new;
end;
$$;

drop trigger if exists preparar_tareo_detalle on public.tareo_detalle;
create trigger preparar_tareo_detalle
  before insert or update on public.tareo_detalle
  for each row execute function public.preparar_tareo_detalle();

create or replace function public.recalcular_tareo(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.tareos t
  set costo_total = coalesce((
    select sum(d.costo_total)
    from public.tareo_detalle d
    where d.tareo_id = p_id and d.deleted_at is null
  ), 0)
  where t.id = p_id;
end;
$$;

create or replace function public.recalcular_tareo_desde_detalle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tareo_id uuid;
begin
  v_tareo_id := case when tg_op = 'DELETE' then old.tareo_id else new.tareo_id end;
  perform public.recalcular_tareo(v_tareo_id);
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists recalcular_tareo_detalle on public.tareo_detalle;
create trigger recalcular_tareo_detalle
  after insert or update or delete on public.tareo_detalle
  for each row execute function public.recalcular_tareo_desde_detalle();

create or replace function public.aplicar_tareo_aprobado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.estado = 'APROBADO' and old.estado is distinct from 'APROBADO' then
    insert into public.costos_obra (
      obra_id, origen, origen_id, fecha, categoria, descripcion, monto, created_by
    )
    values (
      new.obra_id,
      'TAREO',
      new.id::text,
      new.fecha,
      'MANO_OBRA',
      'Tareo N° ' || coalesce(new.numero::text, ''),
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
      'tareo.aprobado',
      'tareo',
      new.id::text,
      new.obra_id,
      jsonb_build_object(
        'tareo_id', new.id,
        'numero', new.numero,
        'fecha', new.fecha,
        'costo_total', new.costo_total
      ),
      auth.uid()
    );
  elsif new.estado = 'ANULADO' then
    delete from public.costos_obra
    where origen = 'TAREO' and origen_id = new.id::text;
  end if;
  return new;
end;
$$;

drop trigger if exists aplicar_tareo_aprobado on public.tareos;
create trigger aplicar_tareo_aprobado
  after update of estado on public.tareos
  for each row execute function public.aplicar_tareo_aprobado();

-- ================================================================
-- 10. MOTOR DE STOCK, KARDEX Y COSTOS
-- ================================================================
create or replace function public.preparar_movimiento_almacen()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra bigint;
begin
  if new.centro_costo_id is null then
    if new.partida_id is not null then
      select p.obra_id into v_obra
      from public.presupuesto_partidas pp
      join public.presupuestos p on p.id = pp.presupuesto_id
      where pp.id = new.partida_id;
      new.centro_costo_id := v_obra;
    elsif new.obra_id is not null then
      new.centro_costo_id := new.obra_id;
    elsif new.orden_trabajo_id is not null then
      select obra_id into v_obra
      from public.ordenes_trabajo
      where id = new.orden_trabajo_id;
      new.centro_costo_id := v_obra;
    elsif new.orden_compra_id is not null then
      select centro_costo_id into v_obra
      from public.ordenes_compra
      where id = new.orden_compra_id;
      new.centro_costo_id := v_obra;
    elsif new.almacen_destino_id is not null then
      select obra_id into v_obra
      from public.almacenes
      where id = new.almacen_destino_id;
      new.centro_costo_id := v_obra;
    elsif new.almacen_origen_id is not null then
      select obra_id into v_obra
      from public.almacenes
      where id = new.almacen_origen_id;
      new.centro_costo_id := v_obra;
    end if;
  end if;

  if new.obra_id is null then
    new.obra_id := new.centro_costo_id;
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_movimiento_almacen on public.movimientos_almacen;
create trigger preparar_movimiento_almacen
  before insert or update on public.movimientos_almacen
  for each row execute function public.preparar_movimiento_almacen();

create or replace function public.aplicar_movimiento_almacen()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_stock record;
  v_cantidad numeric(14,4);
  v_costo numeric(14,4);
  v_total numeric(14,2);
  v_nueva_cantidad numeric(14,4);
  v_nuevo_promedio numeric(14,4);
  v_factor_extra numeric(6,4) := 1.2500;
begin
  if new.tipo in ('INGRESO', 'DEVOLUCION') then
    if new.almacen_destino_id is null then
      raise exception 'El ingreso requiere almacén destino.';
    end if;

    select * into v_stock
    from public.almacen_stock
    where almacen_id = new.almacen_destino_id and insumo_id = new.insumo_id
    for update;

    if not found then
      insert into public.almacen_stock (almacen_id, insumo_id, cantidad, costo_promedio)
      values (new.almacen_destino_id, new.insumo_id, 0, 0)
      returning * into v_stock;
    end if;

    v_costo := coalesce(nullif(new.costo_unitario, 0), (
      select costo_base from public.insumos where id = new.insumo_id
    ), 0);
    v_nueva_cantidad := v_stock.cantidad + new.cantidad;
    v_nuevo_promedio := case
      when v_nueva_cantidad > 0 then round(
        (v_stock.cantidad * v_stock.costo_promedio + new.cantidad * v_costo) / v_nueva_cantidad,
        4
      )
      else v_costo
    end;
    v_total := round(new.cantidad * v_costo, 2);

    update public.almacen_stock
    set cantidad = v_nueva_cantidad,
        costo_promedio = v_nuevo_promedio,
        updated_at = now()
    where id = v_stock.id;

    insert into public.kardex_movimientos (
      movimiento_id, almacen_id, insumo_id, fecha, tipo, cantidad,
      costo_unitario, costo_total, saldo_cantidad, saldo_costo_promedio,
      saldo_valor, centro_costo_id
    )
    values (
      new.id, new.almacen_destino_id, new.insumo_id, new.fecha, new.tipo, new.cantidad,
      v_costo, v_total, v_nueva_cantidad, v_nuevo_promedio,
      round(v_nueva_cantidad * v_nuevo_promedio, 2), new.centro_costo_id
    );

    update public.movimientos_almacen
    set costo_unitario = v_costo, costo_total = v_total
    where id = new.id;

  elsif new.tipo = 'SALIDA' then
    if new.almacen_origen_id is null then
      raise exception 'La salida requiere almacén origen.';
    end if;

    select * into v_stock
    from public.almacen_stock
    where almacen_id = new.almacen_origen_id and insumo_id = new.insumo_id
    for update;

    if not found or v_stock.cantidad < new.cantidad then
      raise exception 'Stock insuficiente para el insumo seleccionado.';
    end if;

    v_costo := v_stock.costo_promedio;
    v_total := round(new.cantidad * v_costo, 2);
    v_nueva_cantidad := v_stock.cantidad - new.cantidad;

    update public.almacen_stock
    set cantidad = v_nueva_cantidad,
        updated_at = now()
    where id = v_stock.id;

    insert into public.kardex_movimientos (
      movimiento_id, almacen_id, insumo_id, fecha, tipo, cantidad,
      costo_unitario, costo_total, saldo_cantidad, saldo_costo_promedio,
      saldo_valor, centro_costo_id
    )
    values (
      new.id, new.almacen_origen_id, new.insumo_id, new.fecha, new.tipo, -new.cantidad,
      v_costo, v_total, v_nueva_cantidad, v_costo,
      round(v_nueva_cantidad * v_costo, 2), new.centro_costo_id
    );

    update public.movimientos_almacen
    set costo_unitario = v_costo, costo_total = v_total
    where id = new.id;

    if new.orden_trabajo_id is not null then
      insert into public.orden_trabajo_repuestos (
        orden_id, insumo_id, movimiento_id, descripcion, cantidad, precio_unitario, created_by
      )
      values (
        new.orden_trabajo_id, new.insumo_id, new.id,
        coalesce((select nombre from public.insumos where id = new.insumo_id), 'Repuesto de almacén'),
        new.cantidad, v_costo, auth.uid()
      )
      on conflict (movimiento_id) do update
      set cantidad = excluded.cantidad,
          precio_unitario = excluded.precio_unitario,
          updated_at = now();
    end if;

    if new.centro_costo_id is not null and v_total > 0 and new.orden_trabajo_id is null then
      insert into public.costos_obra (
        obra_id, partida_id, origen, origen_id, fecha, categoria,
        descripcion, monto, created_by
      )
      values (
        new.centro_costo_id, new.partida_id, 'ALMACEN', new.id::text, new.fecha, 'MATERIAL',
        coalesce((select nombre from public.insumos where id = new.insumo_id), 'Salida de almacén'),
        v_total, auth.uid()
      )
      on conflict (origen, origen_id) do update
      set monto = excluded.monto,
          fecha = excluded.fecha,
          partida_id = excluded.partida_id,
          updated_at = now();
    end if;

  elsif new.tipo = 'TRANSFERENCIA' then
    if new.almacen_origen_id is null or new.almacen_destino_id is null then
      raise exception 'La transferencia requiere almacén origen y destino.';
    end if;
    if new.almacen_origen_id = new.almacen_destino_id then
      raise exception 'El almacén origen y destino deben ser distintos.';
    end if;

    select * into v_stock
    from public.almacen_stock
    where almacen_id = new.almacen_origen_id and insumo_id = new.insumo_id
    for update;

    if not found or v_stock.cantidad < new.cantidad then
      raise exception 'Stock insuficiente para la transferencia.';
    end if;

    v_costo := v_stock.costo_promedio;
    v_total := round(new.cantidad * v_costo, 2);
    v_nueva_cantidad := v_stock.cantidad - new.cantidad;

    update public.almacen_stock
    set cantidad = v_nueva_cantidad, updated_at = now()
    where id = v_stock.id;

    insert into public.kardex_movimientos (
      movimiento_id, almacen_id, insumo_id, fecha, tipo, cantidad,
      costo_unitario, costo_total, saldo_cantidad, saldo_costo_promedio,
      saldo_valor, centro_costo_id
    )
    values (
      new.id, new.almacen_origen_id, new.insumo_id, new.fecha, 'TRANSFERENCIA', -new.cantidad,
      v_costo, v_total, v_nueva_cantidad, v_costo,
      round(v_nueva_cantidad * v_costo, 2), new.centro_costo_id
    );

    select * into v_stock
    from public.almacen_stock
    where almacen_id = new.almacen_destino_id and insumo_id = new.insumo_id
    for update;

    if not found then
      insert into public.almacen_stock (almacen_id, insumo_id, cantidad, costo_promedio)
      values (new.almacen_destino_id, new.insumo_id, 0, 0)
      returning * into v_stock;
    end if;

    v_nueva_cantidad := v_stock.cantidad + new.cantidad;
    v_nuevo_promedio := case
      when v_nueva_cantidad > 0 then round(
        (v_stock.cantidad * v_stock.costo_promedio + new.cantidad * v_costo) / v_nueva_cantidad,
        4
      )
      else v_costo
    end;

    update public.almacen_stock
    set cantidad = v_nueva_cantidad,
        costo_promedio = v_nuevo_promedio,
        updated_at = now()
    where id = v_stock.id;

    insert into public.kardex_movimientos (
      movimiento_id, almacen_id, insumo_id, fecha, tipo, cantidad,
      costo_unitario, costo_total, saldo_cantidad, saldo_costo_promedio,
      saldo_valor, centro_costo_id
    )
    values (
      new.id, new.almacen_destino_id, new.insumo_id, new.fecha, 'TRANSFERENCIA', new.cantidad,
      v_costo, v_total, v_nueva_cantidad, v_nuevo_promedio,
      round(v_nueva_cantidad * v_nuevo_promedio, 2), new.centro_costo_id
    );

    update public.movimientos_almacen
    set costo_unitario = v_costo, costo_total = v_total
    where id = new.id;

  elsif new.tipo = 'AJUSTE' then
    if new.almacen_destino_id is not null then
      new.tipo := 'INGRESO';
      return public.aplicar_movimiento_almacen();
    elsif new.almacen_origen_id is not null then
      new.tipo := 'SALIDA';
      return public.aplicar_movimiento_almacen();
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists aplicar_movimiento_almacen on public.movimientos_almacen;
create trigger aplicar_movimiento_almacen
  after insert on public.movimientos_almacen
  for each row execute function public.aplicar_movimiento_almacen();

-- ================================================================
-- 11. HELPERS DE PERMISOS
-- ================================================================
create or replace function public.puede_gestionar_catalogo_obras()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('presupuesto.editar')
      or public.tiene_permiso('personal.editar')
      or public.tiene_permiso('maquinaria.editar')
      or public.tiene_permiso('logistica.editar');
$$;

create or replace function public.puede_ver_logistica()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_staff()
      and (
        public.es_gerente()
        or public.tiene_permiso('logistica.leer')
        or public.tiene_permiso('personal.leer')
        or public.tiene_permiso('maquinaria.leer')
        or public.tiene_permiso('finanzas.leer')
        or public.tiene_permiso('ejecucion.leer')
      );
$$;

create or replace function public.puede_gestionar_logistica()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('logistica.crear')
      or public.tiene_permiso('logistica.editar')
      or public.tiene_permiso('logistica.aprobar');
$$;

create or replace function public.puede_editar_tareo(p_obra_id bigint)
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
          public.tiene_permiso('tareo.crear')
          or public.tiene_permiso('tareo.editar')
        )
      );
$$;

create or replace function public.puede_gestionar_personal()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('personal.crear')
      or public.tiene_permiso('personal.editar');
$$;

revoke execute on function public.puede_gestionar_catalogo_obras() from public, anon;
revoke execute on function public.puede_ver_logistica() from public, anon;
revoke execute on function public.puede_gestionar_logistica() from public, anon;
revoke execute on function public.puede_editar_tareo(bigint) from public, anon;
revoke execute on function public.puede_gestionar_personal() from public, anon;
grant execute on function public.puede_gestionar_catalogo_obras() to authenticated;
grant execute on function public.puede_ver_logistica() to authenticated;
grant execute on function public.puede_gestionar_logistica() to authenticated;
grant execute on function public.puede_editar_tareo(bigint) to authenticated;
grant execute on function public.puede_gestionar_personal() to authenticated;

-- ================================================================
-- 12. RPCs DE FLUJO
-- ================================================================
create or replace function public.enviar_requerimiento_aprobacion(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_req record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_req
  from public.requerimientos
  where id = p_id
  for update;

  if not found then
    raise exception 'El requerimiento no existe.';
  end if;
  if not public.puede_crear_requerimiento(v_req.obra_id) then
    raise exception 'No autorizado para enviar este requerimiento.';
  end if;
  if v_req.estado not in ('BORRADOR', 'EN_REVISION') then
    raise exception 'El requerimiento ya fue aprobado o anulado.';
  end if;

  if v_req.aprobacion_id is not null then
    select estado into v_existente from public.aprobaciones where id = v_req.aprobacion_id;
  end if;
  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para este requerimiento.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'requerimiento',
    p_id::text,
    'Requerimiento ' || coalesce(v_req.codigo, 'sin código'),
    v_req.obra_id
  );

  update public.requerimientos
  set aprobacion_id = v_aprobacion_id,
      estado = 'EN_REVISION'
  where id = p_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

create or replace function public.enviar_orden_compra_aprobacion(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_oc record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_oc from public.ordenes_compra where id = p_id for update;
  if not found then raise exception 'La orden de compra no existe.'; end if;
  if not public.puede_gestionar_logistica() then
    raise exception 'No autorizado para enviar esta orden.';
  end if;
  if v_oc.estado = 'ANULADA' then
    raise exception 'La orden está anulada.';
  end if;

  if v_oc.aprobacion_id is not null then
    select estado into v_existente from public.aprobaciones where id = v_oc.aprobacion_id;
  end if;
  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para esta orden.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'orden_compra',
    p_id::text,
    'Orden ' || coalesce(v_oc.numero, 'sin número'),
    v_oc.centro_costo_id
  );

  update public.ordenes_compra
  set aprobacion_id = v_aprobacion_id
  where id = p_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

create or replace function public.enviar_tareo_aprobacion(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tareo record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_tareo from public.tareos where id = p_id for update;
  if not found then raise exception 'El tareo no existe.'; end if;
  if not public.puede_editar_tareo(v_tareo.obra_id) then
    raise exception 'No autorizado para enviar este tareo.';
  end if;
  if v_tareo.estado not in ('BORRADOR', 'EN_REVISION') then
    raise exception 'El tareo ya fue aprobado o anulado.';
  end if;

  if v_tareo.aprobacion_id is not null then
    select estado into v_existente from public.aprobaciones where id = v_tareo.aprobacion_id;
  end if;
  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para este tareo.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'tareo',
    p_id::text,
    'Tareo ' || coalesce(v_tareo.numero::text, 'sin número'),
    v_tareo.obra_id
  );

  update public.tareos
  set aprobacion_id = v_aprobacion_id,
      estado = 'EN_REVISION'
  where id = p_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

create or replace function public.crear_orden_compra(
  p_requerimiento_id uuid,
  p_cotizacion_id uuid,
  p_tipo text default 'COMPRA',
  p_fecha_entrega date default null,
  p_observacion text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_req record;
  v_cot record;
  v_oc_id uuid;
  v_subtotal numeric(14,2) := 0;
  v_igv numeric(14,2) := 0;
  v_total numeric(14,2) := 0;
  v_igv_tasa numeric(6,4) := 0.1800;
  v_limite numeric(14,2) := 0;
  v_min_cot integer := 3;
  v_count integer := 0;
  v_aprobacion_id uuid;
  v_item record;
begin
  if not public.puede_gestionar_logistica() then
    raise exception 'No autorizado para generar órdenes de compra.';
  end if;

  select * into v_req
  from public.requerimientos
  where id = p_requerimiento_id
  for update;

  if not found then raise exception 'El requerimiento no existe.'; end if;
  if v_req.estado <> 'APROBADO' then
    raise exception 'El requerimiento debe estar aprobado para generar la orden.';
  end if;

  select * into v_cot
  from public.cotizaciones_proveedor
  where id = p_cotizacion_id
    and requerimiento_id = p_requerimiento_id
    and deleted_at is null;

  if not found then
    raise exception 'La cotización no pertenece al requerimiento.';
  end if;

  select coalesce(igv_tasa, 0.1800), coalesce(limite_cotizaciones_monto, 0), coalesce(min_cotizaciones, 3)
  into v_igv_tasa, v_limite, v_min_cot
  from public.parametros
  where id = 1;

  select count(*) into v_count
  from public.cotizaciones_proveedor
  where requerimiento_id = p_requerimiento_id
    and deleted_at is null;

  if v_cot.total > v_limite and v_count < v_min_cot then
    raise exception 'Se requieren al menos % cotizaciones para este monto.', v_min_cot;
  end if;

  v_subtotal := coalesce(v_cot.subtotal, v_cot.total / (1 + v_igv_tasa));
  v_igv := coalesce(v_cot.igv, round(v_subtotal * v_igv_tasa, 2));
  v_total := coalesce(v_cot.total, round(v_subtotal + v_igv, 2));

  insert into public.ordenes_compra (
    requerimiento_id, cotizacion_id, proveedor_id, tipo, fecha_entrega,
    moneda, subtotal, igv, total, estado, observacion, centro_costo_id, created_by
  )
  values (
    p_requerimiento_id, p_cotizacion_id, v_cot.proveedor_id, coalesce(p_tipo, 'COMPRA'),
    p_fecha_entrega, coalesce(v_cot.moneda, 'PEN'), v_subtotal, v_igv, v_total,
    'EMITIDA', nullif(btrim(coalesce(p_observacion, '')), ''), v_req.obra_id, auth.uid()
  )
  returning id into v_oc_id;

  for v_item in
    select
      ci.requerimiento_item_id,
      ri.insumo_id,
      ri.partida_id,
      ci.descripcion,
      ci.unidad,
      ci.cantidad,
      ci.precio_unitario,
      ci.orden
    from public.cotizacion_proveedor_items ci
    left join public.requerimiento_items ri on ri.id = ci.requerimiento_item_id
    where ci.cotizacion_id = p_cotizacion_id and ci.deleted_at is null
    order by ci.orden, ci.created_at
  loop
    insert into public.orden_compra_items (
      orden_id, requerimiento_item_id, insumo_id, partida_id, descripcion,
      unidad, cantidad, precio_unitario, centro_costo_id, orden, created_by
    )
    values (
      v_oc_id, v_item.requerimiento_item_id, v_item.insumo_id, v_item.partida_id,
      v_item.descripcion, v_item.unidad, v_item.cantidad, v_item.precio_unitario,
      v_req.obra_id, v_item.orden, auth.uid()
    );
  end loop;

  update public.cotizaciones_proveedor
  set estado = 'SELECCIONADA'
  where id = p_cotizacion_id;

  update public.requerimientos
  set estado = 'ATENDIDO'
  where id = p_requerimiento_id;

  if v_total > coalesce((
    select limite_aprobacion_gerencia from public.parametros where id = 1
  ), 0) then
    v_aprobacion_id := public.enviar_orden_compra_aprobacion(v_oc_id);
  end if;

  insert into public.eventos_modulo (
    tipo, entidad, entidad_id, obra_id, payload, created_by
  )
  values (
    'orden_compra.creada',
    'orden_compra',
    v_oc_id::text,
    v_req.obra_id,
    jsonb_build_object(
      'orden_id', v_oc_id,
      'requerimiento_id', p_requerimiento_id,
      'proveedor_id', v_cot.proveedor_id,
      'total', v_total,
      'requiere_aprobacion', v_aprobacion_id is not null
    ),
    auth.uid()
  );

  return v_oc_id;
end;
$$;

create or replace function public.recibir_orden_compra(
  p_orden_id uuid,
  p_almacen_id uuid,
  p_fecha date default current_date
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_oc record;
  v_almacen record;
  v_item record;
  v_pendiente numeric(14,4);
  v_recibidos integer := 0;
  v_aprobacion_estado text;
  v_movimiento_id uuid;
begin
  if not public.puede_gestionar_logistica() then
    raise exception 'No autorizado para recibir órdenes.';
  end if;

  select * into v_oc from public.ordenes_compra where id = p_orden_id for update;
  if not found then raise exception 'La orden de compra no existe.'; end if;
  if v_oc.estado = 'ANULADA' then raise exception 'La orden está anulada.'; end if;
  if v_oc.estado = 'RECIBIDA' then raise exception 'La orden ya fue recibida.'; end if;

  if v_oc.aprobacion_id is not null then
    select estado into v_aprobacion_estado
    from public.aprobaciones
    where id = v_oc.aprobacion_id;
    if v_aprobacion_estado <> 'APROBADO' then
      raise exception 'La orden todavía no está aprobada.';
    end if;
  end if;

  select * into v_almacen from public.almacenes where id = p_almacen_id and deleted_at is null;
  if not found then raise exception 'El almacén no existe.'; end if;
  if v_almacen.tipo = 'OBRA' and v_almacen.obra_id <> v_oc.centro_costo_id then
    raise exception 'El almacén no corresponde a la obra de la orden.';
  end if;

  for v_item in
    select * from public.orden_compra_items
    where orden_id = p_orden_id and deleted_at is null
    order by orden, created_at
  loop
    v_pendiente := v_item.cantidad - v_item.cantidad_recibida;
    if v_pendiente > 0 then
      if v_item.insumo_id is not null then
        insert into public.movimientos_almacen (
          tipo, fecha, almacen_destino_id, insumo_id, cantidad, costo_unitario,
          centro_costo_id, obra_id, partida_id, orden_compra_id, requerimiento_id,
          documento_tipo, documento_id, observacion, created_by
        )
        values (
          'INGRESO', coalesce(p_fecha, current_date), p_almacen_id, v_item.insumo_id,
          v_pendiente, v_item.precio_unitario, v_oc.centro_costo_id, v_oc.centro_costo_id,
          v_item.partida_id, p_orden_id, v_oc.requerimiento_id, 'ORDEN_COMPRA',
          p_orden_id::text, 'Recepción de orden ' || coalesce(v_oc.numero, ''), auth.uid()
        )
        returning id into v_movimiento_id;
      end if;

      update public.orden_compra_items
      set cantidad_recibida = cantidad
      where id = v_item.id;

      v_recibidos := v_recibidos + 1;
    end if;
  end loop;

  update public.ordenes_compra
  set estado = case
    when not exists (
      select 1 from public.orden_compra_items
      where orden_id = p_orden_id and deleted_at is null and cantidad_recibida < cantidad
    ) then 'RECIBIDA'
    else 'RECIBIDA_PARCIAL'
  end
  where id = p_orden_id;

  insert into public.eventos_modulo (
    tipo, entidad, entidad_id, obra_id, payload, created_by
  )
  values (
    'orden_compra.recibida',
    'orden_compra',
    p_orden_id::text,
    v_oc.centro_costo_id,
    jsonb_build_object('orden_id', p_orden_id, 'almacen_id', p_almacen_id, 'items', v_recibidos),
    auth.uid()
  );

  return v_recibidos;
end;
$$;

create or replace function public.registrar_movimiento_almacen(
  p_tipo text,
  p_almacen_origen_id uuid,
  p_almacen_destino_id uuid,
  p_insumo_id uuid,
  p_cantidad numeric,
  p_costo_unitario numeric default 0,
  p_fecha date default current_date,
  p_partida_id uuid default null,
  p_obra_id bigint default null,
  p_orden_trabajo_id uuid default null,
  p_guia text default null,
  p_observacion text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if not public.puede_gestionar_logistica()
     and not (p_obra_id is not null and public.puede_ejecutar_obra(p_obra_id)) then
    raise exception 'No autorizado para registrar movimientos de almacén.';
  end if;

  insert into public.movimientos_almacen (
    tipo, fecha, almacen_origen_id, almacen_destino_id, insumo_id,
    cantidad, costo_unitario, partida_id, obra_id, orden_trabajo_id,
    guia, observacion, created_by
  )
  values (
    p_tipo, coalesce(p_fecha, current_date), p_almacen_origen_id, p_almacen_destino_id,
    p_insumo_id, p_cantidad, coalesce(p_costo_unitario, 0), p_partida_id, p_obra_id,
    p_orden_trabajo_id, nullif(btrim(coalesce(p_guia, '')), ''),
    nullif(btrim(coalesce(p_observacion, '')), ''), auth.uid()
  )
  returning id into v_id;

  return v_id;
end;
$$;

-- ================================================================
-- 13. SINCRONIZACIÓN DE APROBACIONES
-- ================================================================
create or replace function public.logistica_personal_sync_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.entidad = 'tareo' then
    if new.estado in ('EN_REVISION', 'OBSERVADO') then
      update public.tareos
      set estado = case when new.estado = 'OBSERVADO' then 'BORRADOR' else 'EN_REVISION' end
      where id = public.aprobacion_uuid(new.entidad_id);
    elsif new.estado = 'APROBADO' then
      update public.tareos
      set estado = 'APROBADO',
          aprobado_por = new.resuelto_por,
          aprobado_en = coalesce(new.resuelto_en, now())
      where id = public.aprobacion_uuid(new.entidad_id);
    elsif new.estado = 'ANULADO' then
      update public.tareos
      set estado = 'ANULADO'
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;

  elsif new.entidad = 'orden_compra' then
    if new.estado = 'APROBADO' then
      update public.ordenes_compra
      set aprobado_por = new.resuelto_por,
          aprobado_en = coalesce(new.resuelto_en, now())
      where id = public.aprobacion_uuid(new.entidad_id);
    elsif new.estado = 'ANULADO' then
      update public.ordenes_compra
      set estado = 'ANULADA'
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;

  elsif new.entidad = 'requerimiento' then
    if new.estado = 'APROBADO' then
      update public.requerimientos
      set estado = 'APROBADO'
      where id = public.aprobacion_uuid(new.entidad_id);
    elsif new.estado = 'ANULADO' then
      update public.requerimientos
      set estado = 'ANULADO'
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists logistica_personal_sync_aprobacion on public.aprobaciones;
create trigger logistica_personal_sync_aprobacion
  after update of estado on public.aprobaciones
  for each row execute function public.logistica_personal_sync_aprobacion();

-- ================================================================
-- 14. SINCRONIZACIÓN Y AUDITORÍA
-- ================================================================
do $$
declare
  t text;
  nuevas text[] := array[
    'proveedor_contactos', 'proveedor_cuentas', 'trabajador_certificaciones',
    'requerimiento_items', 'cotizaciones_proveedor', 'cotizacion_proveedor_items',
    'ordenes_compra', 'orden_compra_items', 'almacenes', 'almacen_stock',
    'movimientos_almacen', 'kardex_movimientos', 'herramientas',
    'herramienta_entregas', 'tareos', 'tareo_detalle'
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
-- 15. VISTAS
-- ================================================================
create or replace view public.vw_requerimientos_resumen as
select
  r.id,
  r.codigo,
  r.obra_id,
  p.title as obra,
  p.project_code,
  r.descripcion,
  r.fecha_requerida,
  r.prioridad,
  r.estado,
  r.aprobacion_id,
  r.solicitado_por,
  s.full_name as solicitante,
  r.created_at,
  r.centro_costo_id,
  (select count(*) from public.requerimiento_items i where i.requerimiento_id = r.id and i.deleted_at is null) as items,
  (select coalesce(sum(i.cantidad * i.precio_estimado), 0) from public.requerimiento_items i where i.requerimiento_id = r.id and i.deleted_at is null) as monto_estimado,
  (select count(*) from public.cotizaciones_proveedor c where c.requerimiento_id = r.id and c.deleted_at is null) as cotizaciones,
  (select count(*) from public.ordenes_compra o where o.requerimiento_id = r.id and o.deleted_at is null) as ordenes
from public.requerimientos r
join public.projects p on p.id = r.obra_id
left join public.staff_profiles s on s.id = r.solicitado_por
where r.deleted_at is null;

create or replace view public.vw_cotizaciones_comparativo as
select
  c.id,
  c.numero,
  c.requerimiento_id,
  r.codigo as requerimiento_codigo,
  c.proveedor_id,
  pr.razon_social as proveedor,
  c.fecha,
  c.moneda,
  c.subtotal,
  c.igv,
  c.total,
  c.plazo_dias,
  c.validez_dias,
  c.estado,
  c.observacion,
  c.archivo_path,
  c.centro_costo_id,
  rank() over (partition by c.requerimiento_id order by c.total asc, c.fecha asc) as ranking
from public.cotizaciones_proveedor c
join public.requerimientos r on r.id = c.requerimiento_id
join public.proveedores pr on pr.id = c.proveedor_id
where c.deleted_at is null;

create or replace view public.vw_ordenes_compra_resumen as
select
  o.id,
  o.numero,
  o.tipo,
  o.requerimiento_id,
  r.codigo as requerimiento_codigo,
  o.proveedor_id,
  p.razon_social as proveedor,
  o.fecha_emision,
  o.fecha_entrega,
  o.moneda,
  o.subtotal,
  o.igv,
  o.total,
  o.estado,
  o.aprobacion_id,
  a.estado as aprobacion_estado,
  o.centro_costo_id,
  pr.title as obra,
  (select count(*) from public.orden_compra_items i where i.orden_id = o.id and i.deleted_at is null) as items,
  (select coalesce(sum(i.cantidad_recibida), 0) from public.orden_compra_items i where i.orden_id = o.id and i.deleted_at is null) as recibido
from public.ordenes_compra o
join public.proveedores p on p.id = o.proveedor_id
left join public.requerimientos r on r.id = o.requerimiento_id
left join public.aprobaciones a on a.id = o.aprobacion_id
left join public.projects pr on pr.id = o.centro_costo_id
where o.deleted_at is null;

create or replace view public.vw_almacen_stock as
select
  s.id,
  s.almacen_id,
  a.codigo as almacen_codigo,
  a.nombre as almacen,
  a.tipo as almacen_tipo,
  a.obra_id,
  p.title as obra,
  s.insumo_id,
  i.codigo as insumo_codigo,
  i.nombre as insumo,
  i.unidad,
  i.stock_minimo,
  i.punto_pedido,
  s.cantidad,
  s.costo_promedio,
  s.valor_total,
  case
    when i.stock_minimo > 0 and s.cantidad <= i.stock_minimo then true
    else false
  end as alerta_stock
from public.almacen_stock s
join public.almacenes a on a.id = s.almacen_id
join public.insumos i on i.id = s.insumo_id
left join public.projects p on p.id = a.obra_id
where a.deleted_at is null;

create or replace view public.vw_kardex as
select
  k.id,
  k.movimiento_id,
  k.almacen_id,
  a.codigo as almacen_codigo,
  a.nombre as almacen,
  k.insumo_id,
  i.codigo as insumo_codigo,
  i.nombre as insumo,
  k.fecha,
  k.tipo,
  k.cantidad,
  k.costo_unitario,
  k.costo_total,
  k.saldo_cantidad,
  k.saldo_costo_promedio,
  k.saldo_valor,
  k.centro_costo_id,
  m.guia,
  m.observacion
from public.kardex_movimientos k
join public.almacenes a on a.id = k.almacen_id
join public.insumos i on i.id = k.insumo_id
join public.movimientos_almacen m on m.id = k.movimiento_id
order by k.fecha desc, k.created_at desc;

create or replace view public.vw_stock_minimo as
select
  i.id as insumo_id,
  i.codigo,
  i.nombre,
  i.unidad,
  i.stock_minimo,
  i.punto_pedido,
  coalesce(sum(s.cantidad), 0) as stock_total,
  coalesce(sum(s.valor_total), 0) as valor_total,
  case
    when coalesce(sum(s.cantidad), 0) <= i.stock_minimo then 'CRITICO'
    when coalesce(sum(s.cantidad), 0) <= i.punto_pedido then 'REPONER'
    else 'OK'
  end as nivel
from public.insumos i
left join public.almacen_stock s on s.insumo_id = i.id
where i.activo and i.stock_minimo > 0
group by i.id, i.codigo, i.nombre, i.unidad, i.stock_minimo, i.punto_pedido
having coalesce(sum(s.cantidad), 0) <= i.punto_pedido
order by nivel, i.nombre;

create or replace view public.vw_personal_alertas as
select
  t.id as trabajador_id,
  t.nombre as trabajador,
  t.documento,
  'SCTR'::text as tipo,
  'SCTR'::text as detalle,
  t.sctr_vencimiento as fecha_vencimiento,
  (t.sctr_vencimiento - current_date)::integer as dias_restantes,
  case
    when t.sctr_vencimiento < current_date then 'VENCIDO'
    when t.sctr_vencimiento <= current_date + 30 then 'CRITICO'
    when t.sctr_vencimiento <= current_date + 60 then 'ALTO'
    else 'VIGENTE'
  end as nivel_alerta
from public.trabajadores t
where t.deleted_at is null and t.activo and t.sctr_vencimiento is not null

union all

select
  t.id,
  t.nombre,
  t.documento,
  'LICENCIA'::text,
  coalesce(t.licencia_categoria, 'Licencia de conducir'),
  t.licencia_vigente_hasta,
  (t.licencia_vigente_hasta - current_date)::integer,
  case
    when t.licencia_vigente_hasta < current_date then 'VENCIDO'
    when t.licencia_vigente_hasta <= current_date + 30 then 'CRITICO'
    when t.licencia_vigente_hasta <= current_date + 60 then 'ALTO'
    else 'VIGENTE'
  end
from public.trabajadores t
where t.deleted_at is null and t.activo and t.licencia_vigente_hasta is not null

union all

select
  t.id,
  t.nombre,
  t.documento,
  'CERTIFICACION'::text,
  c.nombre,
  c.fecha_vencimiento,
  (c.fecha_vencimiento - current_date)::integer,
  case
    when c.fecha_vencimiento < current_date then 'VENCIDO'
    when c.fecha_vencimiento <= current_date + 30 then 'CRITICO'
    when c.fecha_vencimiento <= current_date + 60 then 'ALTO'
    else 'VIGENTE'
  end
from public.trabajador_certificaciones c
join public.trabajadores t on t.id = c.trabajador_id
where c.deleted_at is null and t.deleted_at is null and t.activo
  and c.fecha_vencimiento is not null;

create or replace view public.vw_tareo_resumen as
select
  t.id,
  t.numero,
  t.obra_id,
  p.title as obra,
  t.fecha,
  t.estado,
  t.aprobacion_id,
  t.aprobado_en,
  t.costo_total,
  t.centro_costo_id,
  count(d.id) as trabajadores,
  coalesce(sum(d.horas_normales), 0) as horas_normales,
  coalesce(sum(d.horas_extra), 0) as horas_extra
from public.tareos t
join public.projects p on p.id = t.obra_id
left join public.tareo_detalle d on d.tareo_id = t.id and d.deleted_at is null
where t.deleted_at is null
group by t.id, t.numero, t.obra_id, p.title, t.fecha, t.estado, t.aprobacion_id,
         t.aprobado_en, t.costo_total, t.centro_costo_id;

create or replace view public.vw_epp_alertas as
select
  e.id,
  e.obra_id,
  p.title as obra,
  e.trabajador_id,
  t.nombre as trabajador,
  e.epp,
  e.fecha,
  e.fecha_reposicion,
  (e.fecha_reposicion - current_date)::integer as dias_restantes,
  case
    when e.fecha_reposicion < current_date then 'VENCIDO'
    when e.fecha_reposicion <= current_date + 15 then 'CRITICO'
    when e.fecha_reposicion <= current_date + 30 then 'ALTO'
    else 'VIGENTE'
  end as nivel_alerta
from public.epp_entregas e
join public.projects p on p.id = e.obra_id
left join public.trabajadores t on t.id = e.trabajador_id
where e.deleted_at is null and e.fecha_reposicion is not null;

create or replace view public.vw_herramientas_entregadas as
select
  e.id,
  e.herramienta_id,
  h.codigo,
  h.nombre as herramienta,
  e.trabajador_id,
  t.nombre as trabajador,
  e.obra_id,
  p.title as obra,
  e.fecha_entrega,
  e.fecha_devolucion,
  e.estado,
  e.cargo_path,
  e.observacion,
  e.centro_costo_id
from public.herramienta_entregas e
join public.herramientas h on h.id = e.herramienta_id
join public.trabajadores t on t.id = e.trabajador_id
join public.projects p on p.id = e.obra_id
where e.deleted_at is null;

-- ================================================================
-- 16. RLS
-- ================================================================
alter table public.proveedor_contactos enable row level security;
alter table public.proveedor_cuentas enable row level security;
alter table public.trabajador_certificaciones enable row level security;
alter table public.requerimiento_items enable row level security;
alter table public.cotizaciones_proveedor enable row level security;
alter table public.cotizacion_proveedor_items enable row level security;
alter table public.ordenes_compra enable row level security;
alter table public.orden_compra_items enable row level security;
alter table public.almacenes enable row level security;
alter table public.almacen_stock enable row level security;
alter table public.movimientos_almacen enable row level security;
alter table public.kardex_movimientos enable row level security;
alter table public.herramientas enable row level security;
alter table public.herramienta_entregas enable row level security;
alter table public.tareos enable row level security;
alter table public.tareo_detalle enable row level security;

drop policy if exists proveedores_select on public.proveedores;
create policy proveedores_select on public.proveedores
  for select to authenticated
  using (public.puede_ver_logistica());

drop policy if exists proveedores_write on public.proveedores;
create policy proveedores_write on public.proveedores
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists proveedor_contactos_select on public.proveedor_contactos;
create policy proveedor_contactos_select on public.proveedor_contactos
  for select to authenticated
  using (public.puede_ver_logistica());

drop policy if exists proveedor_contactos_write on public.proveedor_contactos;
create policy proveedor_contactos_write on public.proveedor_contactos
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists proveedor_cuentas_select on public.proveedor_cuentas;
create policy proveedor_cuentas_select on public.proveedor_cuentas
  for select to authenticated
  using (public.puede_ver_logistica());

drop policy if exists proveedor_cuentas_write on public.proveedor_cuentas;
create policy proveedor_cuentas_write on public.proveedor_cuentas
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists trabajador_certificaciones_select on public.trabajador_certificaciones;
create policy trabajador_certificaciones_select on public.trabajador_certificaciones
  for select to authenticated
  using (public.is_staff());

drop policy if exists trabajador_certificaciones_write on public.trabajador_certificaciones;
create policy trabajador_certificaciones_write on public.trabajador_certificaciones
  for all to authenticated
  using (public.puede_gestionar_personal())
  with check (public.puede_gestionar_personal());

drop policy if exists requerimiento_items_select on public.requerimiento_items;
create policy requerimiento_items_select on public.requerimiento_items
  for select to authenticated
  using (
    exists (
      select 1 from public.requerimientos r
      where r.id = requerimiento_id and public.puede_ver_obra(r.obra_id)
    )
  );

drop policy if exists requerimiento_items_write on public.requerimiento_items;
create policy requerimiento_items_write on public.requerimiento_items
  for all to authenticated
  using (
    exists (
      select 1 from public.requerimientos r
      where r.id = requerimiento_id and public.puede_crear_requerimiento(r.obra_id)
    )
  )
  with check (
    exists (
      select 1 from public.requerimientos r
      where r.id = requerimiento_id and public.puede_crear_requerimiento(r.obra_id)
    )
  );

drop policy if exists cotizaciones_proveedor_select on public.cotizaciones_proveedor;
create policy cotizaciones_proveedor_select on public.cotizaciones_proveedor
  for select to authenticated
  using (
    public.puede_ver_logistica()
    and exists (
      select 1 from public.requerimientos r
      where r.id = requerimiento_id and public.puede_ver_obra(r.obra_id)
    )
  );

drop policy if exists cotizaciones_proveedor_write on public.cotizaciones_proveedor;
create policy cotizaciones_proveedor_write on public.cotizaciones_proveedor
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists cotizacion_proveedor_items_select on public.cotizacion_proveedor_items;
create policy cotizacion_proveedor_items_select on public.cotizacion_proveedor_items
  for select to authenticated
  using (
    exists (
      select 1 from public.cotizaciones_proveedor c
      join public.requerimientos r on r.id = c.requerimiento_id
      where c.id = cotizacion_id and public.puede_ver_obra(r.obra_id)
    )
  );

drop policy if exists cotizacion_proveedor_items_write on public.cotizacion_proveedor_items;
create policy cotizacion_proveedor_items_write on public.cotizacion_proveedor_items
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists ordenes_compra_select on public.ordenes_compra;
create policy ordenes_compra_select on public.ordenes_compra
  for select to authenticated
  using (
    public.puede_ver_logistica()
    and (centro_costo_id is null or public.puede_ver_obra(centro_costo_id))
  );

drop policy if exists ordenes_compra_write on public.ordenes_compra;
create policy ordenes_compra_write on public.ordenes_compra
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists orden_compra_items_select on public.orden_compra_items;
create policy orden_compra_items_select on public.orden_compra_items
  for select to authenticated
  using (
    exists (
      select 1 from public.ordenes_compra o
      where o.id = orden_id and public.puede_ver_logistica()
    )
  );

drop policy if exists orden_compra_items_write on public.orden_compra_items;
create policy orden_compra_items_write on public.orden_compra_items
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists almacenes_select on public.almacenes;
create policy almacenes_select on public.almacenes
  for select to authenticated
  using (
    public.puede_ver_logistica()
    and (obra_id is null or public.puede_ver_obra(obra_id))
  );

drop policy if exists almacenes_write on public.almacenes;
create policy almacenes_write on public.almacenes
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists almacen_stock_select on public.almacen_stock;
create policy almacen_stock_select on public.almacen_stock
  for select to authenticated
  using (
    exists (
      select 1 from public.almacenes a
      where a.id = almacen_id
        and public.puede_ver_logistica()
        and (a.obra_id is null or public.puede_ver_obra(a.obra_id))
    )
  );

drop policy if exists movimientos_almacen_select on public.movimientos_almacen;
create policy movimientos_almacen_select on public.movimientos_almacen
  for select to authenticated
  using (
    public.puede_ver_logistica()
    and (centro_costo_id is null or public.puede_ver_obra(centro_costo_id))
  );

drop policy if exists movimientos_almacen_write on public.movimientos_almacen;
create policy movimientos_almacen_write on public.movimientos_almacen
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists kardex_movimientos_select on public.kardex_movimientos;
create policy kardex_movimientos_select on public.kardex_movimientos
  for select to authenticated
  using (
    exists (
      select 1 from public.almacenes a
      where a.id = almacen_id
        and public.puede_ver_logistica()
        and (a.obra_id is null or public.puede_ver_obra(a.obra_id))
    )
  );

drop policy if exists herramientas_select on public.herramientas;
create policy herramientas_select on public.herramientas
  for select to authenticated
  using (public.puede_ver_logistica());

drop policy if exists herramientas_write on public.herramientas;
create policy herramientas_write on public.herramientas
  for all to authenticated
  using (public.puede_gestionar_logistica())
  with check (public.puede_gestionar_logistica());

drop policy if exists herramienta_entregas_select on public.herramienta_entregas;
create policy herramienta_entregas_select on public.herramienta_entregas
  for select to authenticated
  using (public.puede_ver_obra(obra_id));

drop policy if exists herramienta_entregas_write on public.herramienta_entregas;
create policy herramienta_entregas_write on public.herramienta_entregas
  for all to authenticated
  using (public.puede_gestionar_logistica() or public.puede_ejecutar_obra(obra_id))
  with check (public.puede_gestionar_logistica() or public.puede_ejecutar_obra(obra_id));

drop policy if exists tareos_select on public.tareos;
create policy tareos_select on public.tareos
  for select to authenticated
  using (public.puede_ver_obra(obra_id));

drop policy if exists tareos_insert on public.tareos;
create policy tareos_insert on public.tareos
  for insert to authenticated
  with check (public.puede_editar_tareo(obra_id));

drop policy if exists tareos_update on public.tareos;
create policy tareos_update on public.tareos
  for update to authenticated
  using (public.puede_editar_tareo(obra_id))
  with check (public.puede_editar_tareo(obra_id));

drop policy if exists tareos_delete on public.tareos;
create policy tareos_delete on public.tareos
  for delete to authenticated
  using (public.puede_editar_tareo(obra_id) and estado = 'BORRADOR');

drop policy if exists tareo_detalle_select on public.tareo_detalle;
create policy tareo_detalle_select on public.tareo_detalle
  for select to authenticated
  using (
    exists (
      select 1 from public.tareos t
      where t.id = tareo_id and public.puede_ver_obra(t.obra_id)
    )
  );

drop policy if exists tareo_detalle_write on public.tareo_detalle;
create policy tareo_detalle_write on public.tareo_detalle
  for all to authenticated
  using (
    exists (
      select 1 from public.tareos t
      where t.id = tareo_id and public.puede_editar_tareo(t.obra_id)
    )
  )
  with check (
    exists (
      select 1 from public.tareos t
      where t.id = tareo_id and public.puede_editar_tareo(t.obra_id)
    )
  );

-- ================================================================
-- 17. GRANTS Y STORAGE
-- ================================================================
grant execute on function public.enviar_requerimiento_aprobacion(uuid) to authenticated;
grant execute on function public.enviar_orden_compra_aprobacion(uuid) to authenticated;
grant execute on function public.enviar_tareo_aprobacion(uuid) to authenticated;
grant execute on function public.crear_orden_compra(uuid, uuid, text, date, text) to authenticated;
grant execute on function public.recibir_orden_compra(uuid, uuid, date) to authenticated;
grant execute on function public.registrar_movimiento_almacen(text, uuid, uuid, uuid, numeric, numeric, date, uuid, bigint, uuid, text, text) to authenticated;
grant execute on function public.recalcular_tareo(uuid) to authenticated;

revoke execute on function public.enviar_requerimiento_aprobacion(uuid) from public, anon;
revoke execute on function public.enviar_orden_compra_aprobacion(uuid) from public, anon;
revoke execute on function public.enviar_tareo_aprobacion(uuid) from public, anon;
revoke execute on function public.crear_orden_compra(uuid, uuid, text, date, text) from public, anon;
revoke execute on function public.recibir_orden_compra(uuid, uuid, date) from public, anon;
revoke execute on function public.registrar_movimiento_almacen(text, uuid, uuid, uuid, numeric, numeric, date, uuid, bigint, uuid, text, text) from public, anon;

insert into storage.buckets (id, name, public)
values ('logistica', 'logistica', false)
on conflict (id) do update set public = false;

drop policy if exists logistica_storage_select on storage.objects;
create policy logistica_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'logistica'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_ver_obra(((storage.foldername(name))[1])::bigint)
  );

drop policy if exists logistica_storage_insert on storage.objects;
create policy logistica_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'logistica'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_ver_obra(((storage.foldername(name))[1])::bigint)
    and (public.puede_gestionar_logistica() or public.puede_gestionar_personal())
  );

drop policy if exists logistica_storage_update on storage.objects;
create policy logistica_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'logistica'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_ver_obra(((storage.foldername(name))[1])::bigint)
  );

drop policy if exists logistica_storage_delete on storage.objects;
create policy logistica_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'logistica'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_ver_obra(((storage.foldername(name))[1])::bigint)
    and (public.puede_gestionar_logistica() or public.puede_gestionar_personal())
  );

commit;

-- ============================================================================
-- PASO 12/14: finanzas_reportes.sql
-- ============================================================================

-- ============================================================================
-- PARTE 8 · FINANZAS Y REPORTES
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. supabase/maquinaria_equipos.sql
--   6. supabase/logistica_personal.sql
--   7. este archivo
--   8. supabase/finanzas_reportes_verificacion.sql
--
-- Incluye comprobantes electrónicos, cobranzas, cuentas por cobrar/pagar,
-- pagos a proveedores, caja chica, detracciones, IGV, SENCICO, rentabilidad
-- por obra y datos para el dashboard por rol.
-- ============================================================================

begin;

-- ================================================================
-- 1. EXTENSIONES DE TABLAS EXISTENTES
-- ================================================================
alter table public.clients
  add column if not exists agente_retencion boolean not null default false,
  add column if not exists retencion_pct numeric(6,4) not null default 0.0300
    check (retencion_pct >= 0 and retencion_pct <= 1);

alter table public.configuracion_empresa
  add column if not exists leyenda_detraccion text;

alter table public.cuentas_por_pagar
  add column if not exists numero_factura text,
  add column if not exists orden_compra_id uuid references public.ordenes_compra(id) on delete set null,
  add column if not exists fecha_programada_pago date,
  add column if not exists archivo_path text,
  add column if not exists detraccion_tipo_id uuid references public.detraccion_tipos(id) on delete set null;

alter table public.cuentas_por_pagar drop constraint if exists cuentas_por_pagar_estado_check;
alter table public.cuentas_por_pagar
  add constraint cuentas_por_pagar_estado_check
  check (estado in ('PENDIENTE', 'PARCIAL', 'PAGADA', 'ANULADA'));

create index if not exists cuentas_por_pagar_programada_idx
  on public.cuentas_por_pagar (fecha_programada_pago, estado);

-- ================================================================
-- 2. CONFIGURACIÓN DE FACTURACIÓN ELECTRÓNICA
-- ================================================================
create table if not exists public.configuracion_facturacion (
  id smallint primary key default 1 check (id = 1),
  proveedor text not null default 'SIMULADO',
  ambiente text not null default 'beta' check (ambiente in ('beta', 'produccion')),
  endpoint text,
  activo boolean not null default false,
  credenciales_ref text,
  retencion_tasa numeric(6,4) not null default 0.0300
    check (retencion_tasa >= 0 and retencion_tasa <= 1),
  leyenda_detraccion text not null default
    'Operación sujeta al sistema de pago de obligaciones tributarias con el Gobierno Central - SPOT.',
  serie_factura text not null default 'F001',
  serie_boleta text not null default 'B001',
  serie_nota_credito text not null default 'FC01',
  serie_nota_debito text not null default 'FD01',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1
);

insert into public.configuracion_facturacion (id)
values (1)
on conflict (id) do nothing;

-- ================================================================
-- 3. COMPROBANTES ELECTRÓNICOS
-- ================================================================
create table if not exists public.comprobantes (
  id uuid primary key default gen_random_uuid(),
  tipo text not null check (tipo in ('FACTURA', 'BOLETA', 'NOTA_CREDITO', 'NOTA_DEBITO')),
  origen text not null default 'VENTA_DIRECTA'
    check (origen in ('VALORIZACION', 'ALQUILER', 'HITO', 'VENTA_DIRECTA')),
  origen_id text,
  cliente_id uuid not null references public.clients(id) on delete restrict,
  obra_id bigint references public.projects(id) on delete set null,
  valorizacion_id bigint references public.valorizaciones(id) on delete set null,
  valorizacion_alquiler_id bigint references public.valorizaciones_alquiler(id) on delete set null,
  nota_referencia_id uuid references public.comprobantes(id) on delete set null,
  serie text not null,
  numero text,
  correlativo bigint check (correlativo is null or correlativo > 0),
  fecha_emision date not null default current_date,
  fecha_vencimiento date,
  moneda char(3) not null default 'PEN',
  tipo_cambio numeric(12,4) not null default 1 check (tipo_cambio > 0),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  detraccion_codigo text,
  detraccion_pct numeric(6,4) not null default 0 check (detraccion_pct >= 0 and detraccion_pct <= 1),
  detraccion_monto numeric(14,2) not null default 0 check (detraccion_monto >= 0),
  retencion_pct numeric(6,4) not null default 0 check (retencion_pct >= 0 and retencion_pct <= 1),
  retencion_monto numeric(14,2) not null default 0 check (retencion_monto >= 0),
  neto_pagar numeric(14,2) not null default 0 check (neto_pagar >= 0),
  estado text not null default 'PENDIENTE_EMISION'
    check (estado in ('PENDIENTE_EMISION', 'EMITIDA', 'OBSERVADA', 'RECHAZADA', 'ANULADA')),
  proveedor_fe text,
  xml_path text,
  cdr_path text,
  pdf_path text,
  hash_cpe text,
  respuesta_json jsonb not null default '{}'::jsonb,
  enviado_en timestamptz,
  emitido_en timestamptz,
  motivo_anulacion text,
  anulado_por uuid,
  anulado_en timestamptz,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (fecha_vencimiento is null or fecha_vencimiento >= fecha_emision)
);

create index if not exists comprobantes_cliente_idx
  on public.comprobantes (cliente_id, fecha_emision desc);
create index if not exists comprobantes_estado_idx
  on public.comprobantes (estado, fecha_emision desc);
create index if not exists comprobantes_obra_idx
  on public.comprobantes (obra_id, fecha_emision desc);
create index if not exists comprobantes_valorizacion_idx
  on public.comprobantes (valorizacion_id);
create index if not exists comprobantes_alquiler_idx
  on public.comprobantes (valorizacion_alquiler_id);
create unique index if not exists comprobantes_serie_numero_uidx
  on public.comprobantes (serie, numero)
  where numero is not null and deleted_at is null;

create table if not exists public.comprobante_items (
  id uuid primary key default gen_random_uuid(),
  comprobante_id uuid not null references public.comprobantes(id) on delete cascade,
  orden integer not null default 1 check (orden > 0),
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14,4) not null default 1 check (cantidad > 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  subtotal numeric(14,2) generated always as (round(cantidad * precio_unitario, 2)) stored,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

create index if not exists comprobante_items_comprobante_idx
  on public.comprobante_items (comprobante_id, orden);

create table if not exists public.cobros_comprobante (
  id uuid primary key default gen_random_uuid(),
  comprobante_id uuid not null references public.comprobantes(id) on delete cascade,
  fecha date not null default current_date,
  monto numeric(14,2) not null check (monto > 0),
  medio_pago text not null default 'TRANSFERENCIA'
    check (medio_pago in ('EFECTIVO', 'TRANSFERENCIA', 'DEPOSITO', 'CHEQUE', 'DETRACCION', 'OTRO')),
  referencia text,
  cuenta_bancaria text,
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

create index if not exists cobros_comprobante_idx
  on public.cobros_comprobante (comprobante_id, fecha desc);

create table if not exists public.constancias_detraccion (
  id uuid primary key default gen_random_uuid(),
  comprobante_id uuid not null unique references public.comprobantes(id) on delete cascade,
  numero text not null,
  fecha date not null default current_date,
  monto numeric(14,2) not null check (monto >= 0),
  cuenta_bn text,
  archivo_path text,
  estado text not null default 'REGISTRADA'
    check (estado in ('REGISTRADA', 'VALIDADA', 'ANULADA')),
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

-- ================================================================
-- 4. PAGOS A PROVEEDORES
-- ================================================================
create table if not exists public.pagos_cuenta_pagar (
  id uuid primary key default gen_random_uuid(),
  cuenta_por_pagar_id uuid not null references public.cuentas_por_pagar(id) on delete cascade,
  fecha_programada date,
  fecha_pago date,
  monto numeric(14,2) not null check (monto > 0),
  medio_pago text not null default 'TRANSFERENCIA'
    check (medio_pago in ('EFECTIVO', 'TRANSFERENCIA', 'DEPOSITO', 'CHEQUE', 'DETRACCION', 'OTRO')),
  referencia text,
  estado text not null default 'PROGRAMADO'
    check (estado in ('PROGRAMADO', 'PAGADO', 'ANULADO')),
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO',
  version integer not null default 1,
  check (estado <> 'PAGADO' or fecha_pago is not null)
);

create index if not exists pagos_cuenta_pagar_idx
  on public.pagos_cuenta_pagar (cuenta_por_pagar_id, fecha_pago desc);
create index if not exists pagos_cuenta_pagar_programados_idx
  on public.pagos_cuenta_pagar (estado, fecha_programada);

-- ================================================================
-- 5. CAJA CHICA POR OBRA
-- ================================================================
create table if not exists public.cajas_chicas (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null unique references public.projects(id) on delete cascade,
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  fondo_asignado numeric(14,2) not null default 0 check (fondo_asignado >= 0),
  moneda char(3) not null default 'PEN',
  estado text not null default 'ACTIVA'
    check (estado in ('ACTIVA', 'SUSPENDIDA', 'CERRADA')),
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

create index if not exists cajas_chicas_responsable_idx
  on public.cajas_chicas (responsable_id, estado);

create table if not exists public.caja_chica_movimientos (
  id uuid primary key default gen_random_uuid(),
  caja_id uuid not null references public.cajas_chicas(id) on delete cascade,
  fecha date not null default current_date,
  tipo text not null default 'GASTO' check (tipo in ('GASTO', 'REPOSICION')),
  categoria text not null default 'GASTOS_GENERALES',
  descripcion text not null,
  proveedor text,
  numero_comprobante text,
  monto numeric(14,2) not null check (monto > 0),
  centro_costo_id bigint references public.projects(id) on delete set null,
  comprobante_path text,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'APROBADO', 'OBSERVADO', 'ANULADO')),
  aprobado_por uuid,
  aprobado_en timestamptz,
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

create index if not exists caja_chica_movimientos_idx
  on public.caja_chica_movimientos (caja_id, fecha desc);
create index if not exists caja_chica_movimientos_estado_idx
  on public.caja_chica_movimientos (estado, fecha desc);

create table if not exists public.caja_chica_rendiciones (
  id uuid primary key default gen_random_uuid(),
  caja_id uuid not null references public.cajas_chicas(id) on delete cascade,
  periodo_inicio date not null,
  periodo_fin date not null,
  monto_gastos numeric(14,2) not null default 0 check (monto_gastos >= 0),
  monto_reposicion numeric(14,2) not null default 0 check (monto_reposicion >= 0),
  estado text not null default 'EN_REVISION'
    check (estado in ('BORRADOR', 'EN_REVISION', 'APROBADA', 'OBSERVADA', 'ANULADA')),
  aprobado_por uuid,
  aprobado_en timestamptz,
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
  unique (caja_id, periodo_inicio, periodo_fin)
);

-- ================================================================
-- 6. HELPERS DE PERMISOS
-- ================================================================
create or replace function public.puede_ver_finanzas()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_staff()
      and (
        public.es_gerente()
        or public.tiene_permiso('finanzas.leer')
        or public.tiene_permiso('comprobante.leer')
        or public.tiene_permiso('reporte.ver')
      );
$$;

create or replace function public.puede_gestionar_finanzas()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('finanzas.crear')
      or public.tiene_permiso('finanzas.editar')
      or public.tiene_permiso('comprobante.crear')
      or public.tiene_permiso('comprobante.editar');
$$;

create or replace function public.puede_aprobar_finanzas()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente();
$$;

-- ================================================================
-- 7. TRIGGERS DE CAJA CHICA Y COSTOS
-- ================================================================
create or replace function public.aplicar_gasto_caja_chica()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra_id bigint;
  v_categoria text;
begin
  if tg_op = 'DELETE' then
    delete from public.costos_obra
    where origen = 'CAJA_CHICA' and origen_id = old.id::text;
    return old;
  end if;

  if new.estado = 'ANULADO' then
    delete from public.costos_obra
    where origen = 'CAJA_CHICA' and origen_id = new.id::text;
    return new;
  end if;

  if new.estado = 'APROBADO'
     and new.tipo = 'GASTO'
     and (tg_op = 'INSERT' or old.estado is distinct from 'APROBADO') then
    select obra_id into v_obra_id
    from public.cajas_chicas
    where id = new.caja_id;

    v_categoria := case upper(coalesce(new.categoria, 'GASTOS_GENERALES'))
      when 'MATERIAL' then 'MATERIAL'
      when 'MATERIALES' then 'MATERIAL'
      when 'MANO_OBRA' then 'MANO_OBRA'
      when 'MAQUINARIA' then 'MAQUINARIA'
      when 'SUBCONTRATO' then 'SUBCONTRATO'
      when 'SUBCONTRATOS' then 'SUBCONTRATO'
      else 'GASTOS_GENERALES'
    end;

    insert into public.costos_obra (
      obra_id, origen, origen_id, fecha, categoria, descripcion, monto, created_by
    )
    values (
      coalesce(new.centro_costo_id, v_obra_id),
      'CAJA_CHICA',
      new.id::text,
      new.fecha,
      v_categoria,
      'Caja chica: ' || new.descripcion,
      new.monto,
      coalesce(new.created_by, auth.uid())
    )
    on conflict (origen, origen_id) do update
      set obra_id = excluded.obra_id,
          fecha = excluded.fecha,
          categoria = excluded.categoria,
          descripcion = excluded.descripcion,
          monto = excluded.monto,
          updated_at = now();
  end if;

  return new;
end;
$$;

drop trigger if exists caja_chica_costos on public.caja_chica_movimientos;
create trigger caja_chica_costos
  after insert or update of estado, monto, categoria, fecha, descripcion, centro_costo_id
  on public.caja_chica_movimientos
  for each row execute function public.aplicar_gasto_caja_chica();

drop trigger if exists caja_chica_costos_delete on public.caja_chica_movimientos;
create trigger caja_chica_costos_delete
  after delete on public.caja_chica_movimientos
  for each row execute function public.aplicar_gasto_caja_chica();

-- ================================================================
-- 8. RPCs DE COMPROBANTES
-- ================================================================
create or replace function public.crear_comprobante_desde_valorizacion(
  p_valorizacion_id bigint,
  p_tipo text default 'FACTURA',
  p_serie text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_val public.valorizaciones%rowtype;
  v_cfg public.configuracion_facturacion%rowtype;
  v_cliente uuid;
  v_det public.detraccion_tipos%rowtype;
  v_det_pct numeric(6,4) := 0;
  v_det_monto numeric(14,2) := 0;
  v_ret_pct numeric(6,4) := 0;
  v_ret_monto numeric(14,2) := 0;
  v_agente boolean := false;
  v_neto numeric(14,2);
  v_id uuid;
  v_serie text;
begin
  if not public.puede_gestionar_finanzas() then
    raise exception 'No tienes permiso para crear comprobantes.';
  end if;
  if p_tipo not in ('FACTURA', 'BOLETA') then
    raise exception 'Solo se puede emitir factura o boleta desde una valorización.';
  end if;

  select * into v_val
  from public.valorizaciones
  where id = p_valorizacion_id and deleted_at is null
  for update;
  if not found then raise exception 'Valorización no encontrada.'; end if;
  if v_val.estado not in ('APROBADO', 'PUBLICADO') then
    raise exception 'La valorización debe estar aprobada o publicada.';
  end if;
  if v_val.facturada then
    raise exception 'La valorización ya fue facturada.';
  end if;
  if exists (
    select 1 from public.comprobantes
    where valorizacion_id = p_valorizacion_id
      and estado <> 'ANULADA' and deleted_at is null
  ) then
    raise exception 'Ya existe un comprobante vigente para esta valorización.';
  end if;

  select * into v_cfg from public.configuracion_facturacion where id = 1;
  select client_id into v_cliente from public.projects where id = v_val.obra_id;
  if v_cliente is null then raise exception 'La obra no tiene cliente asignado.'; end if;

  select * into v_det
  from public.detraccion_tipos
  where codigo = 'CONSTRUCCION' and activo and deleted_at is null
  limit 1;
  if found and v_val.subtotal >= coalesce(v_det.monto_minimo, 0) then
    v_det_pct := v_det.porcentaje;
    v_det_monto := round(v_val.subtotal * v_det.porcentaje, 2);
  end if;

  select
    coalesce(agente_retencion, false),
    coalesce(nullif(retencion_pct, 0), v_cfg.retencion_tasa, 0.03)
  into v_agente, v_ret_pct
  from public.clients
  where id = v_cliente;

  if v_agente then
    v_ret_monto := round(v_val.total * v_ret_pct, 2);
  else
    v_ret_pct := 0;
  end if;

  v_neto := greatest(v_val.total - v_det_monto - v_ret_monto, 0);
  v_serie := coalesce(nullif(p_serie, ''), case when p_tipo = 'BOLETA' then v_cfg.serie_boleta else v_cfg.serie_factura end);

  insert into public.comprobantes (
    tipo, origen, origen_id, cliente_id, obra_id, valorizacion_id,
    serie, fecha_emision, fecha_vencimiento, moneda,
    subtotal, igv, total, detraccion_codigo, detraccion_pct, detraccion_monto,
    retencion_pct, retencion_monto, neto_pagar, estado, proveedor_fe, observacion
  )
  values (
    p_tipo, 'VALORIZACION', p_valorizacion_id::text, v_cliente, v_val.obra_id, p_valorizacion_id,
    v_serie, current_date, current_date + 30, v_val.moneda,
    v_val.subtotal, v_val.igv, v_val.total,
    case when v_det_monto > 0 then 'CONSTRUCCION' else null end,
    v_det_pct, v_det_monto, v_ret_pct, v_ret_monto, v_neto,
    'PENDIENTE_EMISION', v_cfg.proveedor, 'Valorización N° ' || v_val.numero
  )
  returning id into v_id;

  insert into public.comprobante_items (
    comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario, partida_id
  )
  select v_id, row_number() over (order by vp.id), pp.descripcion, coalesce(pp.unidad, 'UND'),
         vp.metrado_periodo, vp.precio_unitario, vp.partida_id
  from public.valorizacion_partidas vp
  join public.presupuesto_partidas pp on pp.id = vp.partida_id
  where vp.valorizacion_id = p_valorizacion_id and vp.metrado_periodo > 0;

  if not exists (select 1 from public.comprobante_items where comprobante_id = v_id) then
    insert into public.comprobante_items (comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario)
    values (v_id, 1, 'Valorización N° ' || v_val.numero, 'GLB', 1, v_val.subtotal);
  end if;

  return v_id;
end;
$$;

create or replace function public.crear_comprobante_desde_alquiler(
  p_valorizacion_id bigint,
  p_tipo text default 'FACTURA',
  p_serie text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_alq public.valorizaciones_alquiler%rowtype;
  v_cfg public.configuracion_facturacion%rowtype;
  v_det public.detraccion_tipos%rowtype;
  v_det_pct numeric(6,4) := 0;
  v_det_monto numeric(14,2) := 0;
  v_ret_pct numeric(6,4) := 0;
  v_ret_monto numeric(14,2) := 0;
  v_neto numeric(14,2);
  v_id uuid;
  v_serie text;
  v_agente boolean := false;
begin
  if not public.puede_gestionar_finanzas() then
    raise exception 'No tienes permiso para crear comprobantes.';
  end if;
  if p_tipo not in ('FACTURA', 'BOLETA') then
    raise exception 'Solo se puede emitir factura o boleta desde un alquiler.';
  end if;

  select * into v_alq
  from public.valorizaciones_alquiler
  where id = p_valorizacion_id and deleted_at is null
  for update;
  if not found then raise exception 'Valorización de alquiler no encontrada.'; end if;
  if v_alq.estado <> 'APROBADA' then
    raise exception 'La valorización de alquiler debe estar aprobada.';
  end if;
  if exists (
    select 1 from public.comprobantes
    where valorizacion_alquiler_id = p_valorizacion_id
      and estado <> 'ANULADA' and deleted_at is null
  ) then
    raise exception 'Ya existe un comprobante vigente para este alquiler.';
  end if;

  select * into v_cfg from public.configuracion_facturacion where id = 1;
  v_det_pct := coalesce(v_alq.detraccion_pct, 0);
  v_det_monto := coalesce(v_alq.detraccion_monto, 0);
  if v_det_monto = 0 then
    select * into v_det
    from public.detraccion_tipos
    where codigo = 'ARRENDAMIENTO_BIENES' and activo and deleted_at is null
    limit 1;
    if found and v_alq.subtotal >= coalesce(v_det.monto_minimo, 0) then
      v_det_pct := v_det.porcentaje;
      v_det_monto := round(v_alq.subtotal * v_det.porcentaje, 2);
    end if;
  end if;

  select coalesce(agente_retencion, false) into v_agente
  from public.clients where id = v_alq.cliente_id;
  if v_agente then
    select coalesce(nullif(retencion_pct, 0), v_cfg.retencion_tasa, 0.03)
    into v_ret_pct from public.clients where id = v_alq.cliente_id;
    v_ret_monto := round(v_alq.total * v_ret_pct, 2);
  end if;

  v_neto := greatest(v_alq.total - v_det_monto - v_ret_monto, 0);
  v_serie := coalesce(nullif(p_serie, ''), case when p_tipo = 'BOLETA' then v_cfg.serie_boleta else v_cfg.serie_factura end);

  insert into public.comprobantes (
    tipo, origen, origen_id, cliente_id, valorizacion_alquiler_id,
    serie, fecha_emision, fecha_vencimiento, moneda,
    subtotal, igv, total, detraccion_codigo, detraccion_pct, detraccion_monto,
    retencion_pct, retencion_monto, neto_pagar, estado, proveedor_fe, observacion
  )
  values (
    p_tipo, 'ALQUILER', p_valorizacion_id::text, v_alq.cliente_id, p_valorizacion_id,
    v_serie, current_date, current_date + 30, v_alq.moneda,
    v_alq.subtotal, v_alq.igv, v_alq.total,
    case when v_det_monto > 0 then 'ARRENDAMIENTO_BIENES' else null end,
    v_det_pct, v_det_monto, v_ret_pct, v_ret_monto, v_neto,
    'PENDIENTE_EMISION', v_cfg.proveedor, 'Alquiler ' || v_alq.numero
  )
  returning id into v_id;

  insert into public.comprobante_items (
    comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario
  )
  select v_id, row_number() over (order by d.id), 'Alquiler ' || m.nombre, 'HR', d.horas, d.tarifa
  from public.valorizacion_alquiler_detalle d
  join public.maquinaria m on m.id = d.equipo_id
  where d.valorizacion_id = p_valorizacion_id and d.deleted_at is null;

  if not exists (select 1 from public.comprobante_items where comprobante_id = v_id) then
    insert into public.comprobante_items (comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario)
    values (v_id, 1, 'Alquiler ' || v_alq.numero, 'GLB', 1, v_alq.subtotal);
  end if;

  return v_id;
end;
$$;

create or replace function public.anular_comprobante(
  p_comprobante_id uuid,
  p_motivo text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_c public.comprobantes%rowtype;
begin
  if not public.puede_aprobar_finanzas() then
    raise exception 'Solo Gerencia puede anular comprobantes.';
  end if;
  if nullif(trim(p_motivo), '') is null then
    raise exception 'Indica el motivo de anulación.';
  end if;

  select * into v_c
  from public.comprobantes
  where id = p_comprobante_id and deleted_at is null
  for update;
  if not found then raise exception 'Comprobante no encontrado.'; end if;
  if v_c.estado <> 'EMITIDA' then
    raise exception 'Solo se pueden anular comprobantes emitidos.';
  end if;

  update public.comprobantes
  set estado = 'ANULADA',
      motivo_anulacion = trim(p_motivo),
      anulado_por = auth.uid(),
      anulado_en = now()
  where id = p_comprobante_id;

  if v_c.origen = 'VALORIZACION' and v_c.valorizacion_id is not null then
    update public.valorizaciones
    set facturada = false, facturada_en = null
    where id = v_c.valorizacion_id;
  elsif v_c.origen = 'ALQUILER' and v_c.valorizacion_alquiler_id is not null then
    update public.valorizaciones_alquiler
    set estado = 'APROBADA', factura_id = null
    where id = v_c.valorizacion_alquiler_id;
  end if;
end;
$$;

create or replace function public.crear_nota_credito(
  p_comprobante_id uuid,
  p_motivo text,
  p_serie text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_orig public.comprobantes%rowtype;
  v_cfg public.configuracion_facturacion%rowtype;
  v_id uuid;
  v_serie text;
begin
  if not public.puede_aprobar_finanzas() then
    raise exception 'Solo Gerencia puede emitir notas de crédito.';
  end if;
  if nullif(trim(p_motivo), '') is null then
    raise exception 'Indica el motivo de la nota de crédito.';
  end if;

  select * into v_orig
  from public.comprobantes
  where id = p_comprobante_id and deleted_at is null;
  if not found then raise exception 'Comprobante original no encontrado.'; end if;
  if v_orig.estado <> 'EMITIDA' then
    raise exception 'El comprobante original debe estar emitido.';
  end if;
  if v_orig.tipo not in ('FACTURA', 'BOLETA') then
    raise exception 'Solo se puede emitir nota de crédito sobre factura o boleta.';
  end if;

  select * into v_cfg from public.configuracion_facturacion where id = 1;
  v_serie := coalesce(nullif(p_serie, ''), v_cfg.serie_nota_credito);

  insert into public.comprobantes (
    tipo, origen, origen_id, cliente_id, obra_id,
    valorizacion_id, valorizacion_alquiler_id, nota_referencia_id,
    serie, fecha_emision, fecha_vencimiento, moneda,
    subtotal, igv, total, detraccion_codigo, detraccion_pct, detraccion_monto,
    retencion_pct, retencion_monto, neto_pagar, estado, proveedor_fe, observacion
  )
  values (
    'NOTA_CREDITO', 'VENTA_DIRECTA', p_comprobante_id::text, v_orig.cliente_id, v_orig.obra_id,
    v_orig.valorizacion_id, v_orig.valorizacion_alquiler_id, p_comprobante_id,
    v_serie, current_date, null, v_orig.moneda,
    v_orig.subtotal, v_orig.igv, v_orig.total, v_orig.detraccion_codigo,
    v_orig.detraccion_pct, v_orig.detraccion_monto, v_orig.retencion_pct,
    v_orig.retencion_monto, v_orig.neto_pagar, 'PENDIENTE_EMISION',
    v_cfg.proveedor, trim(p_motivo)
  )
  returning id into v_id;

  insert into public.comprobante_items (comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario)
  values (v_id, 1, 'Nota de crédito: ' || trim(p_motivo), 'GLB', 1, v_orig.subtotal);

  return v_id;
end;
$$;

-- ================================================================
-- 9. RPCs DE COBRANZAS Y PAGOS
-- ================================================================
create or replace function public.registrar_cobro_comprobante(
  p_comprobante_id uuid,
  p_monto numeric,
  p_fecha date default current_date,
  p_medio_pago text default 'TRANSFERENCIA',
  p_referencia text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_c public.comprobantes%rowtype;
  v_cobrado numeric(14,2);
  v_id uuid;
begin
  if not public.puede_gestionar_finanzas() then
    raise exception 'No tienes permiso para registrar cobros.';
  end if;
  if p_monto is null or p_monto <= 0 then
    raise exception 'El monto del cobro debe ser mayor a cero.';
  end if;

  select * into v_c
  from public.comprobantes
  where id = p_comprobante_id and deleted_at is null
  for update;
  if not found then raise exception 'Comprobante no encontrado.'; end if;
  if v_c.estado <> 'EMITIDA' then
    raise exception 'Solo se puede cobrar un comprobante emitido.';
  end if;

  select coalesce(sum(monto), 0) into v_cobrado
  from public.cobros_comprobante
  where comprobante_id = p_comprobante_id and deleted_at is null;

  if p_monto > (v_c.neto_pagar - v_cobrado) then
    raise exception 'El cobro supera el saldo pendiente del comprobante.';
  end if;

  insert into public.cobros_comprobante (
    comprobante_id, fecha, monto, medio_pago, referencia
  )
  values (p_comprobante_id, coalesce(p_fecha, current_date), p_monto, p_medio_pago, p_referencia)
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.registrar_pago_cuenta_pagar(
  p_cuenta_id uuid,
  p_monto numeric,
  p_fecha date default current_date,
  p_medio_pago text default 'TRANSFERENCIA',
  p_referencia text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_c public.cuentas_por_pagar%rowtype;
  v_pagado numeric(14,2);
  v_nuevo numeric(14,2);
  v_id uuid;
begin
  if not public.puede_gestionar_finanzas() then
    raise exception 'No tienes permiso para registrar pagos.';
  end if;
  if p_monto is null or p_monto <= 0 then
    raise exception 'El monto del pago debe ser mayor a cero.';
  end if;

  select * into v_c
  from public.cuentas_por_pagar
  where id = p_cuenta_id and deleted_at is null
  for update;
  if not found then raise exception 'Cuenta por pagar no encontrada.'; end if;
  if v_c.estado = 'ANULADA' then
    raise exception 'La cuenta por pagar está anulada.';
  end if;

  select coalesce(sum(monto), 0) into v_pagado
  from public.pagos_cuenta_pagar
  where cuenta_por_pagar_id = p_cuenta_id and estado = 'PAGADO' and deleted_at is null;

  if p_monto > (v_c.neto_pagar - v_pagado) then
    raise exception 'El pago supera el saldo pendiente de la cuenta.';
  end if;

  insert into public.pagos_cuenta_pagar (
    cuenta_por_pagar_id, fecha_pago, monto, medio_pago, referencia, estado
  )
  values (p_cuenta_id, coalesce(p_fecha, current_date), p_monto, p_medio_pago, p_referencia, 'PAGADO')
  returning id into v_id;

  v_nuevo := v_pagado + p_monto;
  update public.cuentas_por_pagar
  set estado = case when v_nuevo >= neto_pagar then 'PAGADA' else 'PARCIAL' end
  where id = p_cuenta_id;

  return v_id;
end;
$$;

-- ================================================================
-- 10. RPCs DE CAJA CHICA
-- ================================================================
create or replace function public.aprobar_gasto_caja_chica(
  p_movimiento_id uuid,
  p_observacion text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.puede_aprobar_finanzas() then
    raise exception 'Solo Gerencia puede aprobar gastos de caja chica.';
  end if;

  update public.caja_chica_movimientos
  set estado = 'APROBADO',
      aprobado_por = auth.uid(),
      aprobado_en = now(),
      observacion = coalesce(p_observacion, observacion)
  where id = p_movimiento_id
    and estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO')
    and deleted_at is null;

  if not found then
    raise exception 'El gasto no está pendiente de aprobación.';
  end if;
end;
$$;

create or replace function public.crear_rendicion_caja_chica(
  p_caja_id uuid,
  p_periodo_inicio date,
  p_periodo_fin date,
  p_monto_reposicion numeric default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_gastos numeric(14,2);
  v_id uuid;
begin
  if not public.puede_gestionar_finanzas() then
    raise exception 'No tienes permiso para rendir caja chica.';
  end if;
  if p_periodo_fin < p_periodo_inicio then
    raise exception 'El periodo de rendición no es válido.';
  end if;

  select coalesce(sum(monto), 0) into v_gastos
  from public.caja_chica_movimientos
  where caja_id = p_caja_id
    and tipo = 'GASTO'
    and estado = 'APROBADO'
    and fecha between p_periodo_inicio and p_periodo_fin
    and deleted_at is null;

  insert into public.caja_chica_rendiciones (
    caja_id, periodo_inicio, periodo_fin, monto_gastos, monto_reposicion, estado
  )
  values (
    p_caja_id, p_periodo_inicio, p_periodo_fin, v_gastos,
    coalesce(p_monto_reposicion, v_gastos), 'EN_REVISION'
  )
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.aprobar_rendicion_caja_chica(
  p_rendicion_id uuid,
  p_observacion text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_r public.caja_chica_rendiciones%rowtype;
  v_caja public.cajas_chicas%rowtype;
begin
  if not public.puede_aprobar_finanzas() then
    raise exception 'Solo Gerencia puede aprobar rendiciones de caja chica.';
  end if;

  select * into v_r
  from public.caja_chica_rendiciones
  where id = p_rendicion_id and deleted_at is null
  for update;
  if not found then raise exception 'Rendición no encontrada.'; end if;
  if v_r.estado not in ('BORRADOR', 'EN_REVISION', 'OBSERVADA') then
    raise exception 'La rendición ya fue procesada.';
  end if;

  select * into v_caja from public.cajas_chicas where id = v_r.caja_id;

  update public.caja_chica_rendiciones
  set estado = 'APROBADA',
      aprobado_por = auth.uid(),
      aprobado_en = now(),
      observacion = coalesce(p_observacion, observacion)
  where id = p_rendicion_id;

  if v_r.monto_reposicion > 0 then
    insert into public.caja_chica_movimientos (
      caja_id, fecha, tipo, categoria, descripcion, monto, centro_costo_id, estado, aprobado_por, aprobado_en
    )
    values (
      v_r.caja_id, current_date, 'REPOSICION', 'REPOSICION',
      'Reposición de fondo por rendición aprobada', v_r.monto_reposicion,
      v_caja.obra_id, 'APROBADO', auth.uid(), now()
    );
  end if;
end;
$$;

-- ================================================================
-- 11. VISTAS DE GESTIÓN
-- ================================================================
create or replace view public.vw_cuentas_por_cobrar as
select
  c.id,
  c.serie,
  c.numero,
  c.tipo,
  c.origen,
  c.fecha_emision,
  c.fecha_vencimiento,
  c.cliente_id,
  coalesce(cl.company_name, cl.full_name) as cliente,
  c.obra_id,
  p.title as obra,
  c.moneda,
  c.total,
  c.detraccion_monto,
  c.retencion_monto,
  c.neto_pagar,
  coalesce(sum(cob.monto) filter (where cob.deleted_at is null), 0) as cobrado,
  c.neto_pagar - coalesce(sum(cob.monto) filter (where cob.deleted_at is null), 0) as saldo,
  greatest(current_date - c.fecha_vencimiento, 0) as dias_vencido,
  case
    when c.estado = 'ANULADA' then 'ANULADA'
    when c.estado = 'PENDIENTE_EMISION' then 'POR_EMITIR'
    when c.neto_pagar - coalesce(sum(cob.monto) filter (where cob.deleted_at is null), 0) <= 0 then 'COBRADA'
    when c.fecha_vencimiento is not null and c.fecha_vencimiento < current_date then 'VENCIDA'
    else 'PENDIENTE'
  end as estado_cobranza,
  c.estado
from public.comprobantes c
join public.clients cl on cl.id = c.cliente_id
left join public.projects p on p.id = c.obra_id
left join public.cobros_comprobante cob on cob.comprobante_id = c.id
where c.deleted_at is null
  and c.tipo in ('FACTURA', 'BOLETA')
group by c.id, cl.company_name, cl.full_name, p.title;

grant select on public.vw_cuentas_por_cobrar to authenticated;

create or replace view public.vw_cuentas_por_pagar as
select
  cp.id,
  cp.proveedor_id,
  pr.razon_social as proveedor,
  cp.obra_id,
  p.title as obra,
  cp.origen,
  cp.origen_id,
  cp.numero_factura,
  cp.fecha_emision,
  cp.fecha_vencimiento,
  cp.fecha_programada_pago,
  cp.moneda,
  cp.subtotal,
  cp.igv,
  cp.total,
  cp.detraccion,
  cp.neto_pagar,
  coalesce(sum(pg.monto) filter (where pg.estado = 'PAGADO' and pg.deleted_at is null), 0) as pagado,
  cp.neto_pagar - coalesce(sum(pg.monto) filter (where pg.estado = 'PAGADO' and pg.deleted_at is null), 0) as saldo,
  greatest(current_date - cp.fecha_vencimiento, 0) as dias_vencido,
  case
    when cp.estado = 'ANULADA' then 'ANULADA'
    when cp.neto_pagar - coalesce(sum(pg.monto) filter (where pg.estado = 'PAGADO' and pg.deleted_at is null), 0) <= 0 then 'PAGADA'
    when cp.fecha_vencimiento is not null and cp.fecha_vencimiento < current_date then 'VENCIDA'
    else 'PENDIENTE'
  end as estado_pago,
  cp.estado
from public.cuentas_por_pagar cp
join public.proveedores pr on pr.id = cp.proveedor_id
left join public.projects p on p.id = cp.obra_id
left join public.pagos_cuenta_pagar pg on pg.cuenta_por_pagar_id = cp.id
where cp.deleted_at is null
group by cp.id, pr.razon_social, p.title;

grant select on public.vw_cuentas_por_pagar to authenticated;

create or replace view public.vw_caja_chica_resumen as
select
  cc.id,
  cc.obra_id,
  p.title as obra,
  cc.responsable_id,
  s.full_name as responsable,
  cc.fondo_asignado,
  cc.moneda,
  cc.estado,
  coalesce(sum(m.monto) filter (where m.tipo = 'GASTO' and m.estado = 'APROBADO' and m.deleted_at is null), 0) as gastos_aprobados,
  coalesce(sum(m.monto) filter (where m.tipo = 'REPOSICION' and m.estado = 'APROBADO' and m.deleted_at is null), 0) as reposiciones,
  cc.fondo_asignado
    + coalesce(sum(m.monto) filter (where m.tipo = 'REPOSICION' and m.estado = 'APROBADO' and m.deleted_at is null), 0)
    - coalesce(sum(m.monto) filter (where m.tipo = 'GASTO' and m.estado = 'APROBADO' and m.deleted_at is null), 0) as saldo,
  count(m.id) filter (where m.estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO') and m.deleted_at is null) as pendientes,
  max(m.fecha) as ultimo_movimiento
from public.cajas_chicas cc
join public.projects p on p.id = cc.obra_id
left join public.staff_profiles s on s.id = cc.responsable_id
left join public.caja_chica_movimientos m on m.caja_id = cc.id
where cc.deleted_at is null
group by cc.id, p.title, s.full_name;

grant select on public.vw_caja_chica_resumen to authenticated;

create or replace view public.vw_igv_mensual as
with ventas as (
  select
    to_char(date_trunc('month', fecha_emision), 'YYYY-MM') as periodo,
    sum(subtotal) as base,
    sum(igv) as igv
  from public.comprobantes
  where estado = 'EMITIDA'
    and tipo in ('FACTURA', 'BOLETA')
    and deleted_at is null
  group by 1
),
compras as (
  select
    to_char(date_trunc('month', fecha_emision), 'YYYY-MM') as periodo,
    sum(subtotal) as base,
    sum(igv) as igv
  from public.cuentas_por_pagar
  where estado <> 'ANULADA'
    and deleted_at is null
  group by 1
),
periodos as (
  select periodo from ventas
  union
  select periodo from compras
)
select
  p.periodo,
  coalesce(v.base, 0) as ventas_base,
  coalesce(v.igv, 0) as igv_ventas,
  coalesce(c.base, 0) as compras_base,
  coalesce(c.igv, 0) as igv_compras,
  coalesce(v.igv, 0) - coalesce(c.igv, 0) as igv_resultado
from periodos p
left join ventas v on v.periodo = p.periodo
left join compras c on c.periodo = p.periodo
order by p.periodo desc;

grant select on public.vw_igv_mensual to authenticated;

create or replace view public.vw_sencico_mensual as
select
  to_char(date_trunc('month', c.fecha_emision), 'YYYY-MM') as periodo,
  sum(c.subtotal) as ingresos_construccion,
  coalesce((select sencico_tasa from public.parametros where id = 1), 0.002) as tasa,
  round(sum(c.subtotal) * coalesce((select sencico_tasa from public.parametros where id = 1), 0.002), 2) as sencico
from public.comprobantes c
where c.estado = 'EMITIDA'
  and c.tipo in ('FACTURA', 'BOLETA')
  and c.obra_id is not null
  and c.deleted_at is null
group by 1
order by 1 desc;

grant select on public.vw_sencico_mensual to authenticated;

create or replace view public.vw_rentabilidad_obra as
with costos as (
  select
    obra_id,
    sum(monto) filter (where categoria in ('MATERIAL', 'MATERIALES')) as materiales,
    sum(monto) filter (where categoria = 'MANO_OBRA') as mano_obra,
    sum(monto) filter (where categoria = 'MAQUINARIA') as maquinaria,
    sum(monto) filter (where categoria in ('SUBCONTRATO', 'SUBCONTRATOS')) as subcontratos,
    sum(monto) filter (where categoria not in ('MATERIAL', 'MATERIALES', 'MANO_OBRA', 'MAQUINARIA', 'SUBCONTRATO', 'SUBCONTRATOS')) as gastos_generales,
    sum(monto) as total_costos
  from public.costos_obra
  where deleted_at is null
  group by obra_id
),
ingresos as (
  select
    obra_id,
    sum(subtotal) as facturado
  from public.comprobantes
  where estado = 'EMITIDA'
    and tipo in ('FACTURA', 'BOLETA')
    and obra_id is not null
    and deleted_at is null
  group by obra_id
),
valorizado as (
  select
    obra_id,
    sum(subtotal) as valorizado
  from public.valorizaciones
  where estado in ('APROBADO', 'PUBLICADO')
    and deleted_at is null
  group by obra_id
)
select
  p.id as obra_id,
  p.project_code,
  p.title,
  p.status,
  p.estado,
  p.progress,
  coalesce(i.facturado, 0) as facturado,
  coalesce(v.valorizado, 0) as valorizado,
  coalesce(c.materiales, 0) as materiales,
  coalesce(c.mano_obra, 0) as mano_obra,
  coalesce(c.maquinaria, 0) as maquinaria,
  coalesce(c.subcontratos, 0) as subcontratos,
  coalesce(c.gastos_generales, 0) as gastos_generales,
  coalesce(c.total_costos, 0) as total_costos,
  coalesce(i.facturado, 0) - coalesce(c.total_costos, 0) as margen_real,
  case
    when coalesce(i.facturado, 0) > 0
      then round((coalesce(i.facturado, 0) - coalesce(c.total_costos, 0)) / i.facturado * 100, 2)
    else null
  end as margen_real_pct,
  b.subtotal as presupuesto_subtotal,
  b.total as presupuesto_total,
  b.utilidad as utilidad_presupuestada,
  case
    when coalesce(b.subtotal, 0) > 0 then round(b.utilidad / b.subtotal * 100, 2)
    else null
  end as margen_presupuestado_pct,
  case
    when coalesce(i.facturado, 0) > 0 and coalesce(b.subtotal, 0) > 0
      then round(
        ((coalesce(i.facturado, 0) - coalesce(c.total_costos, 0)) / i.facturado * 100)
        - (b.utilidad / b.subtotal * 100), 2
      )
    else null
  end as desvio_margen_pct
from public.projects p
left join costos c on c.obra_id = p.id
left join ingresos i on i.obra_id = p.id
left join valorizado v on v.obra_id = p.id
left join lateral (
  select pr.subtotal, pr.total, pr.utilidad
  from public.presupuestos pr
  where pr.obra_id = p.id
    and pr.tipo = 'CONTRACTUAL'
    and pr.estado in ('CONGELADO', 'PUBLICADO')
    and pr.deleted_at is null
  order by pr.revision desc
  limit 1
) b on true
where p.deleted_at is null;

grant select on public.vw_rentabilidad_obra to authenticated;

create or replace view public.vw_dashboard_finanzas as
select
  (select count(*) from public.aprobaciones where estado = 'EN_REVISION') as aprobaciones_pendientes,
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
  ) as comprobantes_por_emitir;

grant select on public.vw_dashboard_finanzas to authenticated;

-- ================================================================
-- 12. RLS
-- ================================================================
alter table public.configuracion_facturacion enable row level security;
alter table public.comprobantes enable row level security;
alter table public.comprobante_items enable row level security;
alter table public.cobros_comprobante enable row level security;
alter table public.constancias_detraccion enable row level security;
alter table public.pagos_cuenta_pagar enable row level security;
alter table public.cajas_chicas enable row level security;
alter table public.caja_chica_movimientos enable row level security;
alter table public.caja_chica_rendiciones enable row level security;

drop policy if exists configuracion_facturacion_select on public.configuracion_facturacion;
create policy configuracion_facturacion_select on public.configuracion_facturacion
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists configuracion_facturacion_all on public.configuracion_facturacion;
create policy configuracion_facturacion_all on public.configuracion_facturacion
  for all to authenticated
  using (public.puede_aprobar_finanzas())
  with check (public.puede_aprobar_finanzas());

drop policy if exists comprobantes_select on public.comprobantes;
create policy comprobantes_select on public.comprobantes
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists comprobantes_insert on public.comprobantes;
create policy comprobantes_insert on public.comprobantes
  for insert to authenticated with check (public.puede_gestionar_finanzas());

drop policy if exists comprobantes_update on public.comprobantes;
create policy comprobantes_update on public.comprobantes
  for update to authenticated
  using (public.puede_aprobar_finanzas())
  with check (public.puede_aprobar_finanzas());

drop policy if exists comprobante_items_select on public.comprobante_items;
create policy comprobante_items_select on public.comprobante_items
  for select to authenticated
  using (exists (
    select 1 from public.comprobantes c
    where c.id = comprobante_id and public.puede_ver_finanzas()
  ));

drop policy if exists comprobante_items_write on public.comprobante_items;
create policy comprobante_items_write on public.comprobante_items
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists cobros_comprobante_select on public.cobros_comprobante;
create policy cobros_comprobante_select on public.cobros_comprobante
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists cobros_comprobante_write on public.cobros_comprobante;
create policy cobros_comprobante_write on public.cobros_comprobante
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists constancias_detraccion_select on public.constancias_detraccion;
create policy constancias_detraccion_select on public.constancias_detraccion
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists constancias_detraccion_write on public.constancias_detraccion;
create policy constancias_detraccion_write on public.constancias_detraccion
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists pagos_cuenta_pagar_select on public.pagos_cuenta_pagar;
create policy pagos_cuenta_pagar_select on public.pagos_cuenta_pagar
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists pagos_cuenta_pagar_write on public.pagos_cuenta_pagar;
create policy pagos_cuenta_pagar_write on public.pagos_cuenta_pagar
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists cajas_chicas_select on public.cajas_chicas;
create policy cajas_chicas_select on public.cajas_chicas
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists cajas_chicas_write on public.cajas_chicas;
create policy cajas_chicas_write on public.cajas_chicas
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists caja_chica_movimientos_select on public.caja_chica_movimientos;
create policy caja_chica_movimientos_select on public.caja_chica_movimientos
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists caja_chica_movimientos_insert on public.caja_chica_movimientos;
create policy caja_chica_movimientos_insert on public.caja_chica_movimientos
  for insert to authenticated with check (public.puede_gestionar_finanzas());

drop policy if exists caja_chica_movimientos_update on public.caja_chica_movimientos;
create policy caja_chica_movimientos_update on public.caja_chica_movimientos
  for update to authenticated
  using (
    public.puede_gestionar_finanzas()
    and estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO')
  )
  with check (
    public.puede_gestionar_finanzas()
    and estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'ANULADO')
  );

drop policy if exists caja_chica_rendiciones_select on public.caja_chica_rendiciones;
create policy caja_chica_rendiciones_select on public.caja_chica_rendiciones
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists caja_chica_rendiciones_insert on public.caja_chica_rendiciones;
create policy caja_chica_rendiciones_insert on public.caja_chica_rendiciones
  for insert to authenticated with check (public.puede_gestionar_finanzas());

drop policy if exists caja_chica_rendiciones_update on public.caja_chica_rendiciones;
create policy caja_chica_rendiciones_update on public.caja_chica_rendiciones
  for update to authenticated
  using (
    public.puede_gestionar_finanzas()
    and estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADA')
  )
  with check (
    public.puede_gestionar_finanzas()
    and estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADA', 'ANULADA')
  );

-- ================================================================
-- 13. GRANTS
-- ================================================================
grant select, insert, update, delete on public.configuracion_facturacion to authenticated;
grant select, insert, update, delete on public.comprobantes to authenticated;
grant select, insert, update, delete on public.comprobante_items to authenticated;
grant select, insert, update, delete on public.cobros_comprobante to authenticated;
grant select, insert, update, delete on public.constancias_detraccion to authenticated;
grant select, insert, update, delete on public.pagos_cuenta_pagar to authenticated;
grant select, insert, update, delete on public.cajas_chicas to authenticated;
grant select, insert, update, delete on public.caja_chica_movimientos to authenticated;
grant select, insert, update, delete on public.caja_chica_rendiciones to authenticated;

revoke execute on function public.puede_ver_finanzas() from public, anon;
revoke execute on function public.puede_gestionar_finanzas() from public, anon;
revoke execute on function public.puede_aprobar_finanzas() from public, anon;
revoke execute on function public.crear_comprobante_desde_valorizacion(bigint, text, text) from public, anon;
revoke execute on function public.crear_comprobante_desde_alquiler(bigint, text, text) from public, anon;
revoke execute on function public.anular_comprobante(uuid, text) from public, anon;
revoke execute on function public.crear_nota_credito(uuid, text, text) from public, anon;
revoke execute on function public.registrar_cobro_comprobante(uuid, numeric, date, text, text) from public, anon;
revoke execute on function public.registrar_pago_cuenta_pagar(uuid, numeric, date, text, text) from public, anon;
revoke execute on function public.aprobar_gasto_caja_chica(uuid, text) from public, anon;
revoke execute on function public.crear_rendicion_caja_chica(uuid, date, date, numeric) from public, anon;
revoke execute on function public.aprobar_rendicion_caja_chica(uuid, text) from public, anon;

grant execute on function public.puede_ver_finanzas() to authenticated;
grant execute on function public.puede_gestionar_finanzas() to authenticated;
grant execute on function public.puede_aprobar_finanzas() to authenticated;
grant execute on function public.crear_comprobante_desde_valorizacion(bigint, text, text) to authenticated;
grant execute on function public.crear_comprobante_desde_alquiler(bigint, text, text) to authenticated;
grant execute on function public.anular_comprobante(uuid, text) to authenticated;
grant execute on function public.crear_nota_credito(uuid, text, text) to authenticated;
grant execute on function public.registrar_cobro_comprobante(uuid, numeric, date, text, text) to authenticated;
grant execute on function public.registrar_pago_cuenta_pagar(uuid, numeric, date, text, text) to authenticated;
grant execute on function public.aprobar_gasto_caja_chica(uuid, text) to authenticated;
grant execute on function public.crear_rendicion_caja_chica(uuid, date, date, numeric) to authenticated;
grant execute on function public.aprobar_rendicion_caja_chica(uuid, text) to authenticated;

-- ================================================================
-- 14. STORAGE
-- ================================================================
insert into storage.buckets (id, name, public)
values ('comprobantes', 'comprobantes', false)
on conflict (id) do update set public = false;

insert into storage.buckets (id, name, public)
values ('caja-chica', 'caja-chica', false)
on conflict (id) do update set public = false;

drop policy if exists comprobantes_storage_select on storage.objects;
create policy comprobantes_storage_select on storage.objects
  for select to authenticated
  using (bucket_id = 'comprobantes' and public.puede_ver_finanzas());

drop policy if exists comprobantes_storage_insert on storage.objects;
create policy comprobantes_storage_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'comprobantes' and public.puede_gestionar_finanzas());

drop policy if exists comprobantes_storage_update on storage.objects;
create policy comprobantes_storage_update on storage.objects
  for update to authenticated
  using (bucket_id = 'comprobantes' and public.puede_gestionar_finanzas());

drop policy if exists comprobantes_storage_delete on storage.objects;
create policy comprobantes_storage_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'comprobantes' and public.puede_gestionar_finanzas());

drop policy if exists caja_chica_storage_select on storage.objects;
create policy caja_chica_storage_select on storage.objects
  for select to authenticated
  using (bucket_id = 'caja-chica' and public.puede_ver_finanzas());

drop policy if exists caja_chica_storage_insert on storage.objects;
create policy caja_chica_storage_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'caja-chica' and public.puede_gestionar_finanzas());

drop policy if exists caja_chica_storage_update on storage.objects;
create policy caja_chica_storage_update on storage.objects
  for update to authenticated
  using (bucket_id = 'caja-chica' and public.puede_gestionar_finanzas());

drop policy if exists caja_chica_storage_delete on storage.objects;
create policy caja_chica_storage_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'caja-chica' and public.puede_gestionar_finanzas());

-- ================================================================
-- 15. SEEDS
-- ================================================================
insert into public.detraccion_tipos (codigo, descripcion, porcentaje, monto_minimo, activo)
values
  ('CONSTRUCCION', 'Contratos de construcción', 0.0400, 700.00, true),
  ('ARRENDAMIENTO_BIENES', 'Arrendamiento de bienes', 0.1000, 700.00, true),
  ('DEMAS_SERVICIOS', 'Demás servicios gravados con IGV', 0.1200, 700.00, true)
on conflict (codigo) do update
  set descripcion = excluded.descripcion,
      porcentaje = excluded.porcentaje,
      monto_minimo = excluded.monto_minimo,
      activo = true;

insert into public.series_comprobantes (tipo, serie, correlativo_actual, ambiente, activo)
values
  ('factura', 'F001', 0, 'beta', true),
  ('boleta', 'B001', 0, 'beta', true),
  ('nota_credito', 'FC01', 0, 'beta', true),
  ('nota_debito', 'FD01', 0, 'beta', true)
on conflict (tipo, serie, ambiente) do update set activo = true;

-- ================================================================
-- 16. AUDITORÍA Y SINCRONIZACIÓN
-- ================================================================
do $$
declare
  t text;
  tablas text[] := array[
    'configuracion_facturacion', 'comprobantes', 'comprobante_items',
    'cobros_comprobante', 'constancias_detraccion', 'pagos_cuenta_pagar',
    'cajas_chicas', 'caja_chica_movimientos', 'caja_chica_rendiciones'
  ];
  tablas_touch text[] := array[
    'configuracion_facturacion', 'comprobantes', 'cobros_comprobante',
    'constancias_detraccion', 'pagos_cuenta_pagar', 'cajas_chicas',
    'caja_chica_movimientos', 'caja_chica_rendiciones'
  ];
begin
  foreach t in array tablas loop
    execute format('drop trigger if exists %I on public.%I', 'audit_' || t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.audit_trigger()', 'audit_' || t, t);
  end loop;

  foreach t in array tablas_touch loop
    execute format('drop trigger if exists %I on public.%I', 'touch_' || t, t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_sync_row()', 'touch_' || t, t);
  end loop;
end $$;

commit;

-- ============================================================================
-- PASO 13/14: complementos_parte10.sql
-- ============================================================================

-- AIC BIM · Parte 10 de 10
-- Notificaciones, catálogo de servicios, visor documental, subcontratos,
-- cartas fianza, licencias de obra y cierre de obra / proyecto.
--
-- Depende de: configuracion_sync.sql, roles_permisos_aprobacion.sql,
-- consultoria_bim.sql, obras_civiles.sql, maquinaria_equipos.sql,
-- logistica_personal.sql y finanzas_reportes.sql.
--
-- Ejecutar después de las migraciones anteriores. Es idempotente.

begin;

-- ================================================================
-- 0. PERMISOS DE LOS NUEVOS MÓDULOS
-- ================================================================
do $$
declare
  m text;
  a text;
  modulos text[] := array[
    'servicio', 'subcontrato', 'subcontrato_valorizacion', 'garantia',
    'licencia', 'notificacion', 'cierre'
  ];
  acciones text[] := array['crear', 'leer', 'editar', 'enviar', 'aprobar', 'publicar', 'anular', 'ver', 'lote'];
  etiquetas jsonb := '{
    "crear":"Crear","leer":"Leer","editar":"Editar","enviar":"Enviar a revisión",
    "aprobar":"Aprobar","publicar":"Publicar","anular":"Anular","ver":"Ver","lote":"Operar en lote"
  }'::jsonb;
begin
  foreach m in array modulos loop
    foreach a in array acciones loop
      insert into public.permisos (codigo, modulo, accion, descripcion)
      values (m || '.' || a, m, a, etiquetas ->> a)
      on conflict (codigo) do nothing;
    end loop;
  end loop;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'GER', codigo from public.permisos
  where modulo = any(modulos)
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'ADM', codigo from public.permisos
  where codigo = any(array[
    'servicio.crear', 'servicio.leer', 'servicio.editar', 'servicio.ver',
    'subcontrato.leer', 'subcontrato.ver',
    'subcontrato_valorizacion.leer', 'subcontrato_valorizacion.ver',
    'garantia.crear', 'garantia.leer', 'garantia.editar', 'garantia.anular', 'garantia.ver',
    'licencia.crear', 'licencia.leer', 'licencia.editar', 'licencia.ver',
    'notificacion.leer', 'notificacion.editar', 'notificacion.ver',
    'cierre.leer', 'cierre.ver'
  ])
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'ING', codigo from public.permisos
  where codigo = any(array[
    'servicio.leer', 'servicio.ver',
    'subcontrato.leer', 'subcontrato.ver',
    'licencia.leer', 'licencia.ver',
    'notificacion.leer', 'notificacion.ver',
    'cierre.leer', 'cierre.ver'
  ])
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'RES', codigo from public.permisos
  where codigo = any(array[
    'servicio.leer', 'servicio.ver',
    'subcontrato.crear', 'subcontrato.leer', 'subcontrato.editar', 'subcontrato.enviar', 'subcontrato.ver',
    'subcontrato_valorizacion.crear', 'subcontrato_valorizacion.leer',
    'subcontrato_valorizacion.editar', 'subcontrato_valorizacion.enviar',
    'subcontrato_valorizacion.ver',
    'licencia.crear', 'licencia.leer', 'licencia.editar', 'licencia.ver',
    'notificacion.leer', 'notificacion.ver',
    'cierre.crear', 'cierre.leer', 'cierre.editar', 'cierre.enviar', 'cierre.ver'
  ])
  on conflict do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'CLI', codigo from public.permisos
  where codigo = any(array['notificacion.leer', 'notificacion.ver'])
  on conflict do nothing;
end $$;

-- ================================================================
-- 1. NOTIFICACIONES Y PREFERENCIAS
-- ================================================================
alter table public.configuracion_empresa
  add column if not exists notificaciones_email_habilitadas boolean not null default false;

alter table public.notificaciones
  add column if not exists evento text;
alter table public.notificaciones
  add column if not exists por_correo boolean not null default false;
alter table public.notificaciones
  add column if not exists correo_enviado_en timestamptz;

create index if not exists idx_notificaciones_evento
  on public.notificaciones (evento, fecha desc);
create index if not exists idx_notificaciones_pendiente_correo
  on public.notificaciones (por_correo, correo_enviado_en)
  where por_correo and correo_enviado_en is null;

create table if not exists public.preferencias_notificacion (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references auth.users(id) on delete cascade,
  evento text not null,
  en_app boolean not null default true,
  por_correo boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (usuario_id, evento)
);

create index if not exists idx_preferencias_notificacion_usuario
  on public.preferencias_notificacion (usuario_id, evento);

-- Usuarios activos que pertenecen a uno de los roles indicados.
create or replace function public.usuarios_por_rol(p_roles text[])
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select distinct u.usuario_id
  from public.usuario_rol u
  where u.activo and u.rol_codigo = any(p_roles)

  union

  select distinct s.id
  from public.staff_profiles s
  where not exists (
    select 1 from public.usuario_rol u
    where u.usuario_id = s.id and u.activo
  )
  and (
    ('GER' = any(p_roles) and s.role in ('admin', 'gerencia'))
    or ('ADM' = any(p_roles) and s.role = 'admin')
    or ('ING' = any(p_roles) and s.role in ('coordinador', 'especialista_bim'))
    or ('RES' = any(p_roles) and s.role in ('residente_obra', 'supervisor'))
  );
$$;

create or replace function public.prefiere_notificacion_app(p_usuario_id uuid, p_evento text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select p.en_app
    from public.preferencias_notificacion p
    where p.usuario_id = p_usuario_id and p.evento = p_evento
  ), true);
$$;

create or replace function public.prefiere_notificacion_correo(p_usuario_id uuid, p_evento text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select p.por_correo
    from public.preferencias_notificacion p
    where p.usuario_id = p_usuario_id and p.evento = p_evento
  ), false)
  and coalesce((
    select c.notificaciones_email_habilitadas
    from public.configuracion_empresa c
    where c.id = 1
  ), false);
$$;

create or replace function public.notificacion_reciente(
  p_evento text,
  p_entidad text,
  p_entidad_id text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.notificaciones n
    where n.tipo = p_evento
      and n.entidad = p_entidad
      and n.entidad_id = p_entidad_id
      and n.fecha >= date_trunc('day', now())
  );
$$;

create or replace function public.notificar_evento(
  p_evento text,
  p_entidad text,
  p_entidad_id text,
  p_titulo text,
  p_mensaje text,
  p_roles text[] default array[]::text[],
  p_autor_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_destinatario uuid;
  v_total integer := 0;
begin
  for v_destinatario in
    select distinct destinatario
    from (
      select public.usuarios_por_rol(coalesce(p_roles, array[]::text[])) as destinatario
      union
      select p_autor_id where p_autor_id is not null
    ) d
    where destinatario is not null
  loop
    if public.prefiere_notificacion_app(v_destinatario, p_evento) then
      insert into public.notificaciones
        (usuario_id, tipo, evento, titulo, mensaje, entidad, entidad_id, por_correo)
      values
        (v_destinatario, p_evento, p_evento, p_titulo, p_mensaje, p_entidad, p_entidad_id,
         public.prefiere_notificacion_correo(v_destinatario, p_evento));
      v_total := v_total + 1;
    end if;
  end loop;

  return v_total;
end;
$$;

create or replace function public.notificar_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_titulo text;
begin
  v_titulo := coalesce(new.titulo, initcap(replace(new.entidad, '_', ' ')) || ' ' || new.entidad_id);

  if tg_op = 'INSERT' and new.estado = 'EN_REVISION' then
    perform public.notificar_evento(
      'documento.enviado_revision',
      new.entidad,
      new.entidad_id,
      'Documento enviado a revisión',
      v_titulo || ' requiere revisión de Gerencia.',
      array['GER'],
      new.solicitado_por
    );
  elsif tg_op = 'UPDATE' and new.estado is distinct from old.estado then
    if new.estado = 'EN_REVISION' then
      perform public.notificar_evento(
        'documento.enviado_revision',
        new.entidad,
        new.entidad_id,
        'Documento enviado a revisión',
        v_titulo || ' requiere revisión de Gerencia.',
        array['GER'],
        new.solicitado_por
      );
    elsif new.estado = 'OBSERVADO' then
      perform public.notificar_evento(
        'documento.observado',
        new.entidad,
        new.entidad_id,
        'Documento observado',
        v_titulo || ' fue observado. Revisa las observaciones y vuelve a enviarlo.',
        array[]::text[],
        new.solicitado_por
      );
    elsif new.estado = 'APROBADO' then
      perform public.notificar_evento(
        'documento.aprobado',
        new.entidad,
        new.entidad_id,
        'Documento aprobado',
        v_titulo || ' fue aprobado.',
        array[]::text[],
        new.solicitado_por
      );
    elsif new.estado = 'PUBLICADO' then
      perform public.notificar_evento(
        'documento.publicado',
        new.entidad,
        new.entidad_id,
        'Documento publicado',
        v_titulo || ' fue publicado para el cliente.',
        array[]::text[],
        new.solicitado_por
      );
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists notificar_aprobacion on public.aprobaciones;
create trigger notificar_aprobacion
  after insert or update on public.aprobaciones
  for each row execute function public.notificar_aprobacion();

create or replace function public.notificar_publicacion_vista()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_autor uuid;
begin
  if new.visto_por_cliente_en is not null
     and old.visto_por_cliente_en is null then
    select solicitado_por into v_autor
    from public.aprobaciones
    where id = new.aprobacion_id;

    perform public.notificar_evento(
      'portal.visto',
      'publicacion',
      new.id::text,
      'El cliente vio la publicación',
      coalesce(new.titulo, 'Una publicación') || ' fue vista por el cliente.',
      array['GER'],
      v_autor
    );
  end if;

  return new;
end;
$$;

drop trigger if exists notificar_publicacion_vista on public.publicaciones;
create trigger notificar_publicacion_vista
  after update of visto_por_cliente_en on public.publicaciones
  for each row execute function public.notificar_publicacion_vista();

create or replace function public.notificar_respuesta_cliente()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_autor uuid;
  v_entidad text;
  v_id text;
  v_estado text;
  v_evento text;
  v_titulo text;
begin
  v_entidad := tg_table_name;
  v_id := new.id::text;
  v_estado := new.cliente_estado;

  if v_estado is not distinct from old.cliente_estado then
    return new;
  end if;
  if v_estado not in ('CONFORME', 'OBSERVADO') then
    return new;
  end if;

  if tg_table_name = 'valorizaciones' then
    select solicitado_por into v_autor
    from public.aprobaciones
    where id = new.aprobacion_id;
    v_titulo := 'Valorización ' || new.numero::text;
  else
    v_autor := new.created_by;
    v_titulo := 'Entregable';
  end if;

  v_evento := case v_estado
    when 'CONFORME' then 'portal.conforme'
    else 'portal.observado'
  end;

  perform public.notificar_evento(
    v_evento,
    v_entidad,
    v_id,
    case v_estado when 'CONFORME' then 'El cliente dio conformidad' else 'El cliente observó' end,
    v_titulo || case v_estado
      when 'CONFORME' then ' fue aceptado por el cliente.'
      else ' recibió observaciones del cliente.'
    end,
    array['GER'],
    v_autor
  );

  return new;
end;
$$;

drop trigger if exists notificar_valorizacion_cliente on public.valorizaciones;
create trigger notificar_valorizacion_cliente
  after update of cliente_estado on public.valorizaciones
  for each row execute function public.notificar_respuesta_cliente();

drop trigger if exists notificar_entregable_cliente on public.entregable_revisiones;
create trigger notificar_entregable_cliente
  after update of cliente_estado on public.entregable_revisiones
  for each row execute function public.notificar_respuesta_cliente();

create or replace function public.notificar_conflicto_sync()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.notificar_evento(
    'sync.conflicto',
    'sync_conflicto',
    new.id::text,
    'Conflicto de sincronización',
    'La entidad ' || new.entidad || ' (' || new.entidad_id || ') tiene un conflicto en el campo ' || new.campo || '.',
    array['GER'],
    new.usuario_id
  );
  return new;
end;
$$;

drop trigger if exists notificar_conflicto_sync on public.sync_conflictos;
create trigger notificar_conflicto_sync
  after insert on public.sync_conflictos
  for each row execute function public.notificar_conflicto_sync();

create or replace function public.marcar_todas_notificaciones_leidas()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_total integer;
begin
  update public.notificaciones
  set leida = true, updated_at = now(), updated_by = auth.uid()
  where usuario_id = auth.uid()
    and not leida
    and deleted_at is null;
  get diagnostics v_total = row_count;
  return v_total;
end;
$$;

create or replace function public.guardar_preferencia_notificacion(
  p_evento text,
  p_en_app boolean,
  p_por_correo boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Debes iniciar sesión.';
  end if;

  insert into public.preferencias_notificacion (usuario_id, evento, en_app, por_correo)
  values (auth.uid(), p_evento, p_en_app, p_por_correo)
  on conflict (usuario_id, evento) do update
    set en_app = excluded.en_app,
        por_correo = excluded.por_correo,
        updated_at = now();
end;
$$;

-- ================================================================
-- 2. CATÁLOGO DE SERVICIOS
-- ================================================================
create table if not exists public.servicios_catalogo (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  nombre text not null,
  linea_negocio text not null
    check (linea_negocio in ('BIM', 'OBRA', 'ALQUILER')),
  unidad text not null
    check (unidad in ('glb', 'm2', 'hora', 'dia', 'mes', 'entregable')),
  precio_referencial numeric(14,2) not null default 0 check (precio_referencial >= 0),
  tipo_detraccion_id uuid references public.detraccion_tipos(id) on delete set null,
  descripcion_para_cotizacion text,
  activo boolean not null default true,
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

create index if not exists servicios_catalogo_linea_idx
  on public.servicios_catalogo (linea_negocio, activo, nombre);

do $$
begin
  if to_regclass('public.quotations') is not null then
    execute 'alter table public.quotations add column if not exists servicio_id uuid references public.servicios_catalogo(id) on delete set null';
    execute 'alter table public.quotations add column if not exists servicio_codigo text';
    execute 'alter table public.quotations add column if not exists servicio_nombre text';
    execute 'alter table public.quotations add column if not exists servicio_unidad text';
    execute 'alter table public.quotations add column if not exists servicio_precio_referencial numeric(14,2)';
  end if;
end $$;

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

  return new;
end;
$$;

do $$
begin
  if to_regclass('public.quotations') is not null then
    execute 'drop trigger if exists congelar_servicio_cotizacion on public.quotations';
    execute 'create trigger congelar_servicio_cotizacion before insert or update of servicio_id on public.quotations for each row execute function public.congelar_servicio_cotizacion()';
  end if;
end $$;

insert into public.servicios_catalogo
  (codigo, nombre, linea_negocio, unidad, precio_referencial, tipo_detraccion_id, descripcion_para_cotizacion)
select
  v.codigo, v.nombre, v.linea_negocio, v.unidad, v.precio, d.id, v.descripcion
from (values
  ('BIM-MOD-001', 'Modelado BIM arquitectura', 'BIM', 'm2', 8.00, 'DEMAS_SERVICIOS', 'Modelado arquitectónico LOD 300 con familia y planos.'),
  ('BIM-MOD-002', 'Modelado BIM estructuras', 'BIM', 'm2', 10.00, 'DEMAS_SERVICIOS', 'Modelado estructural LOD 300 y coordinación de ejes.'),
  ('BIM-MOD-003', 'Modelado BIM MEP', 'BIM', 'm2', 12.00, 'DEMAS_SERVICIOS', 'Modelado MEP LOD 300 e interferencias.'),
  ('BIM-COORD-001', 'Coordinación e interferencias', 'BIM', 'hora', 120.00, 'DEMAS_SERVICIOS', 'Revisión de interferencias y matriz de compatibilidad.'),
  ('BIM-DOSSIER-001', 'Dossier BIM final', 'BIM', 'entregable', 2500.00, 'DEMAS_SERVICIOS', 'Dossier con modelos IFC, planos y memoria de coordinación.'),
  ('OBRA-EJEC-001', 'Ejecución de obra civil', 'OBRA', 'm2', 0.00, 'CONSTRUCCION', 'Ejecución de partidas de obra civil según expediente.'),
  ('OBRA-SUP-001', 'Supervisión de obra', 'OBRA', 'mes', 0.00, 'DEMAS_SERVICIOS', 'Supervisión técnica, calidad y SSOMA en obra.'),
  ('MAQ-ALQ-001', 'Alquiler de maquinaria', 'ALQUILER', 'dia', 275.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de equipo con operador y combustible según cotización.')
) as v(codigo, nombre, linea_negocio, unidad, precio, detraccion_codigo, descripcion)
left join public.detraccion_tipos d on d.codigo = v.detraccion_codigo
on conflict (codigo) do update
  set nombre = excluded.nombre,
      linea_negocio = excluded.linea_negocio,
      unidad = excluded.unidad,
      descripcion_para_cotizacion = excluded.descripcion_para_cotizacion,
      tipo_detraccion_id = coalesce(excluded.tipo_detraccion_id, public.servicios_catalogo.tipo_detraccion_id),
      updated_at = now();

-- ================================================================
-- 3. SUBCONTRATOS
-- ================================================================
create table if not exists public.subcontratos (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  proveedor_id uuid not null references public.proveedores(id) on delete restrict,
  obra_id bigint not null references public.projects(id) on delete cascade,
  descripcion text not null,
  monto_contrato numeric(14,2) not null default 0 check (monto_contrato >= 0),
  moneda char(3) not null default 'PEN',
  plazo_dias integer check (plazo_dias is null or plazo_dias > 0),
  fecha_inicio date,
  fecha_fin date,
  adelanto_monto numeric(14,2) not null default 0 check (adelanto_monto >= 0),
  retencion_pct numeric(6,2) not null default 5 check (retencion_pct between 0 and 100),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'APROBADO', 'EN_EJECUCION', 'CERRADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  observacion text,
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

create index if not exists subcontratos_obra_idx
  on public.subcontratos (obra_id, estado);
create index if not exists subcontratos_proveedor_idx
  on public.subcontratos (proveedor_id, estado);

create table if not exists public.subcontrato_partidas (
  id uuid primary key default gen_random_uuid(),
  subcontrato_id uuid not null references public.subcontratos(id) on delete cascade,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  descripcion text not null,
  unidad text,
  metrado numeric(14,4) not null default 0 check (metrado >= 0),
  precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
  monto numeric(14,2) generated always as (round(metrado * precio_unitario, 2)) stored,
  orden integer not null default 0,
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

create index if not exists subcontrato_partidas_subcontrato_idx
  on public.subcontrato_partidas (subcontrato_id, orden);

create table if not exists public.subcontrato_valorizaciones (
  id bigint generated always as identity primary key,
  subcontrato_id uuid not null references public.subcontratos(id) on delete cascade,
  numero integer not null check (numero > 0),
  periodo_inicio date not null,
  periodo_fin date not null,
  fecha date not null default current_date,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO')),
  moneda char(3) not null default 'PEN',
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  igv_pct numeric(6,2) not null default 18 check (igv_pct between 0 and 100),
  igv numeric(14,2) not null default 0 check (igv >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  retencion numeric(14,2) not null default 0 check (retencion >= 0),
  amortizacion_adelanto numeric(14,2) not null default 0 check (amortizacion_adelanto >= 0),
  neto_pagar numeric(14,2) not null default 0 check (neto_pagar >= 0),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_en timestamptz,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO'
    check (sync_status in ('PENDIENTE', 'SINCRONIZADO', 'CONFLICTO')),
  version integer not null default 1,
  unique (subcontrato_id, numero),
  unique (subcontrato_id, periodo_inicio, periodo_fin)
);

create index if not exists subcontrato_valorizaciones_subcontrato_idx
  on public.subcontrato_valorizaciones (subcontrato_id, numero desc);

create table if not exists public.subcontrato_valorizacion_partidas (
  id uuid primary key default gen_random_uuid(),
  valorizacion_id bigint not null references public.subcontrato_valorizaciones(id) on delete cascade,
  subcontrato_partida_id uuid references public.subcontrato_partidas(id) on delete set null,
  descripcion text not null,
  unidad text,
  metrado_anterior numeric(14,4) not null default 0,
  metrado_periodo numeric(14,4) not null default 0,
  metrado_acumulado numeric(14,4) not null default 0,
  precio_unitario numeric(14,4) not null default 0,
  monto_periodo numeric(14,2) not null default 0,
  orden integer not null default 0,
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

create index if not exists subcontrato_valorizacion_partidas_val_idx
  on public.subcontrato_valorizacion_partidas (valorizacion_id, orden);

create or replace function public.recalcular_valorizacion_subcontrato(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_val public.subcontrato_valorizaciones%rowtype;
  v_sub public.subcontratos%rowtype;
  v_subtotal numeric(14,2);
  v_igv numeric(14,2);
  v_retencion numeric(14,2);
  v_amortizacion numeric(14,2);
  v_total numeric(14,2);
  v_neto numeric(14,2);
begin
  select * into v_val
  from public.subcontrato_valorizaciones
  where id = p_id and deleted_at is null
  for update;

  if not found then
    raise exception 'Valorización de subcontrato no encontrada.';
  end if;

  select * into v_sub from public.subcontratos where id = v_val.subcontrato_id;

  select coalesce(sum(monto_periodo), 0)
  into v_subtotal
  from public.subcontrato_valorizacion_partidas
  where valorizacion_id = p_id and deleted_at is null;

  if v_subtotal = 0 then
    v_subtotal := v_val.subtotal;
  end if;

  v_igv := round(v_subtotal * v_val.igv_pct / 100, 2);
  v_total := v_subtotal + v_igv;
  v_retencion := round(v_subtotal * coalesce(v_sub.retencion_pct, 0) / 100, 2);
  v_amortizacion := least(coalesce(v_val.amortizacion_adelanto, 0), greatest(v_total - v_retencion, 0));
  v_neto := greatest(v_total - v_retencion - v_amortizacion, 0);

  update public.subcontrato_valorizaciones
  set subtotal = v_subtotal,
      igv = v_igv,
      total = v_total,
      retencion = v_retencion,
      amortizacion_adelanto = v_amortizacion,
      neto_pagar = v_neto,
      updated_at = now()
  where id = p_id;
end;
$$;

create or replace function public.aprobar_valorizacion_subcontrato(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_val public.subcontrato_valorizaciones%rowtype;
  v_sub public.subcontratos%rowtype;
begin
  select * into v_val
  from public.subcontrato_valorizaciones
  where id = p_id and deleted_at is null
  for update;

  if not found then
    raise exception 'Valorización de subcontrato no encontrada.';
  end if;
  if v_val.estado not in ('EN_REVISION', 'APROBADO') then
    raise exception 'Solo se aprueba una valorización enviada a revisión.';
  end if;
  if not public.puede_aprobar('subcontrato_valorizacion', v_val.created_by) then
    raise exception 'No autorizado a aprobar esta valorización.';
  end if;

  select * into v_sub from public.subcontratos where id = v_val.subcontrato_id;

  perform public.recalcular_valorizacion_subcontrato(p_id);
  select * into v_val from public.subcontrato_valorizaciones where id = p_id;

  update public.subcontrato_valorizaciones
  set estado = 'APROBADO',
      aprobado_en = coalesce(aprobado_en, now()),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_id;

  insert into public.cuentas_por_pagar
    (proveedor_id, obra_id, origen, origen_id, fecha_emision, fecha_vencimiento,
     moneda, subtotal, igv, total, detraccion, neto_pagar, estado, observacion)
  values
    (v_sub.proveedor_id, v_sub.obra_id, 'SUBCONTRATO', p_id::text,
     v_val.fecha, v_val.fecha + 30, v_val.moneda,
     v_val.subtotal, v_val.igv, v_val.total, 0, v_val.neto_pagar, 'PENDIENTE',
     'Valorización de subcontrato ' || v_val.numero::text)
  on conflict (origen, origen_id) do update
    set subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        neto_pagar = excluded.neto_pagar,
        observacion = excluded.observacion,
        updated_at = now();

  insert into public.costos_obra
    (obra_id, origen, origen_id, fecha, categoria, descripcion, monto, moneda, updated_by)
  values
    (v_sub.obra_id, 'SUBCONTRATO', p_id::text, v_val.fecha, 'SUBCONTRATO',
     'Valorización de subcontrato ' || v_val.numero::text || ' · ' || v_sub.codigo,
     v_val.subtotal, v_val.moneda, auth.uid())
  on conflict (origen, origen_id) do update
    set fecha = excluded.fecha,
        categoria = excluded.categoria,
        descripcion = excluded.descripcion,
        monto = excluded.monto,
        updated_at = now(),
        updated_by = auth.uid();

  insert into public.eventos_modulo
    (tipo, entidad, entidad_id, obra_id, payload)
  values
    ('subcontrato.valorizacion_aprobada', 'subcontrato_valorizacion', p_id::text,
     v_sub.obra_id,
     jsonb_build_object('subcontrato_id', v_sub.id, 'neto_pagar', v_val.neto_pagar));
end;
$$;

-- ================================================================
-- 4. CARTAS FIANZA
-- ================================================================
create table if not exists public.cartas_fianza (
  id uuid primary key default gen_random_uuid(),
  tipo text not null
    check (tipo in ('FIEL_CUMPLIMIENTO', 'ADELANTO', 'GARANTIA', 'OTRA')),
  banco_o_aseguradora text not null,
  numero text not null,
  monto numeric(14,2) not null check (monto >= 0),
  moneda char(3) not null default 'PEN',
  fecha_emision date not null default current_date,
  fecha_vencimiento date not null,
  contrato_id uuid,
  obra_id bigint references public.projects(id) on delete set null,
  estado text not null default 'VIGENTE'
    check (estado in ('VIGENTE', 'RENOVADA', 'DEVUELTA', 'EJECUTADA')),
  storage_path text,
  observacion text,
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

create index if not exists cartas_fianza_contrato_idx
  on public.cartas_fianza (contrato_id, estado);
create index if not exists cartas_fianza_vencimiento_idx
  on public.cartas_fianza (fecha_vencimiento, estado);
create index if not exists cartas_fianza_obra_idx
  on public.cartas_fianza (obra_id, estado);

create table if not exists public.carta_fianza_historial (
  id uuid primary key default gen_random_uuid(),
  carta_fianza_id uuid not null references public.cartas_fianza(id) on delete cascade,
  tipo_movimiento text not null
    check (tipo_movimiento in ('RENOVACION', 'DEVOLUCION', 'EJECUCION', 'CAMBIO_MONTO', 'OTRO')),
  fecha date not null default current_date,
  monto_anterior numeric(14,2),
  monto_nuevo numeric(14,2),
  fecha_vencimiento_anterior date,
  fecha_vencimiento_nueva date,
  storage_path text,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

create index if not exists carta_fianza_historial_carta_idx
  on public.carta_fianza_historial (carta_fianza_id, fecha desc);

create or replace function public.registrar_historial_carta_fianza()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tipo text;
begin
  if new.estado is not distinct from old.estado
     and new.monto is not distinct from old.monto
     and new.fecha_vencimiento is not distinct from old.fecha_vencimiento then
    return new;
  end if;

  v_tipo := case
    when new.estado = 'RENOVADA' then 'RENOVACION'
    when new.estado = 'DEVUELTA' then 'DEVOLUCION'
    when new.estado = 'EJECUTADA' then 'EJECUCION'
    when new.monto is distinct from old.monto then 'CAMBIO_MONTO'
    else 'OTRO'
  end;

  insert into public.carta_fianza_historial
    (carta_fianza_id, tipo_movimiento, monto_anterior, monto_nuevo,
     fecha_vencimiento_anterior, fecha_vencimiento_nueva, observacion)
  values
    (new.id, v_tipo, old.monto, new.monto,
     old.fecha_vencimiento, new.fecha_vencimiento, new.observacion);

  return new;
end;
$$;

drop trigger if exists registrar_historial_carta_fianza on public.cartas_fianza;
create trigger registrar_historial_carta_fianza
  after update of estado, monto, fecha_vencimiento on public.cartas_fianza
  for each row execute function public.registrar_historial_carta_fianza();

-- ================================================================
-- 5. LICENCIAS Y PERMISOS DE OBRA
-- ================================================================
create table if not exists public.licencias_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  tipo text not null,
  entidad text not null,
  numero text,
  fecha_emision date,
  fecha_vencimiento date,
  estado text not null default 'VIGENTE'
    check (estado in ('VIGENTE', 'EN_TRAMITE', 'VENCIDA', 'ARCHIVADA')),
  storage_path text,
  observacion text,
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

create index if not exists licencias_obra_obra_idx
  on public.licencias_obra (obra_id, estado);
create index if not exists licencias_obra_vencimiento_idx
  on public.licencias_obra (fecha_vencimiento, estado);

create or replace view public.vw_licencias_obra_alertas as
select
  l.id,
  l.obra_id,
  p.title as obra,
  l.tipo,
  l.entidad,
  l.numero,
  l.fecha_vencimiento,
  (l.fecha_vencimiento - current_date) as dias_restantes,
  case
    when l.fecha_vencimiento < current_date then 'VENCIDO'
    when l.fecha_vencimiento - current_date <= 5 then 'CRITICO'
    when l.fecha_vencimiento - current_date <= 15 then 'ALTO'
    when l.fecha_vencimiento - current_date <= 30 then 'MEDIO'
    else 'VIGENTE'
  end as nivel_alerta,
  l.estado,
  l.storage_path
from public.licencias_obra l
join public.projects p on p.id = l.obra_id
where l.deleted_at is null
  and l.fecha_vencimiento is not null
  and l.estado <> 'ARCHIVADA';

create or replace view public.vw_garantias_alertas as
select
  g.id,
  g.tipo,
  g.banco_o_aseguradora,
  g.numero,
  g.monto,
  g.moneda,
  g.fecha_emision,
  g.fecha_vencimiento,
  g.contrato_id,
  g.obra_id,
  jsonb_build_object('id', p.id, 'title', p.title) as obra,
  g.estado,
  (g.fecha_vencimiento - current_date) as dias_restantes,
  case
    when g.fecha_vencimiento < current_date then 'VENCIDO'
    when g.fecha_vencimiento - current_date <= 5 then 'CRITICO'
    when g.fecha_vencimiento - current_date <= 15 then 'ALTO'
    when g.fecha_vencimiento - current_date <= 30 then 'MEDIO'
    else 'VIGENTE'
  end as nivel_alerta,
  g.storage_path
from public.cartas_fianza g
left join public.projects p on p.id = g.obra_id
where g.deleted_at is null
  and g.estado in ('VIGENTE', 'RENOVADA');

-- ================================================================
-- 6. CIERRE DE OBRA Y PROYECTO
-- ================================================================
alter table public.projects
  add column if not exists cerrado_en timestamptz;
alter table public.projects
  add column if not exists horas_cerradas_en timestamptz;
alter table public.projects
  add column if not exists rentabilidad_congelada jsonb;

create table if not exists public.actas_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  tipo text not null
    check (tipo in ('ACTA_TERMINACION', 'ACTA_RECEPCION')),
  fecha date not null default current_date,
  descripcion text,
  storage_path text,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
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

create index if not exists actas_obra_obra_idx
  on public.actas_obra (obra_id, tipo, fecha desc);

create table if not exists public.observaciones_recepcion (
  id uuid primary key default gen_random_uuid(),
  acta_id uuid not null references public.actas_obra(id) on delete cascade,
  descripcion text not null,
  ubicacion text,
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  fecha_compromiso date,
  levantada boolean not null default false,
  levantada_en timestamptz,
  evidencia_path text,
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

create index if not exists observaciones_recepcion_acta_idx
  on public.observaciones_recepcion (acta_id, levantada);

create table if not exists public.liquidaciones_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null unique references public.projects(id) on delete cascade,
  monto_contrato numeric(14,2) not null default 0 check (monto_contrato >= 0),
  monto_final numeric(14,2) not null default 0 check (monto_final >= 0),
  total_valorizado numeric(14,2) not null default 0 check (total_valorizado >= 0),
  adelantos_amortizados numeric(14,2) not null default 0 check (adelantos_amortizados >= 0),
  penalidades numeric(14,2) not null default 0 check (penalidades >= 0),
  fondo_garantia numeric(14,2) not null default 0 check (fondo_garantia >= 0),
  saldo_final numeric(14,2) not null default 0,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  snapshot_json jsonb not null default '{}'::jsonb,
  observacion text,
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

create index if not exists liquidaciones_obra_estado_idx
  on public.liquidaciones_obra (estado, created_at desc);

create table if not exists public.cierres_proyecto (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  tipo text not null check (tipo in ('OBRA', 'PROYECTO')),
  cerrado_en timestamptz not null default now(),
  rentabilidad_json jsonb not null default '{}'::jsonb,
  acta_path text,
  observacion text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  unique (project_id, tipo)
);

create or replace function public.validar_liquidacion_obra()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.saldo_final := new.monto_final
    - new.total_valorizado
    - new.adelantos_amortizados
    - new.penalidades
    - new.fondo_garantia;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists validar_liquidacion_obra on public.liquidaciones_obra;
create trigger validar_liquidacion_obra
  before insert or update on public.liquidaciones_obra
  for each row execute function public.validar_liquidacion_obra();

create or replace function public.bloquear_horas_proyecto_cerrado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (
    select 1 from public.projects
    where id = new.proyecto_id and horas_cerradas_en is not null
  ) then
    raise exception 'El proyecto ya cerró horas; no se pueden registrar nuevas.';
  end if;
  return new;
end;
$$;

drop trigger if exists bloquear_horas_proyecto_cerrado on public.registros_horas;
create trigger bloquear_horas_proyecto_cerrado
  before insert on public.registros_horas
  for each row execute function public.bloquear_horas_proyecto_cerrado();

create or replace function public.cerrar_obra(
  p_obra_id bigint,
  p_liquidacion_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_liq public.liquidaciones_obra%rowtype;
  v_ap public.aprobaciones%rowtype;
  v_project public.projects%rowtype;
  v_rentabilidad jsonb;
  v_version integer;
  v_publicacion_id uuid;
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede cerrar una obra.';
  end if;

  select * into v_project from public.projects where id = p_obra_id;
  if not found then
    raise exception 'Obra no encontrada.';
  end if;
  if v_project.estado = 'CERRADO' then
    raise exception 'La obra ya está cerrada.';
  end if;

  select * into v_liq
  from public.liquidaciones_obra
  where obra_id = p_obra_id
    and (p_liquidacion_id is null or id = p_liquidacion_id)
  order by created_at desc
  limit 1;

  if not found then
    raise exception 'Registra la liquidación final antes de cerrar la obra.';
  end if;
  if v_liq.estado not in ('APROBADO', 'PUBLICADO') then
    raise exception 'La liquidación final debe estar aprobada antes del cierre.';
  end if;

  if v_liq.aprobacion_id is null then
    insert into public.aprobaciones
      (entidad, entidad_id, titulo, obra_id, estado, solicitado_por, solicitado_en, resuelto_por, resuelto_en)
    values
      ('liquidacion_obra', v_liq.id::text, 'Liquidación final de obra', p_obra_id,
       'APROBADO', v_liq.created_by, now(), auth.uid(), now())
    returning * into v_ap;

    update public.liquidaciones_obra
    set aprobacion_id = v_ap.id
    where id = v_liq.id;

    v_liq.aprobacion_id := v_ap.id;
  else
    select * into v_ap from public.aprobaciones where id = v_liq.aprobacion_id;
    if not found then
      raise exception 'La aprobación de la liquidación no existe.';
    end if;
  end if;

  if v_liq.estado = 'APROBADO' then
    if not exists (select 1 from public.publicaciones where aprobacion_id = v_ap.id) then
      select coalesce(max(version), 0) + 1 into v_version
      from public.publicaciones
      where entidad = 'liquidacion_obra' and entidad_id = v_liq.id::text;

      insert into public.publicaciones
        (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id,
         titulo, snapshot_json, archivos_json, publicado_por)
      values
        (v_ap.id, 'liquidacion_obra', v_liq.id::text, v_version,
         v_project.client_id, p_obra_id, 'Liquidación final de obra',
         to_jsonb(v_liq) || jsonb_build_object('obra', v_project.title),
         '[]'::jsonb, auth.uid())
      returning id into v_publicacion_id;

      update public.aprobaciones
      set estado = 'PUBLICADO', resuelto_por = auth.uid(), resuelto_en = now()
      where id = v_ap.id;
    end if;

    update public.liquidaciones_obra
    set estado = 'PUBLICADO', updated_at = now(), updated_by = auth.uid()
    where id = v_liq.id;
  end if;

  select to_jsonb(r) into v_rentabilidad
  from public.vw_rentabilidad_obra r
  where r.obra_id = p_obra_id;

  update public.projects
  set estado = 'CERRADO',
      status = 'Completado',
      progress = 1,
      cerrado_en = now(),
      horas_cerradas_en = now(),
      rentabilidad_congelada = coalesce(v_rentabilidad, '{}'::jsonb)
  where id = p_obra_id;

  update public.asignacion_equipo
  set estado = 'FINALIZADA',
      fecha_fin_real = coalesce(fecha_fin_real, current_date),
      updated_at = now(),
      updated_by = auth.uid()
  where obra_id = p_obra_id
    and estado = 'ACTIVA';

  update public.cajas_chicas
  set estado = 'CERRADA',
      updated_at = now(),
      updated_by = auth.uid()
  where obra_id = p_obra_id
    and estado <> 'CERRADA';

  insert into public.cierres_proyecto
    (project_id, tipo, cerrado_en, rentabilidad_json, acta_path, observacion, created_by)
  values
    (p_obra_id, 'OBRA', now(), coalesce(v_rentabilidad, '{}'::jsonb), null,
     'Cierre de obra desde liquidación ' || v_liq.id::text, auth.uid())
  on conflict (project_id, tipo) do update
    set cerrado_en = excluded.cerrado_en,
        rentabilidad_json = excluded.rentabilidad_json,
        observacion = excluded.observacion;

  insert into public.eventos_modulo
    (tipo, entidad, entidad_id, obra_id, payload)
  values
    ('obra.cerrada', 'obra', p_obra_id::text, p_obra_id,
     jsonb_build_object('liquidacion_id', v_liq.id, 'rentabilidad', v_rentabilidad));
end;
$$;

create or replace function public.cerrar_proyecto(p_project_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_project public.projects%rowtype;
  v_pendientes integer;
  v_rentabilidad jsonb;
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede cerrar un proyecto.';
  end if;

  select * into v_project from public.projects where id = p_project_id;
  if not found then
    raise exception 'Proyecto no encontrado.';
  end if;
  if v_project.estado = 'CERRADO' then
    raise exception 'El proyecto ya está cerrado.';
  end if;

  select count(*) into v_pendientes
  from public.entregables e
  where e.proyecto_id = p_project_id
    and not exists (
      select 1
      from public.entregable_revisiones r
      where r.entregable_id = e.id
        and r.cliente_estado = 'CONFORME'
    );

  if v_pendientes > 0 then
    raise exception 'Faltan % entregable(s) con conformidad final del cliente.', v_pendientes;
  end if;

  select jsonb_build_object(
    'horas_presupuestadas', coalesce(sum(e.horas_presupuestadas), 0),
    'horas_reales', coalesce((
      select sum(rh.horas) from public.registros_horas rh where rh.proyecto_id = p_project_id
    ), 0),
    'costo_horas', coalesce((
      select sum(rh.costo) from public.registros_horas rh where rh.proyecto_id = p_project_id
    ), 0)
  ) into v_rentabilidad
  from public.entregables e
  where e.proyecto_id = p_project_id;

  update public.projects
  set estado = 'CERRADO',
      status = 'Completado',
      progress = 1,
      cerrado_en = now(),
      horas_cerradas_en = now(),
      rentabilidad_congelada = coalesce(v_rentabilidad, '{}'::jsonb)
  where id = p_project_id;

  insert into public.cierres_proyecto
    (project_id, tipo, cerrado_en, rentabilidad_json, observacion, created_by)
  values
    (p_project_id, 'PROYECTO', now(), coalesce(v_rentabilidad, '{}'::jsonb),
     'Cierre BIM con conformidad de entregables', auth.uid())
  on conflict (project_id, tipo) do update
    set cerrado_en = excluded.cerrado_en,
        rentabilidad_json = excluded.rentabilidad_json,
        observacion = excluded.observacion;

  insert into public.eventos_modulo
    (tipo, entidad, entidad_id, obra_id, payload)
  values
    ('proyecto.cerrado', 'proyecto', p_project_id::text, p_project_id,
     jsonb_build_object('rentabilidad', v_rentabilidad));
end;
$$;

-- ================================================================
-- 7. GENERADOR DE ALERTAS
-- ================================================================
create or replace function public.generar_alertas_parte10()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_total integer := 0;
begin
  for r in
    select * from public.vw_documentos_equipo_alertas
    where dias_restantes <= 30
  loop
    if not public.notificacion_reciente('equipo.documento_por_vencer', 'equipo_documento', r.id::text) then
      perform public.notificar_evento(
        'equipo.documento_por_vencer', 'equipo_documento', r.id::text,
        'Documento de equipo por vencer',
        r.equipo || ' · ' || r.documento || ' vence en ' || r.dias_restantes::text || ' día(s).',
        array['ADM', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in
    select * from public.vw_mantenimiento_alertas
    where alerta
  loop
    if not public.notificacion_reciente('mantenimiento.proximo', 'plan_mantenimiento', r.id::text) then
      perform public.notificar_evento(
        'mantenimiento.proximo', 'plan_mantenimiento', r.id::text,
        'Mantenimiento preventivo próximo',
        r.equipo || ' · ' || r.plan || ' requiere mantenimiento.',
        array['ADM', 'RES', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in
    select * from public.vw_cuentas_por_cobrar
    where estado_cobranza in ('PENDIENTE', 'VENCIDA')
      and fecha_vencimiento is not null
      and fecha_vencimiento <= current_date + 7
  loop
    if not public.notificacion_reciente(
      case when r.estado_cobranza = 'VENCIDA' then 'factura.vencida' else 'factura.por_vencer' end,
      'comprobante', r.id::text
    ) then
      perform public.notificar_evento(
        case when r.estado_cobranza = 'VENCIDA' then 'factura.vencida' else 'factura.por_vencer' end,
        'comprobante', r.id::text,
        case when r.estado_cobranza = 'VENCIDA' then 'Factura vencida' else 'Factura por vencer' end,
        r.serie || '-' || coalesce(r.numero, '') || ' · ' || r.cliente || ' · saldo ' || r.saldo::text,
        array['ADM', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in select * from public.vw_stock_minimo loop
    if not public.notificacion_reciente('stock.bajo_minimo', 'insumo', r.insumo_id::text) then
      perform public.notificar_evento(
        'stock.bajo_minimo', 'insumo', r.insumo_id::text,
        'Stock bajo mínimo',
        r.nombre || ' tiene ' || r.stock_total::text || ' ' || r.unidad || ' (mínimo ' || r.stock_minimo::text || ').',
        array['ADM', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in
    select * from public.vw_personal_alertas
    where dias_restantes <= 30
  loop
    if not public.notificacion_reciente('personal.documento_por_vencer', 'trabajador', r.trabajador_id::text) then
      perform public.notificar_evento(
        'personal.documento_por_vencer', 'trabajador', r.trabajador_id::text,
        'Documento de personal por vencer',
        r.trabajador || ' · ' || r.tipo || ' vence en ' || r.dias_restantes::text || ' día(s).',
        array['ADM', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in
    select * from public.vw_garantias_alertas
    where dias_restantes <= 30
  loop
    if not public.notificacion_reciente('garantia.por_vencer', 'carta_fianza', r.id::text) then
      perform public.notificar_evento(
        'garantia.por_vencer', 'carta_fianza', r.id::text,
        'Carta fianza por vencer',
        r.banco_o_aseguradora || ' · ' || r.numero || ' vence en ' || r.dias_restantes::text || ' día(s).',
        array['ADM', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  for r in
    select * from public.vw_licencias_obra_alertas
    where dias_restantes <= 30
  loop
    if not public.notificacion_reciente('licencia.obra_por_vencer', 'licencia_obra', r.id::text) then
      perform public.notificar_evento(
        'licencia.obra_por_vencer', 'licencia_obra', r.id::text,
        'Licencia de obra por vencer',
        r.obra || ' · ' || r.tipo || ' vence en ' || r.dias_restantes::text || ' día(s).',
        array['ADM', 'RES', 'GER']
      );
      v_total := v_total + 1;
    end if;
  end loop;

  return v_total;
end;
$$;

-- ================================================================
-- 8. RLS
-- ================================================================
alter table public.preferencias_notificacion enable row level security;
alter table public.servicios_catalogo enable row level security;
alter table public.subcontratos enable row level security;
alter table public.subcontrato_partidas enable row level security;
alter table public.subcontrato_valorizaciones enable row level security;
alter table public.subcontrato_valorizacion_partidas enable row level security;
alter table public.cartas_fianza enable row level security;
alter table public.carta_fianza_historial enable row level security;
alter table public.licencias_obra enable row level security;
alter table public.actas_obra enable row level security;
alter table public.observaciones_recepcion enable row level security;
alter table public.liquidaciones_obra enable row level security;
alter table public.cierres_proyecto enable row level security;

drop policy if exists preferencias_notificacion_select_own on public.preferencias_notificacion;
create policy preferencias_notificacion_select_own on public.preferencias_notificacion
  for select to authenticated using (usuario_id = auth.uid());

drop policy if exists preferencias_notificacion_insert_own on public.preferencias_notificacion;
create policy preferencias_notificacion_insert_own on public.preferencias_notificacion
  for insert to authenticated with check (usuario_id = auth.uid());

drop policy if exists preferencias_notificacion_update_own on public.preferencias_notificacion;
create policy preferencias_notificacion_update_own on public.preferencias_notificacion
  for update to authenticated using (usuario_id = auth.uid())
  with check (usuario_id = auth.uid());

drop policy if exists servicios_catalogo_select on public.servicios_catalogo;
create policy servicios_catalogo_select on public.servicios_catalogo
  for select to authenticated using (public.is_staff());

drop policy if exists servicios_catalogo_manage on public.servicios_catalogo;
create policy servicios_catalogo_manage on public.servicios_catalogo
  for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('servicio.editar') or public.tiene_permiso('servicio.crear'))
  with check (public.es_gerente() or public.tiene_permiso('servicio.editar') or public.tiene_permiso('servicio.crear'));

drop policy if exists subcontratos_select on public.subcontratos;
create policy subcontratos_select on public.subcontratos
  for select to authenticated using (public.is_staff());

drop policy if exists subcontratos_manage on public.subcontratos;
create policy subcontratos_manage on public.subcontratos
  for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('subcontrato.editar') or public.tiene_permiso('subcontrato.crear'))
  with check (public.es_gerente() or public.tiene_permiso('subcontrato.editar') or public.tiene_permiso('subcontrato.crear'));

drop policy if exists subcontrato_partidas_select on public.subcontrato_partidas;
create policy subcontrato_partidas_select on public.subcontrato_partidas
  for select to authenticated using (public.is_staff());

drop policy if exists subcontrato_partidas_manage on public.subcontrato_partidas;
create policy subcontrato_partidas_manage on public.subcontrato_partidas
  for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('subcontrato.editar') or public.tiene_permiso('subcontrato.crear'))
  with check (public.es_gerente() or public.tiene_permiso('subcontrato.editar') or public.tiene_permiso('subcontrato.crear'));

drop policy if exists subcontrato_valorizaciones_select on public.subcontrato_valorizaciones;
create policy subcontrato_valorizaciones_select on public.subcontrato_valorizaciones
  for select to authenticated using (public.is_staff());

drop policy if exists subcontrato_valorizaciones_manage on public.subcontrato_valorizaciones;
create policy subcontrato_valorizaciones_manage on public.subcontrato_valorizaciones
  for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('subcontrato_valorizacion.crear') or public.tiene_permiso('subcontrato_valorizacion.editar'))
  with check (public.es_gerente() or public.tiene_permiso('subcontrato_valorizacion.crear') or public.tiene_permiso('subcontrato_valorizacion.editar'));

drop policy if exists subcontrato_valorizacion_partidas_select on public.subcontrato_valorizacion_partidas;
create policy subcontrato_valorizacion_partidas_select on public.subcontrato_valorizacion_partidas
  for select to authenticated using (public.is_staff());

drop policy if exists subcontrato_valorizacion_partidas_manage on public.subcontrato_valorizacion_partidas;
create policy subcontrato_valorizacion_partidas_manage on public.subcontrato_valorizacion_partidas
  for all to authenticated
  using (public.es_gerente() or public.tiene_permiso('subcontrato_valorizacion.crear') or public.tiene_permiso('subcontrato_valorizacion.editar'))
  with check (public.es_gerente() or public.tiene_permiso('subcontrato_valorizacion.crear') or public.tiene_permiso('subcontrato_valorizacion.editar'));

drop policy if exists cartas_fianza_select on public.cartas_fianza;
create policy cartas_fianza_select on public.cartas_fianza
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists cartas_fianza_manage on public.cartas_fianza;
create policy cartas_fianza_manage on public.cartas_fianza
  for all to authenticated
  using (public.puede_gestionar_finanzas())
  with check (public.puede_gestionar_finanzas());

drop policy if exists carta_fianza_historial_select on public.carta_fianza_historial;
create policy carta_fianza_historial_select on public.carta_fianza_historial
  for select to authenticated using (public.puede_ver_finanzas());

drop policy if exists carta_fianza_historial_insert on public.carta_fianza_historial;
create policy carta_fianza_historial_insert on public.carta_fianza_historial
  for insert to authenticated with check (public.puede_gestionar_finanzas());

drop policy if exists licencias_obra_select on public.licencias_obra;
create policy licencias_obra_select on public.licencias_obra
  for select to authenticated using (public.is_staff());

drop policy if exists licencias_obra_manage on public.licencias_obra;
create policy licencias_obra_manage on public.licencias_obra
  for all to authenticated
  using (public.es_gerente() or public.puede_ejecutar_obra(obra_id))
  with check (public.es_gerente() or public.puede_ejecutar_obra(obra_id));

drop policy if exists actas_obra_select on public.actas_obra;
create policy actas_obra_select on public.actas_obra
  for select to authenticated using (public.is_staff());

drop policy if exists actas_obra_manage on public.actas_obra;
create policy actas_obra_manage on public.actas_obra
  for all to authenticated
  using (public.es_gerente() or public.puede_ejecutar_obra(obra_id))
  with check (public.es_gerente() or public.puede_ejecutar_obra(obra_id));

drop policy if exists observaciones_recepcion_select on public.observaciones_recepcion;
create policy observaciones_recepcion_select on public.observaciones_recepcion
  for select to authenticated using (public.is_staff());

drop policy if exists observaciones_recepcion_manage on public.observaciones_recepcion;
create policy observaciones_recepcion_manage on public.observaciones_recepcion
  for all to authenticated
  using (
    public.es_gerente()
    or exists (
      select 1 from public.actas_obra a
      where a.id = observaciones_recepcion.acta_id
        and public.puede_ejecutar_obra(a.obra_id)
    )
  )
  with check (
    public.es_gerente()
    or exists (
      select 1 from public.actas_obra a
      where a.id = observaciones_recepcion.acta_id
        and public.puede_ejecutar_obra(a.obra_id)
    )
  );

drop policy if exists liquidaciones_obra_select on public.liquidaciones_obra;
create policy liquidaciones_obra_select on public.liquidaciones_obra
  for select to authenticated using (public.is_staff());

drop policy if exists liquidaciones_obra_manage on public.liquidaciones_obra;
create policy liquidaciones_obra_manage on public.liquidaciones_obra
  for all to authenticated
  using (public.es_gerente() or public.puede_ejecutar_obra(obra_id))
  with check (public.es_gerente() or public.puede_ejecutar_obra(obra_id));

drop policy if exists cierres_proyecto_select on public.cierres_proyecto;
create policy cierres_proyecto_select on public.cierres_proyecto
  for select to authenticated using (public.is_staff());

drop policy if exists cierres_proyecto_manage on public.cierres_proyecto;
create policy cierres_proyecto_manage on public.cierres_proyecto
  for all to authenticated using (public.es_gerente())
  with check (public.es_gerente());

-- ================================================================
-- 9. CONFIGURACIÓN DE APROBACIONES
-- ================================================================
insert into public.tipos_documento_config
  (tipo, nombre, requiere_aprobacion, publicable_cliente, auto_publicar_al_aprobar)
values
  ('subcontrato', 'Subcontrato', true, false, false),
  ('subcontrato_valorizacion', 'Valorización de subcontrato', true, false, false),
  ('acta_obra', 'Acta de obra', true, true, false),
  ('liquidacion_obra', 'Liquidación final de obra', true, true, false)
on conflict (tipo) do update
  set nombre = excluded.nombre,
      publicable_cliente = excluded.publicable_cliente,
      activo = true;

-- ================================================================
-- 10. GRANTS
-- ================================================================
grant select, insert, update, delete on public.preferencias_notificacion to authenticated;
grant select, insert, update, delete on public.servicios_catalogo to authenticated;
grant select, insert, update, delete on public.subcontratos to authenticated;
grant select, insert, update, delete on public.subcontrato_partidas to authenticated;
grant select, insert, update, delete on public.subcontrato_valorizaciones to authenticated;
grant select, insert, update, delete on public.subcontrato_valorizacion_partidas to authenticated;
grant select, insert, update, delete on public.cartas_fianza to authenticated;
grant select, insert, update, delete on public.carta_fianza_historial to authenticated;
grant select, insert, update, delete on public.licencias_obra to authenticated;
grant select, insert, update, delete on public.actas_obra to authenticated;
grant select, insert, update, delete on public.observaciones_recepcion to authenticated;
grant select, insert, update, delete on public.liquidaciones_obra to authenticated;
grant select, insert, update, delete on public.cierres_proyecto to authenticated;

grant select on public.vw_garantias_alertas to authenticated;
grant select on public.vw_licencias_obra_alertas to authenticated;

grant execute on function public.usuarios_por_rol(text[]) to authenticated;
grant execute on function public.prefiere_notificacion_app(uuid, text) to authenticated;
grant execute on function public.prefiere_notificacion_correo(uuid, text) to authenticated;
grant execute on function public.notificacion_reciente(text, text, text) to authenticated;
grant execute on function public.notificar_evento(text, text, text, text, text, text[], uuid) to authenticated;
grant execute on function public.marcar_todas_notificaciones_leidas() to authenticated;
grant execute on function public.guardar_preferencia_notificacion(text, boolean, boolean) to authenticated;
grant execute on function public.recalcular_valorizacion_subcontrato(bigint) to authenticated;
grant execute on function public.aprobar_valorizacion_subcontrato(bigint) to authenticated;
grant execute on function public.cerrar_obra(bigint, uuid) to authenticated;
grant execute on function public.cerrar_proyecto(bigint) to authenticated;
grant execute on function public.generar_alertas_parte10() to authenticated;

-- ================================================================
-- 10.1 DASHBOARD FINANCIERO CON GARANTÍAS
-- ================================================================
create or replace view public.vw_dashboard_finanzas as
select
  (select count(*) from public.aprobaciones where estado = 'EN_REVISION') as aprobaciones_pendientes,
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
  ) as garantias_por_vencer;

grant select on public.vw_dashboard_finanzas to authenticated;

-- ================================================================
-- 11. VERIFICACIÓN
-- ================================================================
select jsonb_build_object(
  'preferencias_notificacion', to_regclass('public.preferencias_notificacion') is not null,
  'servicios_catalogo', to_regclass('public.servicios_catalogo') is not null,
  'subcontratos', to_regclass('public.subcontratos') is not null,
  'subcontrato_valorizaciones', to_regclass('public.subcontrato_valorizaciones') is not null,
  'cartas_fianza', to_regclass('public.cartas_fianza') is not null,
  'licencias_obra', to_regclass('public.licencias_obra') is not null,
  'actas_obra', to_regclass('public.actas_obra') is not null,
  'liquidaciones_obra', to_regclass('public.liquidaciones_obra') is not null,
  'cierres_proyecto', to_regclass('public.cierres_proyecto') is not null,
  'notificar_evento', to_regprocedure('public.notificar_evento(text,text,text,text,text,text[],uuid)') is not null,
  'aprobar_valorizacion_subcontrato', to_regprocedure('public.aprobar_valorizacion_subcontrato(bigint)') is not null,
  'cerrar_obra', to_regprocedure('public.cerrar_obra(bigint,uuid)') is not null,
  'cerrar_proyecto', to_regprocedure('public.cerrar_proyecto(bigint)') is not null,
  'generar_alertas_parte10', to_regprocedure('public.generar_alertas_parte10()') is not null
) as verificacion_parte10;

commit;

-- ============================================================================
-- PASO 14/14: correcciones_documento.sql
-- ============================================================================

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

-- ============================================================================
-- RECARGA DE CACHÉ DE POSTGREST (obligatorio tras crear tablas)
-- ============================================================================
notify pgrst, 'reload schema';

select
  to_regclass('public.comprobantes')            as comprobantes,
  to_regclass('public.vw_dashboard_finanzas')   as dashboard_finanzas,
  to_regclass('public.maquinaria')              as maquinaria,
  to_regclass('public.trabajadores')            as trabajadores,
  (select count(*) from pg_policies where schemaname = 'public') as politicas_rls;
