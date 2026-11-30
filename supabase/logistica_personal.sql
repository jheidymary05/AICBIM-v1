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
