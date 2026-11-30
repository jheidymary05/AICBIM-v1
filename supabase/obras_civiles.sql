-- ============================================================================
-- PARTE 5 · OBRAS CIVILES
-- Ejecución de obra: presupuesto/APU, cronograma, cuaderno, partes diarios,
-- valorizaciones, calidad, SSOMA, requerimientos y documentos de obra.
--
-- Requiere haber aplicado antes:
--   supabase/configuracion_sync.sql
--   supabase/roles_permisos_aprobacion.sql
--   supabase/consultoria_bim.sql
--
-- La obra es un registro de `projects` con service_line = 'obra'. Su id es el
-- centro de costo y el `obra_id` de todas las tablas de esta parte.
-- Verificación posterior: supabase/obras_civiles_verificacion.sql
-- ============================================================================

begin;

-- ================================================================
-- 0. PROYECTO / OBRA: DATOS DE EJECUCIÓN
-- ================================================================
alter table public.projects add column if not exists residente_id uuid references public.staff_profiles(id) on delete set null;
alter table public.projects add column if not exists supervisor_externo text;
alter table public.projects add column if not exists plazo_dias integer;
alter table public.projects add column if not exists fecha_entrega_terreno date;
alter table public.projects add column if not exists monto_contrato numeric(14, 2);

update public.projects
set centro_costo_id = coalesce(centro_costo_id, id),
    tipo = coalesce(tipo, case when service_line = 'obra' then 'OBRA' else 'CONSULTORIA' end),
    monto_contrato = coalesce(monto_contrato, (
      select c.total_amount from public.contracts c where c.id = projects.contract_id
    ))
where tipo is null or centro_costo_id is null or monto_contrato is null;

alter table public.projects drop constraint if exists projects_plazo_dias_check;
alter table public.projects
  add constraint projects_plazo_dias_check check (plazo_dias is null or plazo_dias >= 0);

alter table public.projects drop constraint if exists projects_monto_contrato_check;
alter table public.projects
  add constraint projects_monto_contrato_check check (monto_contrato is null or monto_contrato >= 0);

create index if not exists projects_residente_idx on public.projects (residente_id);

-- La RLS anterior dejaba que cualquier miembro del staff viera o editara
-- cualquier proyecto. Se reemplaza por membresía real; Gerencia y
-- Administración siguen exentas a través de las funciones de alcance.
drop policy if exists projects_select_staff on public.projects;
create policy projects_select_staff on public.projects
  for select to authenticated
  using (
    exists (select 1 from public.staff_profiles s where s.id = auth.uid())
    and (
      public.es_gerente()
      or public.tiene_permiso('usuario.leer')
      or public.es_miembro_proyecto(projects.id)
    )
  );

drop policy if exists projects_update_staff on public.projects;
create policy projects_update_staff on public.projects
  for update to authenticated
  using (
    public.es_gerente()
    or public.tiene_permiso('usuario.leer')
    or (public.es_miembro_proyecto(projects.id) and public.tiene_permiso('proyecto.editar'))
  )
  with check (
    public.es_gerente()
    or public.tiene_permiso('usuario.leer')
    or (public.es_miembro_proyecto(projects.id) and public.tiene_permiso('proyecto.editar'))
  );

-- Cierra el hueco de Parte 4: la tarifa siempre se toma del perfil, nunca del
-- payload del cliente.
create or replace function public.forzar_tarifa_registro_horas()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.tarifa_hora := coalesce(
    (select s.tarifa_hora from public.staff_profiles s where s.id = new.usuario_id),
    0
  );
  return new;
end;
$$;

drop trigger if exists forzar_tarifa_registro_horas on public.registros_horas;
create trigger forzar_tarifa_registro_horas
  before insert or update on public.registros_horas
  for each row execute function public.forzar_tarifa_registro_horas();

create or replace function public.actualizar_tarifa_staff(
  p_staff_id uuid,
  p_tarifa numeric
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede actualizar tarifas.';
  end if;
  if p_tarifa is null or p_tarifa < 0 then
    raise exception 'La tarifa debe ser un número mayor o igual a 0.';
  end if;

  update public.staff_profiles
  set tarifa_hora = p_tarifa
  where id = p_staff_id;

  if not found then
    raise exception 'El perfil del personal no existe.';
  end if;
end;
$$;

revoke execute on function public.actualizar_tarifa_staff(uuid, numeric) from public, anon;
grant execute on function public.actualizar_tarifa_staff(uuid, numeric) to authenticated;

-- ================================================================
-- 1. PRESUPUESTO, PARTIDAS, INSUMOS Y APU
-- ================================================================
create table if not exists public.presupuestos (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  tipo text not null default 'CONTRACTUAL' check (tipo in ('CONTRACTUAL', 'META')),
  revision integer not null default 1 check (revision > 0),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'CONGELADO', 'PUBLICADO', 'ANULADO')),
  moneda text not null default 'PEN',
  origen text not null default 'MANUAL' check (origen in ('MANUAL', 'EXCEL', 'S10')),
  gastos_generales_pct numeric(6, 2) not null default 10 check (gastos_generales_pct >= 0),
  utilidad_pct numeric(6, 2) not null default 10 check (utilidad_pct >= 0),
  igv_pct numeric(6, 2) not null default 18 check (igv_pct >= 0),
  costo_directo numeric(14, 2) not null default 0,
  gastos_generales numeric(14, 2) not null default 0,
  utilidad numeric(14, 2) not null default 0,
  subtotal numeric(14, 2) not null default 0,
  igv numeric(14, 2) not null default 0,
  total numeric(14, 2) not null default 0,
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_en timestamptz,
  publicado_en timestamptz,
  centro_costo_id bigint generated always as (obra_id) stored,
  unique (obra_id, tipo, revision)
);

create index if not exists presupuestos_obra_idx on public.presupuestos (obra_id, tipo, revision desc);

create table if not exists public.presupuesto_partidas (
  id uuid primary key default gen_random_uuid(),
  presupuesto_id uuid not null references public.presupuestos(id) on delete cascade,
  padre_id uuid references public.presupuesto_partidas(id) on delete cascade,
  codigo text not null,
  descripcion text not null,
  unidad text,
  metrado numeric(14, 4),
  precio_unitario numeric(14, 4),
  parcial numeric(14, 2) not null default 0,
  es_titulo boolean not null default false,
  nivel integer not null default 1,
  orden integer not null default 0,
  centro_costo_id bigint,
  unique (presupuesto_id, codigo)
);

create index if not exists presupuesto_partidas_presupuesto_idx on public.presupuesto_partidas (presupuesto_id);
create index if not exists presupuesto_partidas_padre_idx on public.presupuesto_partidas (padre_id);

create table if not exists public.insumos (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  nombre text not null,
  tipo text not null default 'MATERIAL'
    check (tipo in ('MATERIAL', 'MANO_OBRA', 'EQUIPO', 'HERRAMIENTA', 'SUBCONTRATO', 'OTRO')),
  unidad text not null default 'UND',
  costo_base numeric(14, 4) not null default 0 check (costo_base >= 0),
  moneda text not null default 'PEN',
  activo boolean not null default true
);

create table if not exists public.insumo_precios (
  id uuid primary key default gen_random_uuid(),
  insumo_id uuid not null references public.insumos(id) on delete cascade,
  zona text not null default 'LIMA',
  fecha date not null default current_date,
  precio numeric(14, 4) not null check (precio >= 0),
  fuente text,
  unique (insumo_id, zona, fecha)
);

create index if not exists insumo_precios_fecha_idx on public.insumo_precios (fecha desc);
create index if not exists insumo_precios_zona_idx on public.insumo_precios (zona, fecha desc);

create table if not exists public.apu_partidas (
  id uuid primary key default gen_random_uuid(),
  partida_id uuid not null unique references public.presupuesto_partidas(id) on delete cascade,
  rendimiento numeric(14, 4) not null default 1 check (rendimiento > 0),
  costo_unitario numeric(14, 4) not null default 0,
  observacion text
);

create table if not exists public.apu_recursos (
  id uuid primary key default gen_random_uuid(),
  apu_id uuid not null references public.apu_partidas(id) on delete cascade,
  insumo_id uuid references public.insumos(id) on delete set null,
  tipo text not null default 'MATERIAL'
    check (tipo in ('MATERIAL', 'MANO_OBRA', 'EQUIPO', 'HERRAMIENTA', 'SUBCONTRATO', 'OTRO')),
  descripcion text not null,
  unidad text not null default 'UND',
  cantidad numeric(14, 6) not null default 0 check (cantidad >= 0),
  precio numeric(14, 4) not null default 0 check (precio >= 0),
  porcentaje numeric(6, 2) not null default 0 check (porcentaje >= 0),
  costo numeric(14, 2) not null default 0,
  orden integer not null default 0
);

create index if not exists apu_recursos_apu_idx on public.apu_recursos (apu_id);

-- ================================================================
-- 2. CATÁLOGOS DE PERSONAL Y MAQUINARIA
-- ================================================================
create table if not exists public.maquinaria (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  nombre text not null,
  tipo text,
  marca text,
  modelo text,
  costo_hora numeric(14, 4) not null default 0 check (costo_hora >= 0),
  estado text not null default 'OPERATIVO'
    check (estado in ('OPERATIVO', 'MANTENIMIENTO', 'INACTIVO')),
  activo boolean not null default true
);

create table if not exists public.trabajadores (
  id uuid primary key default gen_random_uuid(),
  documento text,
  nombre text not null,
  cargo text,
  costo_hora numeric(14, 4) not null default 0 check (costo_hora >= 0),
  estado text not null default 'ACTIVO' check (estado in ('ACTIVO', 'INACTIVO')),
  activo boolean not null default true
);

