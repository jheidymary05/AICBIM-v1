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