create table if not exists public.obra_personal (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  trabajador_id uuid not null references public.trabajadores(id) on delete cascade,
  rol text not null default 'OBRERO',
  fecha_ingreso date not null default current_date,
  fecha_salida date,
  activo boolean not null default true,
  unique (obra_id, trabajador_id)
);

create index if not exists obra_personal_obra_idx on public.obra_personal (obra_id);

-- ================================================================
-- 3. CRONOGRAMA
-- ================================================================
create table if not exists public.cronogramas (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  revision integer not null default 1 check (revision > 0),
  nombre text not null default 'Cronograma contractual',
  fecha_inicio date not null default current_date,
  fecha_fin date not null default (current_date + 30),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'CONGELADO', 'PUBLICADO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_en timestamptz,
  publicado_en timestamptz,
  centro_costo_id bigint generated always as (obra_id) stored,
  unique (obra_id, revision)
);

create index if not exists cronogramas_obra_idx on public.cronogramas (obra_id, revision desc);

create table if not exists public.cronograma_actividades (
  id uuid primary key default gen_random_uuid(),
  cronograma_id uuid not null references public.cronogramas(id) on delete cascade,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  padre_id uuid references public.cronograma_actividades(id) on delete cascade,
  codigo text not null,
  nombre text not null,
  fecha_inicio date not null,
  fecha_fin date not null,
  duracion integer not null default 1 check (duracion > 0),
  monto numeric(14, 2) not null default 0,
  porcentaje numeric(6, 2) not null default 0,
  hito boolean not null default false,
  orden integer not null default 0,
  unique (cronograma_id, codigo)
);

create index if not exists cronograma_actividades_cronograma_idx on public.cronograma_actividades (cronograma_id);
create index if not exists cronograma_actividades_partida_idx on public.cronograma_actividades (partida_id);

create table if not exists public.cronograma_dependencias (
  id uuid primary key default gen_random_uuid(),
  cronograma_id uuid not null references public.cronogramas(id) on delete cascade,
  predecesora_id uuid not null references public.cronograma_actividades(id) on delete cascade,
  sucesora_id uuid not null references public.cronograma_actividades(id) on delete cascade,
  tipo text not null default 'FS' check (tipo in ('FS', 'SS', 'FF', 'SF')),
  lag_dias integer not null default 0,
  unique (predecesora_id, sucesora_id)
);

-- ================================================================
-- 4. CUADERNO DE OBRA
-- ================================================================
create table if not exists public.cuaderno_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  numero integer not null,
  fecha date not null default current_date,
  tipo text not null default 'NOTA'
    check (tipo in ('NOTA', 'INSTRUCCION', 'OCURRENCIA', 'LLUVIA', 'PARALIZACION', 'OTRO')),
  titulo text,
  descripcion text not null,
  estado text not null default 'BORRADOR' check (estado in ('BORRADOR', 'APROBADO')),
  creado_por_nombre text,
  aprobado_por uuid references public.staff_profiles(id) on delete set null,
  aprobado_en timestamptz,
  centro_costo_id bigint generated always as (obra_id) stored,
  unique (obra_id, numero)
);

create index if not exists cuaderno_obra_obra_idx on public.cuaderno_obra (obra_id, fecha desc);

create table if not exists public.cuaderno_obra_fotos (
  id uuid primary key default gen_random_uuid(),
  asiento_id uuid not null references public.cuaderno_obra(id) on delete cascade,
  storage_path text not null,
  nombre text,
  created_by uuid
);

-- ================================================================
-- 5. PARTES DIARIOS
-- ================================================================
create table if not exists public.partes_diarios (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  clima text,
  observaciones text,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'ENVIADO', 'APROBADO', 'ANULADO')),
  aprobado_por uuid references public.staff_profiles(id) on delete set null,
  aprobado_en timestamptz,
  centro_costo_id bigint generated always as (obra_id) stored,
  unique (obra_id, fecha)
);

create index if not exists partes_diarios_obra_idx on public.partes_diarios (obra_id, fecha desc);

create table if not exists public.parte_personal (
  id uuid primary key default gen_random_uuid(),
  parte_id uuid not null references public.partes_diarios(id) on delete cascade,
  trabajador_id uuid references public.trabajadores(id) on delete set null,
  nombre text not null,
  cargo text,
  horas numeric(6, 2) not null default 8 check (horas >= 0 and horas <= 24),
  costo_hora numeric(14, 4) not null default 0 check (costo_hora >= 0),
  costo numeric(14, 2) generated always as (round(horas * costo_hora, 2)) stored,
  asistencia boolean not null default true,
  observacion text,
  centro_costo_id bigint
);

create index if not exists parte_personal_parte_idx on public.parte_personal (parte_id);

create table if not exists public.parte_equipos (
  id uuid primary key default gen_random_uuid(),
  parte_id uuid not null references public.partes_diarios(id) on delete cascade,
  maquinaria_id uuid references public.maquinaria(id) on delete set null,
  nombre text not null,
  horas numeric(6, 2) not null default 8 check (horas >= 0 and horas <= 24),
  costo_hora numeric(14, 4) not null default 0 check (costo_hora >= 0),
  costo numeric(14, 2) generated always as (round(horas * costo_hora, 2)) stored,
  combustible numeric(10, 2) not null default 0 check (combustible >= 0),
  observacion text,
  centro_costo_id bigint
);

create index if not exists parte_equipos_parte_idx on public.parte_equipos (parte_id);

create table if not exists public.parte_partidas (
  id uuid primary key default gen_random_uuid(),
  parte_id uuid not null references public.partes_diarios(id) on delete cascade,
  partida_id uuid not null references public.presupuesto_partidas(id) on delete restrict,
  metrado_ejecutado numeric(14, 4) not null check (metrado_ejecutado > 0),
  observacion text,
  centro_costo_id bigint
);

create index if not exists parte_partidas_parte_idx on public.parte_partidas (parte_id);
create index if not exists parte_partidas_partida_idx on public.parte_partidas (partida_id);

create table if not exists public.parte_fotos (
  id uuid primary key default gen_random_uuid(),
  parte_id uuid not null references public.partes_diarios(id) on delete cascade,
  storage_path text not null,
  nombre text,
  created_by uuid
);

-- ================================================================
-- 6. VALORIZACIONES
-- ================================================================
create table if not exists public.valorizaciones (
  id bigint generated always as identity primary key,
  obra_id bigint not null references public.projects(id) on delete cascade,
  numero integer not null check (numero > 0),
  periodo_inicio date not null,
  periodo_fin date not null,
  fecha date not null default current_date,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO')),
  moneda text not null default 'PEN',
  metrado_valorizado numeric(14, 2) not null default 0,
  acumulado_anterior numeric(14, 2) not null default 0,
  acumulado_actual numeric(14, 2) not null default 0,
  avance_pct numeric(8, 4) not null default 0,
  adelanto_pct numeric(6, 2) not null default 0 check (adelanto_pct between 0 and 100),
  retencion_pct numeric(6, 2) not null default 5 check (retencion_pct between 0 and 100),
  amortizacion_adelanto numeric(14, 2) not null default 0,
  retencion numeric(14, 2) not null default 0,
  subtotal numeric(14, 2) not null default 0,
  igv_pct numeric(6, 2) not null default 18 check (igv_pct between 0 and 100),
  igv numeric(14, 2) not null default 0,
  total numeric(14, 2) not null default 0,
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  aprobado_en timestamptz,
  publicado_en timestamptz,
  cliente_estado text not null default 'PENDIENTE'
    check (cliente_estado in ('PENDIENTE', 'CONFORME', 'OBSERVADO')),
  cliente_comentario text,
  cliente_respondido_en timestamptz,
  facturada boolean not null default false,
  facturada_en timestamptz,
  centro_costo_id bigint generated always as (obra_id) stored,
  unique (obra_id, numero),
  unique (obra_id, periodo_inicio, periodo_fin)
);

create index if not exists valorizaciones_obra_idx on public.valorizaciones (obra_id, numero desc);

create table if not exists public.valorizacion_partidas (
  id uuid primary key default gen_random_uuid(),
  valorizacion_id bigint not null references public.valorizaciones(id) on delete cascade,
  partida_id uuid not null references public.presupuesto_partidas(id) on delete restrict,
  metrado_anterior numeric(14, 4) not null default 0,
  metrado_periodo numeric(14, 4) not null default 0,
  metrado_acumulado numeric(14, 4) not null default 0,
  precio_unitario numeric(14, 4) not null default 0,
  monto_anterior numeric(14, 2) not null default 0,
  monto_periodo numeric(14, 2) not null default 0,
  monto_acumulado numeric(14, 2) not null default 0,
  avance_pct numeric(8, 4) not null default 0,
  centro_costo_id bigint,
  unique (valorizacion_id, partida_id)
);

create index if not exists valorizacion_partidas_valorizacion_idx on public.valorizacion_partidas (valorizacion_id);

-- ================================================================
-- 7. CALIDAD Y SSOMA
-- ================================================================
create table if not exists public.protocolos_calidad (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  codigo text,
  nombre text not null,
  fecha date not null default current_date,
  estado text not null default 'PENDIENTE'
    check (estado in ('PENDIENTE', 'EN_PROCESO', 'CONFORME', 'NO_CONFORME', 'CERRADO')),
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored
);

create index if not exists protocolos_calidad_obra_idx on public.protocolos_calidad (obra_id, fecha desc);

create table if not exists public.ensayos_laboratorio (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  protocolo_id uuid references public.protocolos_calidad(id) on delete set null,
  partida_id uuid references public.presupuesto_partidas(id) on delete set null,
  tipo text not null,
  fecha date not null default current_date,
  laboratorio text,
  resultado text,
  conforme boolean,
  certificado_path text,
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.no_conformidades (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  protocolo_id uuid references public.protocolos_calidad(id) on delete set null,
  codigo text,
  descripcion text not null,
  fecha date not null default current_date,
  estado text not null default 'ABIERTA'
    check (estado in ('ABIERTA', 'EN_TRATAMIENTO', 'CERRADA')),
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  accion_correctiva text,
  fecha_cierre date,
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.charlas_ssoma (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  tema text not null,
  expositor text,
  duracion_min integer not null default 5 check (duracion_min >= 0),
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.charla_asistentes (
  id uuid primary key default gen_random_uuid(),
  charla_id uuid not null references public.charlas_ssoma(id) on delete cascade,
  trabajador_id uuid references public.trabajadores(id) on delete set null,
  nombre text not null,
  asistio boolean not null default true
);

create table if not exists public.ats_iperc (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  actividad text not null,
  riesgos text,
  medidas text,
  responsable text,
  estado text not null default 'BORRADOR' check (estado in ('BORRADOR', 'APROBADO')),
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.inspecciones_ssoma (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  tipo text not null,
  area text,
  hallazgos text,
  estado text not null default 'ABIERTA'
    check (estado in ('ABIERTA', 'EN_TRATAMIENTO', 'CERRADA')),
  responsable text,
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.incidentes_ssoma (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  fecha date not null default current_date,
  tipo text not null default 'INCIDENTE'
    check (tipo in ('ACCIDENTE', 'INCIDENTE', 'CASI_ACCIDENTE')),
  descripcion text not null,
  gravedad text not null default 'LEVE'
    check (gravedad in ('LEVE', 'MODERADA', 'GRAVE', 'FATAL')),
  estado text not null default 'ABIERTO'
    check (estado in ('ABIERTO', 'INVESTIGACION', 'CERRADO')),
  accion_correctiva text,
  centro_costo_id bigint generated always as (obra_id) stored
);

create table if not exists public.epp_entregas (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  trabajador_id uuid references public.trabajadores(id) on delete set null,
  fecha date not null default current_date,
  epp text not null,
  cantidad numeric(10, 2) not null default 1 check (cantidad > 0),
  talla text,
  observacion text,
  centro_costo_id bigint generated always as (obra_id) stored
);

-- ================================================================
-- 8. REQUERIMIENTOS Y DOCUMENTOS DE OBRA
-- ================================================================
create table if not exists public.requerimientos (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  codigo text,
  descripcion text not null,
  material text,
  unidad text,
  cantidad numeric(14, 4) not null default 1 check (cantidad > 0),
  fecha_requerida date,
  prioridad text not null default 'MEDIA' check (prioridad in ('BAJA', 'MEDIA', 'ALTA', 'URGENTE')),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'APROBADO', 'ATENDIDO', 'ANULADO')),
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  solicitado_por uuid references public.staff_profiles(id) on delete set null,
  centro_costo_id bigint generated always as (obra_id) stored
);

create index if not exists requerimientos_obra_idx on public.requerimientos (obra_id, fecha_requerida);

create table if not exists public.documentos_obra (
  id uuid primary key default gen_random_uuid(),
  obra_id bigint not null references public.projects(id) on delete cascade,
  nombre text not null,
  tipo text not null default 'OTRO'
    check (tipo in ('PLANO', 'CONTRATO', 'CERTIFICADO', 'INFORME', 'ACTA', 'OTRO')),
  storage_path text not null,
  descripcion text,
  centro_costo_id bigint generated always as (obra_id) stored
);


-- ================================================================
-- 9. COLUMNAS DE SINCRONIZACIÓN Y AUDITORÍA
-- ================================================================
do $$
declare
  t text;
  part5_tables text[] := array[
    'presupuestos', 'presupuesto_partidas', 'insumos', 'insumo_precios',
    'apu_partidas', 'apu_recursos', 'maquinaria', 'trabajadores', 'obra_personal',
    'cronogramas', 'cronograma_actividades', 'cronograma_dependencias',
    'cuaderno_obra', 'cuaderno_obra_fotos',
    'partes_diarios', 'parte_personal', 'parte_equipos', 'parte_partidas', 'parte_fotos',
    'valorizaciones', 'valorizacion_partidas',
    'protocolos_calidad', 'ensayos_laboratorio', 'no_conformidades',
    'charlas_ssoma', 'charla_asistentes', 'ats_iperc', 'inspecciones_ssoma',
    'incidentes_ssoma', 'epp_entregas', 'requerimientos', 'documentos_obra'
  ];
begin
  foreach t in array part5_tables loop
    execute format('alter table public.%I add column if not exists created_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists created_by uuid', t);
    execute format('alter table public.%I add column if not exists updated_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists updated_by uuid', t);
    execute format('alter table public.%I add column if not exists deleted_at timestamptz', t);
    execute format('alter table public.%I add column if not exists device_id text', t);
    execute format('alter table public.%I add column if not exists sync_status text not null default ''synced''', t);
    execute format('alter table public.%I add column if not exists version integer not null default 1', t);

    execute format('drop trigger if exists %I on public.%I', 'touch_' || t, t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_sync_row()', 'touch_' || t, t);

    execute format('drop trigger if exists %I on public.%I', 'audit_' || t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.audit_trigger()', 'audit_' || t, t);
  end loop;
end $$;

create index if not exists documentos_obra_obra_idx on public.documentos_obra (obra_id, created_at desc);

-- ================================================================
-- 10. HELPERS DE ALCANCE Y PERMISOS
-- ================================================================
create or replace function public.puede_ver_obra(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.tiene_alcance('PROYECTO', p_obra_id);
$$;

create or replace function public.puede_editar_presupuesto(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and public.tiene_permiso('presupuesto.editar'));
$$;

create or replace function public.puede_editar_cronograma(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('presupuesto.editar') or public.tiene_permiso('ejecucion.editar')));
$$;

create or replace function public.puede_ejecutar_obra(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('ejecucion.crear') or public.tiene_permiso('ejecucion.editar')));
$$;

create or replace function public.puede_valorizar_obra(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('valorizacion.crear') or public.tiene_permiso('valorizacion.editar')));
$$;

create or replace function public.puede_editar_cuaderno(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.puede_ejecutar_obra(p_obra_id)
      or (public.tiene_alcance('PROYECTO', p_obra_id) and public.tiene_permiso('presupuesto.editar'));
$$;

create or replace function public.puede_gestionar_calidad(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('ejecucion.crear')
               or public.tiene_permiso('ejecucion.editar')
               or public.tiene_permiso('presupuesto.editar')
               or public.tiene_permiso('personal.editar')));
$$;

create or replace function public.puede_gestionar_ssoma(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('ejecucion.crear')
               or public.tiene_permiso('ejecucion.editar')
               or public.tiene_permiso('personal.crear')
               or public.tiene_permiso('personal.editar')));
$$;

create or replace function public.puede_gestionar_personal_obra(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.puede_ejecutar_obra(p_obra_id)
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('personal.crear') or public.tiene_permiso('personal.editar')));
$$;

create or replace function public.puede_crear_requerimiento(p_obra_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.tiene_alcance('PROYECTO', p_obra_id)
          and (public.tiene_permiso('logistica.crear')
               or public.tiene_permiso('ejecucion.crear')
               or public.tiene_permiso('presupuesto.editar')));
$$;

revoke execute on function public.puede_ver_obra(bigint) from public, anon;
revoke execute on function public.puede_editar_presupuesto(bigint) from public, anon;
revoke execute on function public.puede_editar_cronograma(bigint) from public, anon;
revoke execute on function public.puede_ejecutar_obra(bigint) from public, anon;
revoke execute on function public.puede_valorizar_obra(bigint) from public, anon;
revoke execute on function public.puede_editar_cuaderno(bigint) from public, anon;
revoke execute on function public.puede_gestionar_calidad(bigint) from public, anon;
revoke execute on function public.puede_gestionar_ssoma(bigint) from public, anon;
revoke execute on function public.puede_gestionar_personal_obra(bigint) from public, anon;
revoke execute on function public.puede_crear_requerimiento(bigint) from public, anon;

grant execute on function public.puede_ver_obra(bigint) to authenticated;
grant execute on function public.puede_editar_presupuesto(bigint) to authenticated;
grant execute on function public.puede_editar_cronograma(bigint) to authenticated;
grant execute on function public.puede_ejecutar_obra(bigint) to authenticated;
grant execute on function public.puede_valorizar_obra(bigint) to authenticated;
grant execute on function public.puede_editar_cuaderno(bigint) to authenticated;
grant execute on function public.puede_gestionar_calidad(bigint) to authenticated;
grant execute on function public.puede_gestionar_ssoma(bigint) to authenticated;
grant execute on function public.puede_gestionar_personal_obra(bigint) to authenticated;
grant execute on function public.puede_crear_requerimiento(bigint) to authenticated;

-- ================================================================
-- 11. TRIGGERS DE CÁLCULO, NUMERACIÓN Y PROTECCIÓN
-- ================================================================
create or replace function public.preparar_partida_presupuesto()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  select obra_id into new.centro_costo_id
  from public.presupuestos
  where id = new.presupuesto_id;

  if new.es_titulo then
    new.parcial := coalesce(new.parcial, 0);
  else
    new.parcial := round(coalesce(new.metrado, 0) * coalesce(new.precio_unitario, 0), 2);
  end if;

  new.nivel := greatest(1, length(new.codigo) - length(replace(new.codigo, '.', '')) + 1);
  return new;
end;
$$;

drop trigger if exists preparar_partida_presupuesto on public.presupuesto_partidas;
create trigger preparar_partida_presupuesto
  before insert or update on public.presupuesto_partidas
  for each row execute function public.preparar_partida_presupuesto();

create or replace function public.preparar_parte_hijo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.centro_costo_id := coalesce(
    new.centro_costo_id,
    (select p.obra_id from public.partes_diarios p where p.id = new.parte_id)
  );
  return new;
end;
$$;

drop trigger if exists preparar_parte_personal on public.parte_personal;
create trigger preparar_parte_personal
  before insert or update on public.parte_personal
  for each row execute function public.preparar_parte_hijo();

drop trigger if exists preparar_parte_equipos on public.parte_equipos;
create trigger preparar_parte_equipos
  before insert or update on public.parte_equipos
  for each row execute function public.preparar_parte_hijo();

drop trigger if exists preparar_parte_partidas on public.parte_partidas;
create trigger preparar_parte_partidas
  before insert or update on public.parte_partidas
  for each row execute function public.preparar_parte_hijo();

create or replace function public.preparar_valorizacion_partida()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.centro_costo_id := coalesce(
    new.centro_costo_id,
    (select v.obra_id from public.valorizaciones v where v.id = new.valorizacion_id)
  );
  return new;
end;
$$;

drop trigger if exists preparar_valorizacion_partida on public.valorizacion_partidas;
create trigger preparar_valorizacion_partida
  before insert or update on public.valorizacion_partidas
  for each row execute function public.preparar_valorizacion_partida();

create or replace function public.numerar_asiento_cuaderno()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or new.numero <= 0 then
    perform pg_advisory_xact_lock(hashtext('cuaderno:' || new.obra_id::text));
    select coalesce(max(numero), 0) + 1 into new.numero
    from public.cuaderno_obra
    where obra_id = new.obra_id;
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_asiento_cuaderno on public.cuaderno_obra;
create trigger numerar_asiento_cuaderno
  before insert on public.cuaderno_obra
  for each row execute function public.numerar_asiento_cuaderno();

create or replace function public.numerar_valorizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or new.numero <= 0 then
    perform pg_advisory_xact_lock(hashtext('valorizacion:' || new.obra_id::text));
    select coalesce(max(numero), 0) + 1 into new.numero
    from public.valorizaciones
    where obra_id = new.obra_id;
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_valorizacion on public.valorizaciones;
create trigger numerar_valorizacion
  before insert on public.valorizaciones
  for each row execute function public.numerar_valorizacion();

create or replace function public.numerar_requerimiento()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.codigo is null or btrim(new.codigo) = '' then
    perform pg_advisory_xact_lock(hashtext('requerimiento:' || new.obra_id::text));
    select 'REQ-' || lpad((coalesce(max(
      case when codigo ~ '-[0-9]+$' then substring(codigo from '([0-9]+)$')::integer end
    ), 0) + 1)::text, 4, '0')
    into new.codigo
    from public.requerimientos
    where obra_id = new.obra_id;
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_requerimiento on public.requerimientos;
create trigger numerar_requerimiento
  before insert on public.requerimientos
  for each row execute function public.numerar_requerimiento();

create or replace function public.proteger_presupuesto()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('aicbim.aprobacion_sync', true), '') = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if old.estado in ('EN_REVISION', 'CONGELADO', 'PUBLICADO') then
      raise exception 'No se puede eliminar un presupuesto en revisión o congelado.';
    end if;
    return old;
  end if;

  if old.estado in ('EN_REVISION', 'CONGELADO', 'PUBLICADO')
     and (to_jsonb(new) - array['aprobacion_id']) is distinct from (to_jsonb(old) - array['aprobacion_id']) then
    raise exception 'El presupuesto está en revisión o congelado; crea una nueva revisión para modificarlo.';
  end if;

  return new;
end;
$$;

drop trigger if exists proteger_presupuesto on public.presupuestos;
create trigger proteger_presupuesto
  before update or delete on public.presupuestos
  for each row execute function public.proteger_presupuesto();

create or replace function public.proteger_valorizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('aicbim.aprobacion_sync', true), '') = 'on'
     or coalesce(current_setting('aicbim.cliente_sync', true), '') = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if old.estado in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
      raise exception 'No se puede eliminar una valorización en revisión o aprobada.';
    end if;
    return old;
  end if;

  if old.estado in ('EN_REVISION', 'APROBADO', 'PUBLICADO')
     and (to_jsonb(new) - array['aprobacion_id']) is distinct from (to_jsonb(old) - array['aprobacion_id']) then
    raise exception 'La valorización está en revisión o aprobada; no se puede modificar.';
  end if;

  return new;
end;
$$;

drop trigger if exists proteger_valorizacion on public.valorizaciones;
create trigger proteger_valorizacion
  before update or delete on public.valorizaciones
  for each row execute function public.proteger_valorizacion();

create or replace function public.proteger_asiento_cuaderno()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('aicbim.asiento_sync', true), '') = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if old.estado = 'APROBADO' then
      raise exception 'Un asiento aprobado del cuaderno no se puede eliminar.';
    end if;
    return old;
  end if;

  if old.estado = 'APROBADO' then
    raise exception 'Un asiento aprobado del cuaderno no se puede editar.';
  end if;

  return new;
end;
$$;

drop trigger if exists proteger_asiento_cuaderno on public.cuaderno_obra;
create trigger proteger_asiento_cuaderno
  before update or delete on public.cuaderno_obra
  for each row execute function public.proteger_asiento_cuaderno();

create or replace function public.preparar_actividad_cronograma()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.fecha_fin < new.fecha_inicio then
    raise exception 'La fecha fin de la actividad no puede ser anterior a la fecha inicio.';
  end if;

  new.duracion := greatest(1, (new.fecha_fin - new.fecha_inicio) + 1);

  if new.partida_id is not null and coalesce(new.monto, 0) = 0 then
    select coalesce(parcial, 0) into new.monto
    from public.presupuesto_partidas
    where id = new.partida_id;
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_actividad_cronograma on public.cronograma_actividades;
create trigger preparar_actividad_cronograma
  before insert or update on public.cronograma_actividades
  for each row execute function public.preparar_actividad_cronograma();

create or replace function public.validar_valorizacion_periodo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.periodo_fin < new.periodo_inicio then
    raise exception 'El fin del periodo no puede ser anterior al inicio.';
  end if;
  return new;
end;
$$;

drop trigger if exists validar_valorizacion_periodo on public.valorizaciones;
create trigger validar_valorizacion_periodo
  before insert or update of periodo_inicio, periodo_fin on public.valorizaciones
  for each row execute function public.validar_valorizacion_periodo();

-- ================================================================
-- 12. RECALCULADORES Y RPC DE PRESUPUESTO / APU
-- ================================================================
create or replace function public.recalcular_presupuesto(p_presupuesto_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra_id bigint;
  v_gg numeric(6, 2);
  v_utilidad numeric(6, 2);
  v_igv_pct numeric(6, 2);
  v_costo_directo numeric(14, 2);
  v_gg_monto numeric(14, 2);
  v_utilidad_monto numeric(14, 2);
  v_subtotal numeric(14, 2);
  v_igv numeric(14, 2);
  i integer;
begin
  select obra_id, gastos_generales_pct, utilidad_pct, igv_pct
  into v_obra_id, v_gg, v_utilidad, v_igv_pct
  from public.presupuestos
  where id = p_presupuesto_id;

  if not found then
    raise exception 'El presupuesto no existe.';
  end if;
  if not public.puede_editar_presupuesto(v_obra_id) then
    raise exception 'No autorizado para recalcular este presupuesto.';
  end if;

  update public.presupuesto_partidas
  set parcial = round(coalesce(metrado, 0) * coalesce(precio_unitario, 0), 2)
  where presupuesto_id = p_presupuesto_id
    and not es_titulo;

  for i in 1..20 loop
    update public.presupuesto_partidas p
    set parcial = coalesce(x.suma, 0)
    from (
      select padre_id, sum(parcial) as suma
      from public.presupuesto_partidas
      where presupuesto_id = p_presupuesto_id
        and padre_id is not null
      group by padre_id
    ) x
    where p.id = x.padre_id
      and p.es_titulo
      and p.parcial is distinct from coalesce(x.suma, 0);

    exit when not found;
  end loop;

  update public.presupuesto_partidas p
  set parcial = 0
  where p.presupuesto_id = p_presupuesto_id
    and p.es_titulo
    and not exists (
      select 1 from public.presupuesto_partidas c where c.padre_id = p.id
    );

  select coalesce(sum(parcial), 0) into v_costo_directo
  from public.presupuesto_partidas
  where presupuesto_id = p_presupuesto_id
    and not es_titulo;

  v_gg_monto := round(v_costo_directo * v_gg / 100, 2);
  v_utilidad_monto := round(v_costo_directo * v_utilidad / 100, 2);
  v_subtotal := v_costo_directo + v_gg_monto + v_utilidad_monto;
  v_igv := round(v_subtotal * v_igv_pct / 100, 2);

  update public.presupuestos
  set costo_directo = v_costo_directo,
      gastos_generales = v_gg_monto,
      utilidad = v_utilidad_monto,
      subtotal = v_subtotal,
      igv = v_igv,
      total = v_subtotal + v_igv
  where id = p_presupuesto_id;
end;
$$;

create or replace function public.recalcular_apu(p_apu_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra_id bigint;
  v_mano_obra numeric(14, 2);
begin
  select p.obra_id into v_obra_id
  from public.apu_partidas a
  join public.presupuesto_partidas pp on pp.id = a.partida_id
  join public.presupuestos p on p.id = pp.presupuesto_id
  where a.id = p_apu_id;

  if not found then
    raise exception 'El APU no existe.';
  end if;
  if not public.puede_editar_presupuesto(v_obra_id) then
    raise exception 'No autorizado para recalcular este APU.';
  end if;

  select coalesce(sum(round(cantidad * precio, 2)), 0) into v_mano_obra
  from public.apu_recursos
  where apu_id = p_apu_id and tipo = 'MANO_OBRA';

  update public.apu_recursos
  set costo = case
    when tipo = 'HERRAMIENTA' then round(v_mano_obra * porcentaje / 100, 2)
    else round(cantidad * precio, 2)
  end
  where apu_id = p_apu_id;

  update public.apu_partidas
  set costo_unitario = (
    select coalesce(sum(costo), 0) from public.apu_recursos where apu_id = p_apu_id
  )
  where id = p_apu_id;
end;
$$;

create or replace function public.cargar_partidas_presupuesto(
  p_presupuesto_id uuid,
  p_partidas jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.presupuesto_partidas where presupuesto_id = p_presupuesto_id;

  create temp table if not exists _obras_partidas (
    codigo text,
    padre_codigo text,
    descripcion text,
    unidad text,
    metrado numeric,
    precio_unitario numeric,
    es_titulo boolean,
    orden integer,
    id uuid
  ) on commit drop;

  truncate table _obras_partidas;

  insert into _obras_partidas
    (codigo, padre_codigo, descripcion, unidad, metrado, precio_unitario, es_titulo, orden, id)
  select
    nullif(btrim(x.item->>'codigo'), ''),
    nullif(btrim(x.item->>'padre_codigo'), ''),
    coalesce(nullif(btrim(x.item->>'descripcion'), ''), 'Sin descripción'),
    nullif(btrim(x.item->>'unidad'), ''),
    nullif(x.item->>'metrado', '')::numeric,
    nullif(x.item->>'precio_unitario', '')::numeric,
    coalesce(
      (x.item->>'es_titulo')::boolean,
      nullif(x.item->>'unidad', '') is null
      and nullif(x.item->>'metrado', '') is null
      and nullif(x.item->>'precio_unitario', '') is null
    ),
    coalesce(nullif(x.item->>'orden', '')::integer, x.ord::integer),
    gen_random_uuid()
  from jsonb_array_elements(p_partidas) with ordinality as x(item, ord);

  if exists (select 1 from _obras_partidas where codigo is null) then
    raise exception 'Todas las partidas deben tener código.';
  end if;
  if exists (
    select 1 from _obras_partidas a
    join _obras_partidas b on a.codigo = b.codigo and a.id <> b.id
  ) then
    raise exception 'Hay códigos de partida repetidos.';
  end if;

  insert into public.presupuesto_partidas
    (id, presupuesto_id, padre_id, codigo, descripcion, unidad, metrado, precio_unitario, es_titulo, orden)
  select
    a.id, p_presupuesto_id,
    (select b.id from _obras_partidas b where b.codigo = a.padre_codigo),
    a.codigo, a.descripcion, a.unidad, a.metrado, a.precio_unitario, a.es_titulo, a.orden
  from _obras_partidas a;
end;
$$;

create or replace function public.crear_presupuesto(
  p_obra_id bigint,
  p_tipo text,
  p_partidas jsonb,
  p_gg_pct numeric default 10,
  p_utilidad_pct numeric default 10,
  p_igv_pct numeric default 18,
  p_origen text default 'EXCEL'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_presupuesto_id uuid;
  v_revision integer;
begin
  if p_tipo not in ('CONTRACTUAL', 'META') then
    raise exception 'Tipo de presupuesto inválido.';
  end if;
  if not public.puede_editar_presupuesto(p_obra_id) then
    raise exception 'No autorizado para crear presupuestos de esta obra.';
  end if;
  if p_partidas is null or jsonb_typeof(p_partidas) <> 'array' or jsonb_array_length(p_partidas) = 0 then
    raise exception 'El presupuesto no tiene partidas.';
  end if;

  select coalesce(max(revision), 0) + 1 into v_revision
  from public.presupuestos
  where obra_id = p_obra_id and tipo = p_tipo;

  insert into public.presupuestos
    (obra_id, tipo, revision, estado, origen, gastos_generales_pct, utilidad_pct, igv_pct)
  values
    (p_obra_id, p_tipo, v_revision, 'BORRADOR', p_origen, p_gg_pct, p_utilidad_pct, p_igv_pct)
  returning id into v_presupuesto_id;

  perform public.cargar_partidas_presupuesto(v_presupuesto_id, p_partidas);
  perform public.recalcular_presupuesto(v_presupuesto_id);
  return v_presupuesto_id;
end;
$$;

create or replace function public.reemplazar_partidas_presupuesto(
  p_presupuesto_id uuid,
  p_partidas jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra_id bigint;
  v_estado text;
begin
  select obra_id, estado into v_obra_id, v_estado
  from public.presupuestos
  where id = p_presupuesto_id;

  if not found then
    raise exception 'El presupuesto no existe.';
  end if;
  if v_estado not in ('BORRADOR', 'OBSERVADO') then
    raise exception 'Solo se puede editar un presupuesto en borrador u observado.';
  end if;
  if not public.puede_editar_presupuesto(v_obra_id) then
    raise exception 'No autorizado para editar este presupuesto.';
  end if;

  perform public.cargar_partidas_presupuesto(p_presupuesto_id, p_partidas);
  perform public.recalcular_presupuesto(p_presupuesto_id);
end;
$$;

create or replace function public.actualizar_totales_presupuesto(
  p_presupuesto_id uuid,
  p_gg_pct numeric,
  p_utilidad_pct numeric,
  p_igv_pct numeric
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_obra_id bigint;
  v_estado text;
begin
  select obra_id, estado into v_obra_id, v_estado
  from public.presupuestos
  where id = p_presupuesto_id;

  if not found then
    raise exception 'El presupuesto no existe.';
  end if;
  if v_estado not in ('BORRADOR', 'OBSERVADO') then
    raise exception 'Solo se puede editar un presupuesto en borrador u observado.';
  end if;
  if not public.puede_editar_presupuesto(v_obra_id) then
    raise exception 'No autorizado para editar este presupuesto.';
  end if;

  update public.presupuestos
  set gastos_generales_pct = greatest(0, coalesce(p_gg_pct, 0)),
      utilidad_pct = greatest(0, coalesce(p_utilidad_pct, 0)),
      igv_pct = greatest(0, coalesce(p_igv_pct, 0))
  where id = p_presupuesto_id;

  perform public.recalcular_presupuesto(p_presupuesto_id);
end;
$$;

revoke execute on function public.recalcular_presupuesto(uuid) from public, anon;
revoke execute on function public.recalcular_apu(uuid) from public, anon;
revoke execute on function public.cargar_partidas_presupuesto(uuid, jsonb) from public, anon;
revoke execute on function public.crear_presupuesto(bigint, text, jsonb, numeric, numeric, numeric, text) from public, anon;
revoke execute on function public.reemplazar_partidas_presupuesto(uuid, jsonb) from public, anon;
revoke execute on function public.actualizar_totales_presupuesto(uuid, numeric, numeric, numeric) from public, anon;

grant execute on function public.recalcular_presupuesto(uuid) to authenticated;
grant execute on function public.recalcular_apu(uuid) to authenticated;
grant execute on function public.crear_presupuesto(bigint, text, jsonb, numeric, numeric, numeric, text) to authenticated;
grant execute on function public.reemplazar_partidas_presupuesto(uuid, jsonb) to authenticated;
grant execute on function public.actualizar_totales_presupuesto(uuid, numeric, numeric, numeric) to authenticated;

-- ================================================================
-- 13. RPC DE APROBACIÓN, VALORIZACIÓN Y CUADERNO
-- ================================================================
create or replace function public.enviar_presupuesto_aprobacion(p_presupuesto_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_presupuesto record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_presupuesto from public.presupuestos where id = p_presupuesto_id for update;
  if not found then
    raise exception 'El presupuesto no existe.';
  end if;
  if not public.puede_editar_presupuesto(v_presupuesto.obra_id) then
    raise exception 'No autorizado para enviar este presupuesto.';
  end if;
  if not (public.tiene_permiso('presupuesto.enviar') or public.es_gerente()) then
    raise exception 'No autorizado para enviar presupuestos a aprobación.';
  end if;
  if v_presupuesto.estado not in ('BORRADOR', 'OBSERVADO') then
    raise exception 'El presupuesto ya está en revisión o aprobado.';
  end if;
  if not exists (
    select 1 from public.presupuesto_partidas
    where presupuesto_id = p_presupuesto_id and not es_titulo
  ) then
    raise exception 'Agrega partidas antes de enviar el presupuesto.';
  end if;

  if v_presupuesto.aprobacion_id is not null then
    select estado into v_existente from public.aprobaciones where id = v_presupuesto.aprobacion_id;
  end if;
  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para este presupuesto.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'presupuesto',
    p_presupuesto_id::text,
    'Presupuesto ' || v_presupuesto.tipo || ' · ' || (
      select title from public.projects where id = v_presupuesto.obra_id
    ),
    v_presupuesto.obra_id
  );

  update public.presupuestos
  set aprobacion_id = v_aprobacion_id,
      estado = 'EN_REVISION'
  where id = p_presupuesto_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

create or replace function public.enviar_valorizacion_aprobacion(p_id bigint)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_valorizacion record;
  v_aprobacion_id uuid;
  v_existente text;
begin
  select * into v_valorizacion from public.valorizaciones where id = p_id for update;
  if not found then
    raise exception 'La valorización no existe.';
  end if;
  if not public.puede_valorizar_obra(v_valorizacion.obra_id) then
    raise exception 'No autorizado para enviar esta valorización.';
  end if;
  if not (public.tiene_permiso('valorizacion.enviar') or public.es_gerente()) then
    raise exception 'No autorizado para enviar valorizaciones a aprobación.';
  end if;
  if v_valorizacion.estado not in ('BORRADOR', 'OBSERVADO') then
    raise exception 'La valorización ya está en revisión o aprobada.';
  end if;

  if v_valorizacion.aprobacion_id is not null then
    select estado into v_existente from public.aprobaciones where id = v_valorizacion.aprobacion_id;
  end if;
  if v_existente in ('EN_REVISION', 'APROBADO', 'PUBLICADO') then
    raise exception 'Ya existe una aprobación vigente para esta valorización.';
  end if;

  v_aprobacion_id := public.crear_aprobacion(
    'valorizacion',
    p_id::text,
    'Valorización N° ' || v_valorizacion.numero || ' · ' || (
      select title from public.projects where id = v_valorizacion.obra_id
    ),
    v_valorizacion.obra_id
  );

  update public.valorizaciones
  set aprobacion_id = v_aprobacion_id,
      estado = 'EN_REVISION'
  where id = p_id;

  perform public.enviar_aprobacion(v_aprobacion_id);
  return v_aprobacion_id;
end;
$$;

create or replace function public.aprobar_asiento_cuaderno(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_asiento record;
begin
  select * into v_asiento from public.cuaderno_obra where id = p_id for update;
  if not found then
    raise exception 'El asiento del cuaderno no existe.';
  end if;
  if not public.puede_editar_cuaderno(v_asiento.obra_id) then
    raise exception 'No autorizado para aprobar este asiento.';
  end if;
  if v_asiento.estado = 'APROBADO' then
    return;
  end if;

  perform set_config('aicbim.asiento_sync', 'on', true);
  update public.cuaderno_obra
  set estado = 'APROBADO',
      aprobado_por = auth.uid(),
      aprobado_en = now()
  where id = p_id;
  perform set_config('aicbim.asiento_sync', 'off', true);
end;
$$;

create or replace function public.generar_valorizacion(
  p_obra_id bigint,
  p_periodo_inicio date,
  p_periodo_fin date,
  p_adelanto_pct numeric default 0,
  p_retencion_pct numeric default 5,
  p_igv_pct numeric default 18
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_presupuesto record;
  v_valorizacion_id bigint;
  v_numero integer;
  v_valorizado numeric(14, 2);
  v_anterior numeric(14, 2);
  v_acumulado numeric(14, 2);
  v_avance numeric(8, 4);
  v_amortizacion numeric(14, 2);
  v_retencion numeric(14, 2);
  v_subtotal numeric(14, 2);
  v_igv numeric(14, 2);
begin
  if not public.puede_valorizar_obra(p_obra_id) then
    raise exception 'No autorizado para generar valorizaciones de esta obra.';
  end if;
  if p_periodo_inicio is null or p_periodo_fin is null then
    raise exception 'Debes indicar el periodo de la valorización.';
  end if;
  if p_periodo_fin < p_periodo_inicio then
    raise exception 'El fin del periodo no puede ser anterior al inicio.';
  end if;
  if exists (
    select 1 from public.valorizaciones
    where obra_id = p_obra_id
      and periodo_inicio = p_periodo_inicio
      and periodo_fin = p_periodo_fin
      and estado <> 'ANULADO'
  ) then
    raise exception 'Ya existe una valorización para ese periodo.';
  end if;

  select * into v_presupuesto
  from public.presupuestos
  where obra_id = p_obra_id and tipo = 'CONTRACTUAL'
  order by revision desc
  limit 1;

  if not found then
    raise exception 'La obra no tiene presupuesto contractual.';
  end if;

  perform pg_advisory_xact_lock(hashtext('valorizacion:' || p_obra_id::text));
  select coalesce(max(numero), 0) + 1 into v_numero
  from public.valorizaciones where obra_id = p_obra_id;

  insert into public.valorizaciones
    (obra_id, numero, periodo_inicio, periodo_fin, estado,
     adelanto_pct, retencion_pct, igv_pct)
  values
    (p_obra_id, v_numero, p_periodo_inicio, p_periodo_fin, 'BORRADOR',
     greatest(0, coalesce(p_adelanto_pct, 0)),
     greatest(0, coalesce(p_retencion_pct, 5)),
     greatest(0, coalesce(p_igv_pct, 18)))
  returning id into v_valorizacion_id;

  insert into public.valorizacion_partidas
    (valorizacion_id, partida_id, metrado_anterior, metrado_periodo, metrado_acumulado,
     precio_unitario, monto_anterior, monto_periodo, monto_acumulado, avance_pct)
  select
    v_valorizacion_id,
    pp.id,
    coalesce(e.anterior, 0),
    coalesce(e.periodo, 0),
    coalesce(e.anterior, 0) + coalesce(e.periodo, 0),
    coalesce(pp.precio_unitario, 0),
    round(coalesce(e.anterior, 0) * coalesce(pp.precio_unitario, 0), 2),
    round(coalesce(e.periodo, 0) * coalesce(pp.precio_unitario, 0), 2),
    round((coalesce(e.anterior, 0) + coalesce(e.periodo, 0)) * coalesce(pp.precio_unitario, 0), 2),
    case when coalesce(pp.metrado, 0) > 0
      then round(((coalesce(e.anterior, 0) + coalesce(e.periodo, 0)) / pp.metrado) * 100, 4)
      else 0 end
  from public.presupuesto_partidas pp
  left join (
    select
      parte_partida.partida_id,
      sum(case when parte.fecha < p_periodo_inicio then parte_partida.metrado_ejecutado else 0 end) as anterior,
      sum(case when parte.fecha between p_periodo_inicio and p_periodo_fin then parte_partida.metrado_ejecutado else 0 end) as periodo
    from public.parte_partidas parte_partida
    join public.partes_diarios parte on parte.id = parte_partida.parte_id
    where parte.obra_id = p_obra_id
      and parte.estado <> 'ANULADO'
    group by parte_partida.partida_id
  ) e on e.partida_id = pp.id
  where pp.presupuesto_id = v_presupuesto.id
    and not pp.es_titulo;

  select
    coalesce(sum(monto_anterior), 0),
    coalesce(sum(monto_periodo), 0),
    coalesce(sum(monto_acumulado), 0)
  into v_anterior, v_valorizado, v_acumulado
  from public.valorizacion_partidas
  where valorizacion_id = v_valorizacion_id;

  if v_valorizado <= 0 then
    raise exception 'No hay metrados ejecutados en el periodo seleccionado.';
  end if;

  v_avance := case when coalesce(v_presupuesto.costo_directo, 0) > 0
    then round(v_acumulado / v_presupuesto.costo_directo * 100, 4)
    else 0 end;
  v_amortizacion := round(v_valorizado * greatest(0, coalesce(p_adelanto_pct, 0)) / 100, 2);
  v_retencion := round(v_valorizado * greatest(0, coalesce(p_retencion_pct, 5)) / 100, 2);
  v_subtotal := v_valorizado - v_amortizacion - v_retencion;
  v_igv := round(v_subtotal * greatest(0, coalesce(p_igv_pct, 18)) / 100, 2);

  update public.valorizaciones
  set metrado_valorizado = v_valorizado,
      acumulado_anterior = v_anterior,
      acumulado_actual = v_acumulado,
      avance_pct = v_avance,
      amortizacion_adelanto = v_amortizacion,
      retencion = v_retencion,
      subtotal = v_subtotal,
      igv = v_igv,
      total = v_subtotal + v_igv
  where id = v_valorizacion_id;

  return v_valorizacion_id;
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

create or replace function public.obras_sync_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_estado text;
begin
  if new.estado is not distinct from old.estado then
    return new;
  end if;

  perform set_config('aicbim.aprobacion_sync', 'on', true);

  if new.entidad = 'presupuesto' then
    v_estado := case new.estado
      when 'EN_REVISION' then 'EN_REVISION'
      when 'OBSERVADO' then 'OBSERVADO'
      when 'APROBADO' then 'CONGELADO'
      when 'PUBLICADO' then 'CONGELADO'
      when 'ANULADO' then 'BORRADOR'
      else null
    end;

    if v_estado is not null then
      update public.presupuestos
      set estado = v_estado,
          aprobado_en = case when new.estado in ('APROBADO', 'PUBLICADO')
            then coalesce(aprobado_en, new.resuelto_en, now()) else aprobado_en end,
          publicado_en = case when new.estado = 'PUBLICADO'
            then coalesce(publicado_en, new.resuelto_en, now()) else publicado_en end
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;

  elsif new.entidad = 'cronograma' then
    v_estado := case new.estado
      when 'EN_REVISION' then 'EN_REVISION'
      when 'OBSERVADO' then 'OBSERVADO'
      when 'APROBADO' then 'CONGELADO'
      when 'PUBLICADO' then 'CONGELADO'
      when 'ANULADO' then 'BORRADOR'
      else null
    end;

    if v_estado is not null then
      update public.cronogramas
      set estado = v_estado,
          aprobado_en = case when new.estado in ('APROBADO', 'PUBLICADO')
            then coalesce(aprobado_en, new.resuelto_en, now()) else aprobado_en end,
          publicado_en = case when new.estado = 'PUBLICADO'
            then coalesce(publicado_en, new.resuelto_en, now()) else publicado_en end
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;

  elsif new.entidad = 'valorizacion' then
    v_estado := case new.estado
      when 'EN_REVISION' then 'EN_REVISION'
      when 'OBSERVADO' then 'OBSERVADO'
      when 'APROBADO' then 'APROBADO'
      when 'PUBLICADO' then 'PUBLICADO'
      when 'ANULADO' then 'ANULADO'
      else null
    end;

    if v_estado is not null then
      update public.valorizaciones
      set estado = v_estado,
          aprobado_en = case when new.estado in ('APROBADO', 'PUBLICADO')
            then coalesce(aprobado_en, new.resuelto_en, now()) else aprobado_en end,
          publicado_en = case when new.estado = 'PUBLICADO'
            then coalesce(publicado_en, new.resuelto_en, now()) else publicado_en end
      where id = public.aprobacion_bigint(new.entidad_id);
    end if;

  elsif new.entidad = 'requerimiento' then
    v_estado := case new.estado
      when 'EN_REVISION' then 'EN_REVISION'
      when 'OBSERVADO' then 'EN_REVISION'
      when 'APROBADO' then 'APROBADO'
      when 'PUBLICADO' then 'APROBADO'
      when 'ANULADO' then 'ANULADO'
      else null
    end;

    if v_estado is not null then
      update public.requerimientos
      set estado = v_estado
      where id = public.aprobacion_uuid(new.entidad_id);
    end if;
  end if;

  perform set_config('aicbim.aprobacion_sync', 'off', true);
  return new;
end;
$$;

drop trigger if exists obras_sync_aprobacion on public.aprobaciones;
create trigger obras_sync_aprobacion
  after update of estado on public.aprobaciones
  for each row execute function public.obras_sync_aprobacion();

create or replace function public.cliente_responder_valorizacion(
  p_id bigint,
  p_estado text,
  p_comentario text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_valorizacion record;
begin
  if p_estado not in ('CONFORME', 'OBSERVADO') then
    raise exception 'Respuesta de cliente inválida.';
  end if;

  select v.*, p.client_id into v_valorizacion
  from public.valorizaciones v
  join public.projects p on p.id = v.obra_id
  where v.id = p_id;

  if not found then
    raise exception 'La valorización no existe.';
  end if;
  if not exists (
    select 1 from public.clients c
    where c.id = v_valorizacion.client_id
      and c.auth_user_id = auth.uid()
  ) then
    raise exception 'No autorizado para responder esta valorización.';
  end if;
  if v_valorizacion.estado not in ('APROBADO', 'PUBLICADO') then
    raise exception 'La valorización aún no está disponible para el cliente.';
  end if;

  perform set_config('aicbim.cliente_sync', 'on', true);
  update public.valorizaciones
  set cliente_estado = p_estado,
      cliente_comentario = nullif(btrim(coalesce(p_comentario, '')), ''),
      cliente_respondido_en = now()
  where id = p_id;
  perform set_config('aicbim.cliente_sync', 'off', true);
end;
$$;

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
  if exists (select 1 from public.projects where contract_id = p_contract_id and service_line = 'obra') then
    raise exception 'El contrato ya tiene una obra asociada.';
  end if;

  v_codigo := 'OBR-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into public.projects
    (project_code, title, discipline, status, progress, user_id, client_id,
     service_line, contract_id, contract_number, tipo, estado,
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
    v_contrato.id,
    v_contrato.contract_number,
    'OBRA',
    'EN_EJECUCION',
    coalesce(p_fecha_inicio, current_date),
    coalesce(p_fecha_inicio, current_date) + greatest(coalesce(p_plazo_dias, 30), 1),
    greatest(coalesce(p_plazo_dias, 30), 1),
    greatest(coalesce(p_monto_contrato, 0), 0),
    coalesce(p_fecha_inicio, current_date),
    null
  from public.clients c
  where c.id = v_contrato.client_id
  returning id into v_obra_id;

  if v_obra_id is null then
    raise exception 'No se pudo crear la obra: el contrato no tiene cliente válido.';
  end if;

  update public.projects
  set centro_costo_id = v_obra_id
  where id = v_obra_id;

  return v_obra_id;
end;
$$;

create or replace function public.recalcular_avance_obra(p_obra_id bigint)
returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  v_avance numeric(8, 4);
begin
  if not public.puede_valorizar_obra(p_obra_id) then
    raise exception 'No autorizado para recalcular el avance de esta obra.';
  end if;

  select coalesce(max(avance_pct), 0) into v_avance
  from public.valorizaciones
  where obra_id = p_obra_id
    and estado in ('APROBADO', 'PUBLICADO');

  update public.projects
  set progress = least(1, greatest(0, round(v_avance / 100, 4)))
  where id = p_obra_id;

  return v_avance;
end;
$$;

revoke execute on function public.enviar_presupuesto_aprobacion(uuid) from public, anon;
revoke execute on function public.enviar_valorizacion_aprobacion(bigint) from public, anon;
revoke execute on function public.aprobar_asiento_cuaderno(uuid) from public, anon;
revoke execute on function public.generar_valorizacion(bigint, date, date, numeric, numeric, numeric) from public, anon;
revoke execute on function public.cliente_responder_valorizacion(bigint, text, text) from public, anon;
revoke execute on function public.crear_obra_desde_contrato(uuid, text, date, integer, numeric) from public, anon;
revoke execute on function public.recalcular_avance_obra(bigint) from public, anon;

grant execute on function public.enviar_presupuesto_aprobacion(uuid) to authenticated;
grant execute on function public.enviar_valorizacion_aprobacion(bigint) to authenticated;
grant execute on function public.aprobar_asiento_cuaderno(uuid) to authenticated;
grant execute on function public.generar_valorizacion(bigint, date, date, numeric, numeric, numeric) to authenticated;
grant execute on function public.cliente_responder_valorizacion(bigint, text, text) to authenticated;
grant execute on function public.crear_obra_desde_contrato(uuid, text, date, integer, numeric) to authenticated;
grant execute on function public.recalcular_avance_obra(bigint) to authenticated;

-- ================================================================
-- 14. RLS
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
      or public.tiene_permiso('maquinaria.editar');
$$;

revoke execute on function public.puede_gestionar_catalogo_obras() from public, anon;
grant execute on function public.puede_gestionar_catalogo_obras() to authenticated;

alter table public.presupuestos enable row level security;
alter table public.presupuesto_partidas enable row level security;
alter table public.insumos enable row level security;
alter table public.insumo_precios enable row level security;
alter table public.apu_partidas enable row level security;
alter table public.apu_recursos enable row level security;
alter table public.maquinaria enable row level security;
alter table public.trabajadores enable row level security;
alter table public.obra_personal enable row level security;
alter table public.cronogramas enable row level security;
alter table public.cronograma_actividades enable row level security;
alter table public.cronograma_dependencias enable row level security;
alter table public.cuaderno_obra enable row level security;
alter table public.cuaderno_obra_fotos enable row level security;
alter table public.partes_diarios enable row level security;
alter table public.parte_personal enable row level security;
alter table public.parte_equipos enable row level security;
alter table public.parte_partidas enable row level security;
alter table public.parte_fotos enable row level security;
alter table public.valorizaciones enable row level security;
alter table public.valorizacion_partidas enable row level security;
alter table public.protocolos_calidad enable row level security;
alter table public.ensayos_laboratorio enable row level security;
alter table public.no_conformidades enable row level security;
alter table public.charlas_ssoma enable row level security;
alter table public.charla_asistentes enable row level security;
alter table public.ats_iperc enable row level security;
alter table public.inspecciones_ssoma enable row level security;
alter table public.incidentes_ssoma enable row level security;
alter table public.epp_entregas enable row level security;
alter table public.requerimientos enable row level security;
alter table public.documentos_obra enable row level security;

-- Políticas SELECT y escritura para tablas con obra_id directo.
do $$
declare
  t text;
  helper text;
begin
  for t, helper in
    select * from (values
      ('presupuestos', 'puede_editar_presupuesto'),
      ('obra_personal', 'puede_gestionar_personal_obra'),
      ('cronogramas', 'puede_editar_cronograma'),
      ('cuaderno_obra', 'puede_editar_cuaderno'),
      ('partes_diarios', 'puede_ejecutar_obra'),
      ('valorizaciones', 'puede_valorizar_obra'),
      ('protocolos_calidad', 'puede_gestionar_calidad'),
      ('ensayos_laboratorio', 'puede_gestionar_calidad'),
      ('no_conformidades', 'puede_gestionar_calidad'),
      ('charlas_ssoma', 'puede_gestionar_ssoma'),
      ('ats_iperc', 'puede_gestionar_ssoma'),
      ('inspecciones_ssoma', 'puede_gestionar_ssoma'),
      ('incidentes_ssoma', 'puede_gestionar_ssoma'),
      ('epp_entregas', 'puede_gestionar_ssoma'),
      ('documentos_obra', 'puede_ejecutar_obra')
    ) v(t, helper)
  loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (public.puede_ver_obra(obra_id))',
      t || '_select', t
    );

    execute format('drop policy if exists %I on public.%I', t || '_write', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (public.%I(obra_id)) with check (public.%I(obra_id))',
      t || '_write', t, helper, helper
    );
  end loop;
end $$;

-- Políticas SELECT y escritura para tablas hijas.
do $$
declare
  t text;
  expr text;
  helper text;
begin
  for t, expr, helper in
    select * from (values
      ('presupuesto_partidas',
       '(select p.obra_id from public.presupuestos p where p.id = presupuesto_id)',
       'puede_editar_presupuesto'),
      ('apu_partidas',
       '(select p.obra_id from public.presupuesto_partidas pp join public.presupuestos p on p.id = pp.presupuesto_id where pp.id = partida_id)',
       'puede_editar_presupuesto'),
      ('apu_recursos',
       '(select p.obra_id from public.apu_partidas a join public.presupuesto_partidas pp on pp.id = a.partida_id join public.presupuestos p on p.id = pp.presupuesto_id where a.id = apu_id)',
       'puede_editar_presupuesto'),
      ('cronograma_actividades',
       '(select c.obra_id from public.cronogramas c where c.id = cronograma_id)',
       'puede_editar_cronograma'),
      ('cronograma_dependencias',
       '(select c.obra_id from public.cronogramas c where c.id = cronograma_id)',
       'puede_editar_cronograma'),
      ('cuaderno_obra_fotos',
       '(select c.obra_id from public.cuaderno_obra c where c.id = asiento_id)',
       'puede_editar_cuaderno'),
      ('parte_personal',
       '(select p.obra_id from public.partes_diarios p where p.id = parte_id)',
       'puede_ejecutar_obra'),
      ('parte_equipos',
       '(select p.obra_id from public.partes_diarios p where p.id = parte_id)',
       'puede_ejecutar_obra'),
      ('parte_partidas',
       '(select p.obra_id from public.partes_diarios p where p.id = parte_id)',
       'puede_ejecutar_obra'),
      ('parte_fotos',
       '(select p.obra_id from public.partes_diarios p where p.id = parte_id)',
       'puede_ejecutar_obra'),
      ('valorizacion_partidas',
       '(select v.obra_id from public.valorizaciones v where v.id = valorizacion_id)',
       'puede_valorizar_obra'),
      ('charla_asistentes',
       '(select c.obra_id from public.charlas_ssoma c where c.id = charla_id)',
       'puede_gestionar_ssoma')
    ) v(t, expr, helper)
  loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (public.puede_ver_obra(%s))',
      t || '_select', t, expr
    );

    execute format('drop policy if exists %I on public.%I', t || '_write', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (public.%I(%s)) with check (public.%I(%s))',
      t || '_write', t, helper, expr, helper, expr
    );
  end loop;
end $$;

-- Catálogos globales: lectura para todo el personal, escritura por rol.
do $$
declare
  t text;
begin
  foreach t in array array['insumos', 'insumo_precios', 'maquinaria', 'trabajadores'] loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (true)',
      t || '_select', t
    );

    execute format('drop policy if exists %I on public.%I', t || '_write', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (public.puede_gestionar_catalogo_obras()) with check (public.puede_gestionar_catalogo_obras())',
      t || '_write', t
    );
  end loop;
end $$;

-- Requerimientos: lectura por alcance; creación por permiso; edición del autor,
-- logística o Gerencia.
drop policy if exists requerimientos_select on public.requerimientos;
create policy requerimientos_select on public.requerimientos
  for select to authenticated
  using (public.puede_ver_obra(obra_id));

drop policy if exists requerimientos_insert on public.requerimientos;
create policy requerimientos_insert on public.requerimientos
  for insert to authenticated
  with check (public.puede_crear_requerimiento(obra_id));

drop policy if exists requerimientos_update on public.requerimientos;
create policy requerimientos_update on public.requerimientos
  for update to authenticated
  using (
    public.puede_crear_requerimiento(obra_id)
    and (
      created_by = auth.uid()
      or public.es_gerente()
      or public.tiene_permiso('logistica.editar')
    )
  )
  with check (
    public.puede_crear_requerimiento(obra_id)
    and (
      created_by = auth.uid()
      or public.es_gerente()
      or public.tiene_permiso('logistica.editar')
    )
  );

drop policy if exists requerimientos_delete on public.requerimientos;
create policy requerimientos_delete on public.requerimientos
  for delete to authenticated
  using (
    public.es_gerente()
    or (
      public.puede_crear_requerimiento(obra_id)
      and created_by = auth.uid()
      and estado = 'BORRADOR'
    )
  );

-- El cliente solo ve valorizaciones aprobadas/publicadas de sus proyectos.
drop policy if exists valorizaciones_select_cliente on public.valorizaciones;
create policy valorizaciones_select_cliente on public.valorizaciones
  for select to authenticated
  using (
    estado in ('APROBADO', 'PUBLICADO')
    and exists (
      select 1
      from public.projects p
      join public.clients c on c.id = p.client_id
      where p.id = valorizaciones.obra_id
        and c.auth_user_id = auth.uid()
    )
  );

drop policy if exists valorizacion_partidas_select_cliente on public.valorizacion_partidas;
create policy valorizacion_partidas_select_cliente on public.valorizacion_partidas
  for select to authenticated
  using (
    exists (
      select 1
      from public.valorizaciones v
      join public.projects p on p.id = v.obra_id
      join public.clients c on c.id = p.client_id
      where v.id = valorizacion_partidas.valorizacion_id
        and v.estado in ('APROBADO', 'PUBLICADO')
        and c.auth_user_id = auth.uid()
    )
  );

-- ================================================================
-- 15. VISTAS DE APOYO
-- ================================================================
create or replace view public.vw_obras_resumen
with (security_invoker = true) as
select
  p.id,
  p.project_code,
  p.title,
  p.status,
  p.estado,
  p.progress,
  p.client_id,
  p.contract_id,
  p.contract_number,
  p.fecha_inicio,
  p.fecha_fin,
  p.fecha_entrega_terreno,
  p.plazo_dias,
  p.monto_contrato,
  p.residente_id,
  p.supervisor_externo,
  coalesce(c.company_name, c.full_name) as cliente_nombre,
  pr.id as presupuesto_id,
  pr.revision as presupuesto_revision,
  pr.estado as presupuesto_estado,
  pr.total as presupuesto_total,
  coalesce(v.monto_valorizado, 0) as monto_valorizado,
  coalesce(v.ultima_valorizacion, 0) as ultima_valorizacion,
  coalesce(r.pendientes, 0) as requerimientos_pendientes,
  coalesce(calidad.abiertos, 0) as calidad_abiertos,
  coalesce(ssoma.abiertos, 0) as ssoma_abiertos
from public.projects p
left join public.clients c on c.id = p.client_id
left join lateral (
  select x.id, x.revision, x.estado, x.total
  from public.presupuestos x
  where x.obra_id = p.id and x.tipo = 'CONTRACTUAL'
  order by x.revision desc
  limit 1
) pr on true
left join lateral (
  select
    sum(vp.monto_periodo) as monto_valorizado,
    max(v.numero) as ultima_valorizacion
  from public.valorizaciones v
  join public.valorizacion_partidas vp on vp.valorizacion_id = v.id
  where v.obra_id = p.id and v.estado in ('APROBADO', 'PUBLICADO')
) v on true
left join lateral (
  select count(*) as pendientes
  from public.requerimientos r
  where r.obra_id = p.id and r.estado in ('BORRADOR', 'EN_REVISION', 'APROBADO')
) r on true
left join lateral (
  select count(*) as abiertos
  from public.protocolos_calidad pc
  where pc.obra_id = p.id and pc.estado in ('PENDIENTE', 'EN_PROCESO', 'NO_CONFORME')
) calidad on true
left join lateral (
  select count(*) as abiertos
  from public.inspecciones_ssoma ins
  where ins.obra_id = p.id and ins.estado in ('ABIERTA', 'EN_TRATAMIENTO')
) ssoma on true
where p.service_line = 'obra';

grant select on public.vw_obras_resumen to authenticated;

-- ================================================================
-- 16. STORAGE DE OBRAS
-- ================================================================
insert into storage.buckets (id, name, public)
values ('obras', 'obras', false)
on conflict (id) do update set public = false;

drop policy if exists obras_storage_select on storage.objects;
create policy obras_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'obras'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_ver_obra(((storage.foldername(name))[1])::bigint)
  );

drop policy if exists obras_storage_insert on storage.objects;
create policy obras_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'obras'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and (
      public.puede_ejecutar_obra(((storage.foldername(name))[1])::bigint)
      or public.puede_editar_presupuesto(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_calidad(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_ssoma(((storage.foldername(name))[1])::bigint)
    )
  );

drop policy if exists obras_storage_update on storage.objects;
create policy obras_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'obras'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and (
      public.puede_ejecutar_obra(((storage.foldername(name))[1])::bigint)
      or public.puede_editar_presupuesto(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_calidad(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_ssoma(((storage.foldername(name))[1])::bigint)
    )
  );

drop policy if exists obras_storage_delete on storage.objects;
create policy obras_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'obras'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and (
      public.puede_ejecutar_obra(((storage.foldername(name))[1])::bigint)
      or public.puede_editar_presupuesto(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_calidad(((storage.foldername(name))[1])::bigint)
      or public.puede_gestionar_ssoma(((storage.foldername(name))[1])::bigint)
    )
  );

-- ================================================================
-- 17. GRANTS Y CIERRE
-- ================================================================
do $$
declare
  t text;
  tablas text[] := array[
    'presupuestos', 'presupuesto_partidas', 'insumos', 'insumo_precios',
    'apu_partidas', 'apu_recursos', 'maquinaria', 'trabajadores', 'obra_personal',
    'cronogramas', 'cronograma_actividades', 'cronograma_dependencias',
    'cuaderno_obra', 'cuaderno_obra_fotos',
    'partes_diarios', 'parte_personal', 'parte_equipos', 'parte_partidas', 'parte_fotos',
    'valorizaciones', 'valorizacion_partidas',
    'protocolos_calidad', 'ensayos_laboratorio', 'no_conformidades',
    'charlas_ssoma', 'charla_asistentes', 'ats_iperc', 'inspecciones_ssoma',
    'incidentes_ssoma', 'epp_entregas', 'requerimientos', 'documentos_obra'
  ];
begin
  foreach t in array tablas loop
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

grant usage, select on sequence public.valorizaciones_id_seq to authenticated;

notify pgrst, 'reload schema';

commit;






