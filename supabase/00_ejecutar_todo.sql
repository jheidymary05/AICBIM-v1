-- ============================================================================
-- AIC BIM · APLICAR TODO EN SUPABASE → SQL Editor (2026-11-26)
-- ============================================================================
-- Pégalo completo en Supabase → SQL Editor → Run. Idempotente (re-ejecutable).
-- Asume que las 7 tablas núcleo ya existen en la BD (projects, staff_profiles,
-- clients, contracts, quotations, documents, payment_milestones). NO las recrea:
-- eso protege los datos y el histórico. Si falta alguna, el preflight se detiene.
--
-- Orden (dependencias reales, corregido frente a docs/handoff_frontend_sql.md):
--   funciones → configuracion_sync → seguridad_projects → quotations_control →
--   contracts_control → contracts_storage → roles_permisos_aprobacion →
--   consultoria_bim → obras_civiles → maquinaria_equipos → logistica_personal →
--   finanzas_reportes → complementos_parte10 → correcciones_documento (ÚLTIMO).
--
-- NO incluye (y NO debes ejecutar aún):
--   portal_solo_publicaciones.sql → rompería el acceso del cliente hasta Fase 5.
--   *_verificacion.sql → ejecutarlos DESPUÉS, uno por uno (solo lectura).
--   prueba_seguridad.sql / apply_pending.sql → pruebas y versión obsoleta.
-- ============================================================================

do $$
declare
  v_tablas text[] := array['projects', 'staff_profiles', 'clients', 'contracts',
                           'quotations', 'documents', 'payment_milestones'];
  t text;
  v_faltan text[] := array[]::text[];
begin
  foreach t in array v_tablas loop
    if to_regclass('public.' || t) is null then
      v_faltan := array_append(v_faltan, t);
    end if;
  end loop;
  if coalesce(array_length(v_faltan, 1), 0) > 0 then
    raise exception 'Faltan tablas base en Supabase: %. Créelas antes (docs/handoff_frontend_sql.md §6); este script NO las recrea para no perder datos.', array_to_string(v_faltan, ', ');
  end if;
  if (select data_type from information_schema.columns
      where table_schema = 'public' and table_name = 'projects' and column_name = 'id') <> 'bigint' then
    raise exception 'public.projects.id debe ser bigint (todas las FK a proyectos lo exigen).';
  end if;
end
$$;

do $$
begin
  update public.projects
  set progress = least(1.0::double precision, greatest(0.0::double precision,
    case when progress > 1 then progress / 100.0 else progress end))
  where progress is not null and (progress < 0 or progress > 1);

  if not exists (
    select 1 from pg_constraint
    where conname = 'projects_progress_0_1_chk'
      and conrelid = 'public.projects'::regclass
  ) then
    alter table public.projects
      add constraint projects_progress_0_1_chk check (progress between 0 and 1);
  end if;

  if to_regclass('public.valorizaciones') is not null then
    update public.valorizaciones
    set avance_pct = round(least(100::numeric, greatest(0::numeric, avance_pct)), 4)
    where avance_pct is not null and (avance_pct < 0 or avance_pct > 100);
    if not exists (
      select 1 from pg_constraint
      where conname = 'valorizaciones_avance_pct_0_100_chk'
        and conrelid = 'public.valorizaciones'::regclass
    ) then
      alter table public.valorizaciones
        add constraint valorizaciones_avance_pct_0_100_chk check (avance_pct between 0 and 100);
    end if;
  end if;

  if to_regclass('public.valorizacion_partidas') is not null then
    update public.valorizacion_partidas
    set avance_pct = round(least(100::numeric, greatest(0::numeric, avance_pct)), 4)
    where avance_pct is not null and (avance_pct < 0 or avance_pct > 100);
    if not exists (
      select 1 from pg_constraint
      where conname = 'valorizacion_partidas_avance_pct_0_100_chk'
        and conrelid = 'public.valorizacion_partidas'::regclass
    ) then
      alter table public.valorizacion_partidas
        add constraint valorizacion_partidas_avance_pct_0_100_chk check (avance_pct between 0 and 100);
    end if;
  end if;
end $$;

create or replace function public.normalizar_progreso_proyecto()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.progress is null then
    return new;
  end if;
  if new.progress > 1 then
    new.progress := least(1.0::double precision, new.progress / 100.0);
  elsif new.progress < 0 then
    new.progress := 0.0::double precision;
  end if;
  return new;
end;
$$;

drop trigger if exists normalizar_progreso_proyecto on public.projects;
create trigger normalizar_progreso_proyecto
  before insert or update of progress on public.projects
  for each row execute function public.normalizar_progreso_proyecto();

-- Validación de RUC usada por clients y por el frontend (módulo 11 SUNAT).
create or replace function public.is_valid_ruc(p text)
returns boolean language plpgsql immutable as $$
declare
  v_sum int := 0;
  v_check int;
  v_weights int[] := array[5,4,3,2,7,6,5,4,3,2];
  i int;
begin
  if p is null or p !~ '^\d{11}$' then return false; end if;
  for i in 1..10 loop
    v_sum := v_sum + substr(p, i, 1)::int * v_weights[i];
  end loop;
  v_check := 11 - (v_sum % 11);
  if v_check = 10 then v_check := 0; end if;
  if v_check = 11 then v_check := 1; end if;
  return v_check = substr(p, 11, 1)::int;
end
$$;


-- ============================================================================
-- PASO 01/14: functions.sql
-- ============================================================================

-- ================================================================
-- Funciones SQL exportadas desde el SQL Editor de Supabase
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
-- Exportación: select pg_get_functiondef(oid) from pg_proc
--              where pronamespace = 'public'::regnamespace;
-- Fecha: 2026-10-08
--
-- Pendiente de exportar al repo:
--   - DDL de tablas e índices (create table / create index)
--   - Políticas RLS (create policy / alter table ... enable row level security)
-- ================================================================

CREATE OR REPLACE FUNCTION public.approve_quotation(
  p_quotation_id uuid,
  p_contract_number text,
  p_coordinator_name text DEFAULT NULL::text,
  p_coordinator_phone text DEFAULT NULL::text
)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_quotation record;
  v_contract_id uuid;
  v_project_code text;
begin
  -- Seguridad: solo Administración y Gerencia (security definer salta RLS)
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden aprobar cotizaciones';
  end if;

  if p_contract_number is null
     or p_contract_number !~ '^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$' then
    raise exception 'El N° de contrato no es válido';
  end if;

  select * into v_quotation from quotations where id = p_quotation_id;
  if not found then
    raise exception 'Cotización % no encontrada', p_quotation_id;
  end if;
  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % anteriormente', v_quotation.status;
  end if;

  insert into contracts (client_id, contract_number, service_line, title, status)
  values (v_quotation.client_id, p_contract_number, v_quotation.service_line, v_quotation.title, 'activo')
  returning id into v_contract_id;

  v_project_code := upper(left(v_quotation.service_line, 3)) || '-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into projects (project_code, title, discipline, status, progress, user_id, client_id, service_line, contract_id, contract_number, coordinator_name, coordinator_phone)
  values (
    v_project_code,
    v_quotation.title,
    coalesce(v_quotation.discipline, 'General'),
    'En progreso',
    0.05,
    (select auth_user_id from clients where id = v_quotation.client_id),
    v_quotation.client_id,
    v_quotation.service_line,
    v_contract_id,
    p_contract_number,
    p_coordinator_name,
    p_coordinator_phone
  );

  update quotations set status = 'aprobada', contract_id = v_contract_id where id = p_quotation_id;

  return v_contract_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_client_id uuid;
begin
  -- Flujo B: el staff ya había cargado a este cliente con el mismo correo
  update public.clients
  set auth_user_id = new.id
  where lower(email) = lower(new.email)
    and auth_user_id is null
  returning id into v_client_id;

  if v_client_id is not null then
    -- La app actual filtra proyectos por user_id, así que se enlazan también
    update public.projects
    set user_id = new.id
    where client_id = v_client_id and user_id is null;
    return new;
  end if;

  -- Flujo A: cliente nuevo que se registra desde la app
  insert into public.clients (auth_user_id, client_type, full_name, company_name, document_type, document_number, phone, email)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'client_type', 'empresa'),
    coalesce(nullif(new.raw_user_meta_data->>'full_name', ''), 'Sin nombre'),
    nullif(new.raw_user_meta_data->>'company', ''),
    case when coalesce(new.raw_user_meta_data->>'client_type', 'empresa') = 'natural' then 'DNI' else 'RUC' end,
    coalesce(nullif(new.raw_user_meta_data->>'document_number', ''), '00000000'),
    nullif(new.raw_user_meta_data->>'phone', ''),
    new.email
  )
  on conflict do nothing;

  return new;
exception when others then
  -- Si algo falla aquí, el registro del usuario NO debe bloquearse
  raise warning 'handle_new_user falló para %: %', new.id, sqlerrm;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reject_quotation(
  p_quotation_id uuid,
  p_reason text DEFAULT NULL::text
)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden rechazar cotizaciones';
  end if;

  update quotations
  set status = 'rechazada', rejection_reason = p_reason
  where id = p_quotation_id and status = 'en_revision';

  if not found then
    raise exception 'Cotización no encontrada o ya procesada';
  end if;
end;
$function$;

-- ============================================================================
-- PASO 02/14: configuracion_sync.sql
-- ============================================================================

-- ================================================================
-- AIC BIM · Configuración, archivos, auditoría, notificaciones y sync
-- Ejecutar una vez en Supabase (SQL Editor). Es idempotente.
-- ================================================================

create extension if not exists pgcrypto;

-- ================================================================
-- HELPERS
-- ================================================================
create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.staff_profiles where id = auth.uid());
$$;

create or replace function public.staff_has_role(p_roles text[])
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.staff_profiles
    where id = auth.uid() and role = any(p_roles)
  );
$$;

grant execute on function public.is_staff() to authenticated;
grant execute on function public.staff_has_role(text[]) to authenticated;

-- ================================================================
-- CAMPOS COMUNES DE SINCRONIZACIÓN EN TABLAS EXISTENTES
-- ================================================================
do $$
declare
  t text;
begin
  foreach t in array array[
    'clients', 'contracts', 'quotations', 'projects',
    'documents', 'payment_milestones'
  ] loop
    execute format('alter table public.%I add column if not exists created_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists updated_at timestamptz not null default now()', t);
    execute format('alter table public.%I add column if not exists created_by uuid', t);
    execute format('alter table public.%I add column if not exists updated_by uuid', t);
    execute format('alter table public.%I add column if not exists version integer not null default 1', t);
    execute format('alter table public.%I add column if not exists deleted_at timestamptz', t);
    execute format('alter table public.%I add column if not exists device_id text', t);
    execute format($f$alter table public.%I add column if not exists sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))$f$, t);
  end loop;
end $$;

-- ================================================================
-- ARCHIVOS
-- ================================================================
create table if not exists public.archivos (
  id uuid primary key default gen_random_uuid(),
  nombre text not null,
  tipo_mime text,
  tamano bigint not null default 0 check (tamano >= 0),
  hash text,
  ruta_storage text not null unique,
  entidad text not null,
  entidad_id text not null,
  version integer not null default 1,
  etiquetas text[] not null default '{}',
  subido_por uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

create index if not exists idx_archivos_entidad on public.archivos (entidad, entidad_id);
create index if not exists idx_archivos_hash on public.archivos (hash);
create index if not exists idx_archivos_etiquetas on public.archivos using gin (etiquetas);

-- ================================================================
-- CONFIGURACIÓN DE EMPRESA (fila única)
-- ================================================================
create table if not exists public.configuracion_empresa (
  id smallint primary key default 1 check (id = 1),
  razon_social text not null,
  ruc text not null check (ruc ~ '^[0-9]{11}$'),
  tipo_sociedad text,
  actividad_principal_ciiu text,
  actividad_secundaria_ciiu text,
  domicilio_fiscal text,
  regimen_tributario text,
  email text,
  telefono text,
  logo_archivo_id uuid references public.archivos(id) on delete set null,
  firma_gerente_archivo_id uuid references public.archivos(id) on delete set null,
  cuentas_bancarias jsonb not null default '[]'::jsonb,
  cuenta_detracciones_bn text,
  factura_electronica_habilitada boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

-- ================================================================
-- PARÁMETROS TRIBUTARIOS (fila única editable)
-- ================================================================
create table if not exists public.parametros (
  id smallint primary key default 1 check (id = 1),
  igv_tasa numeric(6,4) not null default 0.1800 check (igv_tasa >= 0 and igv_tasa <= 1),
  uit_valor numeric(12,2) not null default 5350.00 check (uit_valor >= 0),
  sencico_tasa numeric(6,4) not null default 0.0020 check (sencico_tasa >= 0 and sencico_tasa <= 1),
  limite_aprobacion_gerencia numeric(14,2),
  limite_aprobacion_admin numeric(14,2),
  limite_aprobacion_coordinador numeric(14,2),
  moneda_base char(3) not null default 'PEN',
  vigente_desde date not null default current_date,
  vigente_hasta date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

-- ================================================================
-- DETRACCIONES
-- ================================================================
create table if not exists public.detraccion_tipos (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  descripcion text not null,
  porcentaje numeric(6,4) not null check (porcentaje >= 0 and porcentaje <= 1),
  monto_minimo numeric(14,2) not null default 0 check (monto_minimo >= 0),
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

-- ================================================================
-- SERIES DE COMPROBANTES
-- ================================================================
create table if not exists public.series_comprobantes (
  id uuid primary key default gen_random_uuid(),
  tipo text not null check (tipo in ('boleta','factura','nota_credito','nota_debito','guia_remision')),
  serie text not null,
  correlativo_actual bigint not null default 0 check (correlativo_actual >= 0),
  ambiente text not null default 'beta' check (ambiente in ('beta','produccion')),
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO')),
  unique (tipo, serie, ambiente)
);

-- ================================================================
-- MONEDAS Y TIPO DE CAMBIO
-- ================================================================
create table if not exists public.monedas (
  id uuid primary key default gen_random_uuid(),
  codigo char(3) not null unique,
  nombre text not null,
  simbolo text,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

create table if not exists public.tipo_cambio_diario (
  id uuid primary key default gen_random_uuid(),
  fecha date not null,
  moneda_origen char(3) not null references public.monedas(codigo),
  moneda_destino char(3) not null default 'PEN' references public.monedas(codigo),
  compra numeric(12,4) check (compra > 0),
  venta numeric(12,4) check (venta > 0),
  fuente text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO')),
  unique (fecha, moneda_origen, moneda_destino)
);

create index if not exists idx_tipo_cambio_fecha on public.tipo_cambio_diario (fecha desc);

-- ================================================================
-- AUDITORÍA (solo lectura)
-- ================================================================
create table if not exists public.auditoria (
  id bigint generated always as identity primary key,
  usuario_id uuid,
  accion text not null,
  entidad text not null,
  entidad_id text,
  antes_json jsonb,
  despues_json jsonb,
  ip inet,
  device_id text,
  fecha timestamptz not null default now()
);

create index if not exists idx_auditoria_fecha on public.auditoria (fecha desc);
create index if not exists idx_auditoria_entidad on public.auditoria (entidad, entidad_id);
create index if not exists idx_auditoria_usuario on public.auditoria (usuario_id);

create or replace function public.prevent_audit_mutation()
returns trigger
language plpgsql
as $$
begin
  raise exception 'La auditoría es de solo lectura.';
end;
$$;

drop trigger if exists auditoria_no_update on public.auditoria;
create trigger auditoria_no_update
before update or delete on public.auditoria
for each row execute function public.prevent_audit_mutation();

-- ================================================================
-- NOTIFICACIONES
-- ================================================================
create table if not exists public.notificaciones (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references auth.users(id) on delete cascade,
  tipo text not null,
  titulo text not null,
  mensaje text,
  entidad text,
  entidad_id text,
  leida boolean not null default false,
  fecha timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  version integer not null default 1,
  deleted_at timestamptz,
  device_id text,
  sync_status text not null default 'SINCRONIZADO' check (sync_status in ('PENDIENTE','SINCRONIZADO','CONFLICTO'))
);

create index if not exists idx_notificaciones_usuario on public.notificaciones (usuario_id, leida, fecha desc);

-- ================================================================
-- SINCRONIZACIÓN
-- ================================================================
create table if not exists public.sync_outbox (
  id uuid primary key default gen_random_uuid(),
  server_seq bigint generated always as identity unique,
  entidad text not null,
  entidad_id text not null,
  operacion text not null check (operacion in ('insert','update','delete')),
  payload jsonb not null default '{}'::jsonb,
  version_base integer,
  device_id text,
  usuario_id uuid,
  estado text not null default 'pendiente' check (estado in ('pendiente','aplicado','error')),
  error text,
  fecha timestamptz not null default now()
);

create index if not exists idx_sync_outbox_seq on public.sync_outbox (server_seq);
create index if not exists idx_sync_outbox_entidad on public.sync_outbox (entidad, entidad_id);
create index if not exists idx_sync_outbox_estado on public.sync_outbox (estado);

create table if not exists public.sync_conflictos (
  id uuid primary key default gen_random_uuid(),
  entidad text not null,
  entidad_id text not null,
  campo text not null,
  valor_local jsonb,
  valor_servidor jsonb,
  version_local integer,
  version_servidor integer,
  device_id text,
  usuario_id uuid,
  estado text not null default 'pendiente' check (estado in ('pendiente','resuelto_local','resuelto_servidor','ignorado')),
  resolucion_por uuid,
  resuelto_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_sync_conflictos_estado on public.sync_conflictos (estado, created_at desc);
create index if not exists idx_sync_conflictos_entidad on public.sync_conflictos (entidad, entidad_id);

create table if not exists public.sync_cursor (
  id uuid primary key default gen_random_uuid(),
  device_id text not null unique,
  usuario_id uuid,
  ultimo_server_seq bigint not null default 0 check (ultimo_server_seq >= 0),
  ultima_sync timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ================================================================
-- TOUCH: updated_at / updated_by / version
-- ================================================================
create or replace function public.touch_sync_row()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  if new.version is not distinct from old.version then
    new.version := coalesce(old.version, 0) + 1;
  end if;
  return new;
end;
$$;

-- ================================================================
-- AUDITORÍA GENÉRICA
-- ================================================================
create or replace function public.audit_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_headers jsonb := '{}'::jsonb;
  v_new jsonb;
  v_old jsonb;
  v_accion text;
  v_entidad_id text;
  v_device text;
  v_ip inet;
begin
  begin
    v_headers := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  exception when others then
    v_headers := '{}'::jsonb;
  end;

  if tg_op in ('INSERT', 'UPDATE') then v_new := to_jsonb(new); end if;
  if tg_op in ('UPDATE', 'DELETE') then v_old := to_jsonb(old); end if;

  if tg_op = 'INSERT' then
    v_accion := 'crear';
  elsif tg_op = 'UPDATE' then
    if (v_old->>'deleted_at') is null and (v_new->>'deleted_at') is not null then
      v_accion := 'anular';
    elsif (v_old->>'deleted_at') is not null and (v_new->>'deleted_at') is null then
      v_accion := 'restaurar';
    else
      v_accion := 'actualizar';
    end if;
  else
    v_accion := 'eliminar';
  end if;

  v_entidad_id := coalesce(
    v_new->>'id', v_old->>'id',
    v_new->>'codigo', v_old->>'codigo',
    v_new->>'fecha', v_old->>'fecha',
    ''
  );
  v_device := coalesce(v_new->>'device_id', v_old->>'device_id', v_headers->>'x-device-id');

  begin
    v_ip := split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1)::inet;
  exception when others then
    v_ip := null;
  end;

  insert into public.auditoria (
    usuario_id, accion, entidad, entidad_id, antes_json, despues_json, ip, device_id, fecha
  ) values (
    auth.uid(), v_accion, tg_table_name, v_entidad_id, v_old, v_new, v_ip, v_device, now()
  );

  return null;
end;
$$;

do $$
declare
  t text;
  audit_tables text[] := array[
    'clients', 'contracts', 'quotations', 'projects', 'documents', 'payment_milestones',
    'staff_profiles', 'configuracion_empresa', 'parametros', 'detraccion_tipos',
    'series_comprobantes', 'monedas', 'tipo_cambio_diario', 'archivos', 'notificaciones'
  ];
  touch_tables text[] := array[
    'clients', 'contracts', 'quotations', 'projects', 'documents', 'payment_milestones',
    'configuracion_empresa', 'parametros', 'detraccion_tipos', 'series_comprobantes',
    'monedas', 'tipo_cambio_diario', 'archivos', 'notificaciones'
  ];
begin
  foreach t in array audit_tables loop
    execute format('drop trigger if exists %I on public.%I', 'audit_' || t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.audit_trigger()', 'audit_' || t, t);
  end loop;

  foreach t in array touch_tables loop
    execute format('drop trigger if exists %I on public.%I', 'touch_' || t, t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_sync_row()', 'touch_' || t, t);
  end loop;
end $$;

-- ================================================================
-- REGISTRO DE INICIO DE SESIÓN
-- ================================================================
create or replace function public.registrar_inicio_sesion(p_device_id text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_headers jsonb := '{}'::jsonb;
  v_ip inet;
begin
  if auth.uid() is null then return; end if;

  begin
    v_headers := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  exception when others then
    v_headers := '{}'::jsonb;
  end;

  begin
    v_ip := split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1)::inet;
  exception when others then
    v_ip := null;
  end;

  insert into public.auditoria (
    usuario_id, accion, entidad, entidad_id, antes_json, despues_json, ip, device_id, fecha
  ) values (
    auth.uid(), 'login', 'auth', auth.uid()::text, null,
    jsonb_build_object('email', auth.jwt()->>'email'), v_ip, p_device_id, now()
  );
end;
$$;

grant execute on function public.registrar_inicio_sesion(text) to authenticated;

-- ================================================================
-- RLS
-- ================================================================
alter table public.archivos enable row level security;
alter table public.configuracion_empresa enable row level security;
alter table public.parametros enable row level security;
alter table public.detraccion_tipos enable row level security;
alter table public.series_comprobantes enable row level security;
alter table public.monedas enable row level security;
alter table public.tipo_cambio_diario enable row level security;
alter table public.auditoria enable row level security;
alter table public.notificaciones enable row level security;
alter table public.sync_outbox enable row level security;
alter table public.sync_conflictos enable row level security;
alter table public.sync_cursor enable row level security;

drop policy if exists archivos_select_staff on public.archivos;
create policy archivos_select_staff on public.archivos
for select to authenticated using (public.is_staff());

drop policy if exists archivos_manage_admin on public.archivos;
create policy archivos_manage_admin on public.archivos
for all to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists configuracion_empresa_select_staff on public.configuracion_empresa;
create policy configuracion_empresa_select_staff on public.configuracion_empresa
for select to authenticated using (public.is_staff());

drop policy if exists configuracion_empresa_insert_admin on public.configuracion_empresa;
create policy configuracion_empresa_insert_admin on public.configuracion_empresa
for insert to authenticated with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists configuracion_empresa_update_admin on public.configuracion_empresa;
create policy configuracion_empresa_update_admin on public.configuracion_empresa
for update to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists parametros_select_staff on public.parametros;
create policy parametros_select_staff on public.parametros
for select to authenticated using (public.is_staff());

drop policy if exists parametros_insert_admin on public.parametros;
create policy parametros_insert_admin on public.parametros
for insert to authenticated with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists parametros_update_admin on public.parametros;
create policy parametros_update_admin on public.parametros
for update to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists detraccion_tipos_select_staff on public.detraccion_tipos;
create policy detraccion_tipos_select_staff on public.detraccion_tipos
for select to authenticated using (public.is_staff());

drop policy if exists detraccion_tipos_manage_admin on public.detraccion_tipos;
create policy detraccion_tipos_manage_admin on public.detraccion_tipos
for all to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists series_comprobantes_select_staff on public.series_comprobantes;
create policy series_comprobantes_select_staff on public.series_comprobantes
for select to authenticated using (public.is_staff());

drop policy if exists series_comprobantes_manage_admin on public.series_comprobantes;
create policy series_comprobantes_manage_admin on public.series_comprobantes
for all to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists monedas_select_staff on public.monedas;
create policy monedas_select_staff on public.monedas
for select to authenticated using (public.is_staff());

drop policy if exists monedas_manage_admin on public.monedas;
create policy monedas_manage_admin on public.monedas
for all to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists tipo_cambio_select_staff on public.tipo_cambio_diario;
create policy tipo_cambio_select_staff on public.tipo_cambio_diario
for select to authenticated using (public.is_staff());

drop policy if exists tipo_cambio_manage_admin on public.tipo_cambio_diario;
create policy tipo_cambio_manage_admin on public.tipo_cambio_diario
for all to authenticated using (public.staff_has_role(array['admin','gerencia']))
with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists auditoria_select_admin on public.auditoria;
create policy auditoria_select_admin on public.auditoria
for select to authenticated using (public.staff_has_role(array['admin','gerencia']));

drop policy if exists notificaciones_select_own on public.notificaciones;
create policy notificaciones_select_own on public.notificaciones
for select to authenticated using (usuario_id = auth.uid() or public.staff_has_role(array['admin','gerencia']));

drop policy if exists notificaciones_update_own on public.notificaciones;
create policy notificaciones_update_own on public.notificaciones
for update to authenticated using (usuario_id = auth.uid())
with check (usuario_id = auth.uid());

drop policy if exists notificaciones_insert_admin on public.notificaciones;
create policy notificaciones_insert_admin on public.notificaciones
for insert to authenticated with check (public.staff_has_role(array['admin','gerencia']));

drop policy if exists sync_outbox_select_admin on public.sync_outbox;
create policy sync_outbox_select_admin on public.sync_outbox
for select to authenticated using (public.staff_has_role(array['admin','gerencia']));

drop policy if exists sync_conflictos_select_admin on public.sync_conflictos;
create policy sync_conflictos_select_admin on public.sync_conflictos
for select to authenticated using (public.staff_has_role(array['admin','gerencia']));

drop policy if exists sync_conflictos_update_gerencia on public.sync_conflictos;
create policy sync_conflictos_update_gerencia on public.sync_conflictos
for update to authenticated using (public.staff_has_role(array['gerencia']))
with check (public.staff_has_role(array['gerencia']));

drop policy if exists sync_cursor_select_admin on public.sync_cursor;
create policy sync_cursor_select_admin on public.sync_cursor
for select to authenticated using (public.staff_has_role(array['admin','gerencia']));

-- ================================================================
-- GRANTS
-- ================================================================
grant select, insert, update, delete on public.archivos to authenticated;
grant select, insert, update on public.configuracion_empresa to authenticated;
grant select, insert, update on public.parametros to authenticated;
grant select, insert, update, delete on public.detraccion_tipos to authenticated;
grant select, insert, update, delete on public.series_comprobantes to authenticated;
grant select, insert, update, delete on public.monedas to authenticated;
grant select, insert, update, delete on public.tipo_cambio_diario to authenticated;
grant select on public.auditoria to authenticated;
grant select, insert, update on public.notificaciones to authenticated;
grant select on public.sync_outbox to authenticated;
grant select, update on public.sync_conflictos to authenticated;
grant select on public.sync_cursor to authenticated;

-- ================================================================
-- DATOS INICIALES
-- ================================================================
insert into public.configuracion_empresa (
  id, razon_social, ruc, tipo_sociedad, actividad_principal_ciiu,
  actividad_secundaria_ciiu, domicilio_fiscal, regimen_tributario,
  cuentas_bancarias, device_id, sync_status
) values (
  1, 'AIC BIM S.A.C.', '20603778597', 'Sociedad Anónima Cerrada', '7110',
  '4290', 'Jr. Sarita Colonia S/N, Ayacucho, Huamanga, Ayacucho',
  'Régimen MYPE Tributario', '[]'::jsonb, 'seed', 'SINCRONIZADO'
) on conflict (id) do nothing;

insert into public.parametros (
  id, igv_tasa, uit_valor, sencico_tasa, moneda_base, vigente_desde, device_id, sync_status
) values (
  1, 0.1800, 5350.00, 0.0020, 'PEN', current_date, 'seed', 'SINCRONIZADO'
) on conflict (id) do nothing;

insert into public.series_comprobantes (tipo, serie, correlativo_actual, ambiente, activo, device_id, sync_status)
values
  ('boleta', 'B001', 0, 'beta', true, 'seed', 'SINCRONIZADO'),
  ('factura', 'F001', 0, 'beta', false, 'seed', 'SINCRONIZADO')
on conflict (tipo, serie, ambiente) do nothing;

insert into public.monedas (codigo, nombre, simbolo, device_id, sync_status)
values
  ('PEN', 'Sol peruano', 'S/', 'seed', 'SINCRONIZADO'),
  ('USD', 'Dólar estadounidense', '$', 'seed', 'SINCRONIZADO'),
  ('EUR', 'Euro', '€', 'seed', 'SINCRONIZADO')
on conflict (codigo) do nothing;

-- ============================================================================
-- PASO 03/14: seguridad_projects.sql
-- ============================================================================

-- ============================================================================
-- Seguridad de la tabla projects
-- Reemplaza las políticas duplicadas por un conjunto mínimo y agrega un candado
-- por columna: un cliente solo puede cambiar SUS consultas, no el estado, el
-- avance, la fecha, el contrato ni el coordinador de su proyecto.
-- ============================================================================

begin;

-- 1. Quitar TODAS las políticas actuales de projects (sin depender de sus nombres)
do $$
declare
  p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'projects'
  loop
    execute format('drop policy %I on public.projects', p.policyname);
  end loop;
end
$$;

alter table public.projects enable row level security;

-- 2. Leer: el cliente ve lo suyo; el personal ve todo
create policy projects_select_cliente on public.projects
  for select to authenticated
  using (
    auth.uid() = user_id
    or exists (select 1 from public.clients c where c.id = projects.client_id and c.auth_user_id = auth.uid())
  );

create policy projects_select_staff on public.projects
  for select to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 3. Crear: el cliente solo puede crear una solicitud "En revisión" a su nombre.
--    (Temporal: se elimina cuando la app guarde las cotizaciones en "quotations".)
create policy projects_insert_cliente on public.projects
  for insert to authenticated
  with check (auth.uid() = user_id and status = 'En revisión');

create policy projects_insert_staff on public.projects
  for insert to authenticated
  with check (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 4. Editar: el cliente sobre lo suyo (el candado de columnas está en el paso 6); el personal, todo
create policy projects_update_cliente on public.projects
  for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy projects_update_staff on public.projects
  for update to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid()))
  with check (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 5. Borrar: solo un administrador (los clientes ya no pueden borrar proyectos)
create policy projects_delete_admin on public.projects
  for delete to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid() and s.role = 'admin'));

-- 6. Candado por columna: un cliente solo puede modificar los campos de su consulta
create or replace function public.protect_project_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_editable text[] := array['client_feedback', 'feedback_type', 'feedback_location', 'feedback_priority'];
begin
  -- Sin sesión de usuario (editor SQL o servidor de confianza): no se restringe
  if auth.uid() is null then
    return new;
  end if;

  -- El personal interno puede cambiar cualquier dato
  if exists (select 1 from public.staff_profiles where id = auth.uid()) then
    return new;
  end if;

  -- El cliente solo puede cambiar los campos de su consulta
  if (to_jsonb(new) - v_editable) is distinct from (to_jsonb(old) - v_editable) then
    raise exception 'Solo el personal de AIC BIM puede modificar el estado, el avance o los datos del proyecto.';
  end if;

  return new;
end;
$$;

drop trigger if exists protect_project_columns on public.projects;
create trigger protect_project_columns
  before update on public.projects
  for each row execute function public.protect_project_columns();

-- 7. Las funciones de aprobar y rechazar solo las puede llamar quien inició sesión
revoke execute on function public.approve_quotation(uuid, text, text, text) from public, anon;
revoke execute on function public.reject_quotation(uuid, text) from public, anon;
grant execute on function public.approve_quotation(uuid, text, text, text) to authenticated;
grant execute on function public.reject_quotation(uuid, text) to authenticated;

commit;

-- ============================================================================
-- PASO 04/14: quotations_control.sql
-- ============================================================================

-- ============================================================================
-- Control total de Cotizaciones para Administración y Gerencia
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
--
-- Aplicar en Supabase → SQL Editor. Es idempotente.
--
-- Antes de ejecutarlo, confirma que la cuenta de la gerente existe en
-- staff_profiles con role = 'gerencia' (o 'admin' si también debe administrar
-- el resto del sistema).
-- ============================================================================

begin;

alter table public.quotations enable row level security;

-- 1. Todo el staff puede consultar, pero solo admin/gerencia puede crear,
--    editar, aprobar, rechazar o eliminar.
do $$
declare
  p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public'
      and tablename = 'quotations'
      and policyname ilike '%staff%'
  loop
    execute format('drop policy %I on public.quotations', p.policyname);
  end loop;
end
$$;

drop policy if exists quotations_manage_admin_gerencia on public.quotations;

create policy quotations_select_staff on public.quotations
  for select to authenticated
  using (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
    )
  );

create policy quotations_manage_admin_gerencia on public.quotations
  for all to authenticated
  using (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
        and s.role in ('admin', 'gerencia')
    )
  )
  with check (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
        and s.role in ('admin', 'gerencia')
    )
  );

-- 2. El proyecto guarda también el número del contrato para mostrarlo en el panel.
alter table public.projects add column if not exists contract_number text;

update public.projects p
set contract_number = c.contract_number
from public.contracts c
where p.contract_id = c.id
  and (p.contract_number is null or btrim(p.contract_number) = '');

-- 3. Aprobación: solo admin/gerencia, con validación del número de contrato.
create or replace function public.approve_quotation(
  p_quotation_id uuid,
  p_contract_number text,
  p_coordinator_name text default null::text,
  p_coordinator_phone text default null::text
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_quotation record;
  v_contract_id uuid;
  v_project_code text;
begin
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden aprobar cotizaciones';
  end if;

  if p_contract_number is null
     or p_contract_number !~ '^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$' then
    raise exception 'El N° de contrato no es válido';
  end if;

  select * into v_quotation from quotations where id = p_quotation_id;
  if not found then
    raise exception 'Cotización % no encontrada', p_quotation_id;
  end if;
  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % anteriormente', v_quotation.status;
  end if;

  insert into contracts (client_id, contract_number, service_line, title, status)
  values (v_quotation.client_id, p_contract_number, v_quotation.service_line, v_quotation.title, 'activo')
  returning id into v_contract_id;

  v_project_code := upper(left(v_quotation.service_line, 3)) || '-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into projects (project_code, title, discipline, status, progress, user_id, client_id, service_line, contract_id, contract_number, coordinator_name, coordinator_phone)
  values (
    v_project_code,
    v_quotation.title,
    coalesce(v_quotation.discipline, 'General'),
    'En progreso',
    0.05,
    (select auth_user_id from clients where id = v_quotation.client_id),
    v_quotation.client_id,
    v_quotation.service_line,
    v_contract_id,
    p_contract_number,
    p_coordinator_name,
    p_coordinator_phone
  );

  update quotations
  set status = 'aprobada', contract_id = v_contract_id
  where id = p_quotation_id;

  return v_contract_id;
end;
$function$;

-- 4. Rechazo: solo admin/gerencia.
create or replace function public.reject_quotation(
  p_quotation_id uuid,
  p_reason text default null::text
)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden rechazar cotizaciones';
  end if;

  update quotations
  set status = 'rechazada', rejection_reason = p_reason
  where id = p_quotation_id and status = 'en_revision';

  if not found then
    raise exception 'Cotización no encontrada o ya procesada';
  end if;
end;
$function$;

revoke execute on function public.approve_quotation(uuid, text, text, text) from public, anon;
revoke execute on function public.reject_quotation(uuid, text) from public, anon;
grant execute on function public.approve_quotation(uuid, text, text, text) to authenticated;
grant execute on function public.reject_quotation(uuid, text) to authenticated;

commit;

-- ============================================================================
-- PASO 05/14: contracts_control.sql
-- ============================================================================

-- ================================================================
-- Módulo Contratos: lectura para todo el staff, gestión para
-- Administración y Gerencia. Ejecutar en Supabase → SQL Editor.
-- ================================================================

alter table public.contracts enable row level security;

drop policy if exists "Staff gestiona todos los contratos" on public.contracts;
drop policy if exists "Staff ve todos los contratos" on public.contracts;
drop policy if exists "Admin y gerencia gestionan contratos" on public.contracts;

create policy "Staff ve todos los contratos"
on public.contracts for select
using (
  exists (select 1 from public.staff_profiles where staff_profiles.id = auth.uid())
);

create policy "Admin y gerencia gestionan contratos"
on public.contracts for all
using (
  exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
)
with check (
  exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

-- La política de clientes para ver sus propios contratos se mantiene.
-- approve_quotation() es security definer, por lo que sigue creando
-- contratos aunque el usuario que aprueba no sea admin/gerencia.

-- ============================================================================
-- PASO 06/14: contracts_storage.sql
-- ============================================================================

-- ================================================================
-- Contratos PDF: bucket privado + vínculo con la tabla documents.
-- Ejecutar en Supabase → SQL Editor antes de usar "Subir PDF".
-- ================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('contracts', 'contracts', false, 15728640, array['application/pdf'])
on conflict (id) do update
set public = false,
    file_size_limit = 15728640,
    allowed_mime_types = array['application/pdf'];

alter table public.documents
  add column if not exists contract_id uuid references public.contracts(id) on delete cascade;

create index if not exists idx_documents_contract on public.documents(contract_id);

drop policy if exists "Staff ve PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia suben PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia actualizan PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia eliminan PDFs de contratos" on storage.objects;

create policy "Staff ve PDFs de contratos"
on storage.objects for select to authenticated
using (
  bucket_id = 'contracts'
  and exists (select 1 from public.staff_profiles where staff_profiles.id = auth.uid())
);

create policy "Admin y gerencia suben PDFs de contratos"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

create policy "Admin y gerencia actualizan PDFs de contratos"
on storage.objects for update to authenticated
using (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
)
with check (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

create policy "Admin y gerencia eliminan PDFs de contratos"
on storage.objects for delete to authenticated
using (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

-- ============================================================================
-- PASO 07/14: roles_permisos_aprobacion.sql
-- ============================================================================

-- ================================================================
-- AIC BIM · Roles, permisos, alcances, delegaciones y aprobaciones
-- PARTE 2 DE 9
--
-- Ejecutar en Supabase → SQL Editor DESPUÉS de configuracion_sync.sql.
-- Es idempotente: se puede volver a ejecutar sin duplicar datos.
-- ================================================================

begin;

create extension if not exists pgcrypto;

-- Compatibilidad si todavía no se ejecutó configuracion_sync.sql.
create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.staff_profiles where id = auth.uid());
$$;

grant execute on function public.is_staff() to authenticated;

-- ================================================================
-- 1. CATÁLOGO DE ROLES
-- ================================================================
create table if not exists public.roles (
  codigo text primary key check (codigo in ('GER', 'ING', 'RES', 'ADM', 'CLI')),
  nombre text not null,
  descripcion text,
  es_interno boolean not null default true,
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.roles (codigo, nombre, descripcion, es_interno) values
  ('GER', 'Gerente General', 'Dirección, aprobación y publicación. Autoridad final.', true),
  ('ING', 'Ingeniería / BIM', 'Producción técnica: cotizaciones, proyectos, presupuestos.', true),
  ('RES', 'Residente de obra', 'Ejecución en campo: ejecución, valorizaciones, partes, tareo.', true),
  ('ADM', 'Administración', 'Logística, compras, finanzas, personal y comprobantes.', true),
  ('CLI', 'Cliente', 'Acceso al portal de publicaciones de sus obras.', false)
on conflict (codigo) do update
set nombre = excluded.nombre,
    descripcion = excluded.descripcion,
    es_interno = excluded.es_interno;

-- ================================================================
-- 2. CATÁLOGO DE PERMISOS
--    Código = módulo.acción. Las acciones son:
--    crear, leer, editar, enviar, aprobar, publicar, anular, ver, lote.
-- ================================================================
create table if not exists public.permisos (
  codigo text primary key,
  modulo text not null,
  accion text not null,
  descripcion text,
  created_at timestamptz not null default now()
);

do $$
declare
  m text;
  a text;
  modulos text[] := array[
    'configuracion', 'usuario', 'cliente', 'cotizacion', 'solicitud', 'contrato', 'proyecto',
    'presupuesto', 'ejecucion', 'valorizacion', 'maquinaria', 'parte_maquinaria',
    'mantenimiento', 'logistica', 'personal', 'tareo', 'finanzas', 'comprobante',
    'reporte', 'auditoria', 'aprobacion', 'publicacion', 'delegacion', 'portal'
  ];
  acciones text[] := array['crear', 'leer', 'editar', 'preciar', 'enviar', 'aprobar', 'publicar', 'anular', 'ver', 'lote'];
  etiquetas jsonb := '{
    "crear":"Crear","leer":"Leer","editar":"Editar","preciar":"Registrar precio","enviar":"Enviar a revisión",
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
end $$;

-- ================================================================
-- 3. PERMISOS POR ROL
-- ================================================================
create table if not exists public.rol_permiso (
  rol_codigo text not null references public.roles(codigo) on delete cascade,
  permiso_codigo text not null references public.permisos(codigo) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (rol_codigo, permiso_codigo)
);

-- GER recibe todos los permisos.
insert into public.rol_permiso (rol_codigo, permiso_codigo)
select 'GER', codigo from public.permisos
on conflict do nothing;

-- ADM: administración, logística, finanzas y lectura técnica.
insert into public.rol_permiso (rol_codigo, permiso_codigo)
select 'ADM', codigo from public.permisos where codigo = any(array[
  'configuracion.leer', 'usuario.leer',
  'cliente.crear', 'cliente.leer', 'cliente.editar', 'cliente.enviar',
  'cotizacion.crear', 'cotizacion.leer', 'cotizacion.editar', 'cotizacion.enviar',
  'contrato.crear', 'contrato.leer', 'contrato.editar', 'contrato.enviar',
  'proyecto.leer', 'presupuesto.leer', 'ejecucion.leer',
  'valorizacion.leer', 'valorizacion.editar',
  'maquinaria.crear', 'maquinaria.leer', 'maquinaria.editar', 'maquinaria.enviar',
  'parte_maquinaria.leer', 'mantenimiento.crear', 'mantenimiento.leer',
  'mantenimiento.editar', 'mantenimiento.enviar',
  'logistica.crear', 'logistica.leer', 'logistica.editar', 'logistica.enviar',
  'personal.crear', 'personal.leer', 'personal.editar', 'personal.enviar',
  'tareo.leer', 'tareo.editar',
  'finanzas.crear', 'finanzas.leer', 'finanzas.editar', 'finanzas.enviar',
  'comprobante.crear', 'comprobante.leer', 'comprobante.editar', 'comprobante.enviar',
  'reporte.ver', 'publicacion.leer'
])
on conflict do nothing;

-- ING: producción técnica.
insert into public.rol_permiso (rol_codigo, permiso_codigo)
select 'ING', codigo from public.permisos where codigo = any(array[
  'cliente.leer',
  'cotizacion.crear', 'cotizacion.leer', 'cotizacion.editar', 'cotizacion.enviar',
  'contrato.leer',
  'proyecto.crear', 'proyecto.leer', 'proyecto.editar', 'proyecto.enviar',
  'presupuesto.crear', 'presupuesto.leer', 'presupuesto.editar', 'presupuesto.enviar',
  'ejecucion.leer', 'valorizacion.leer', 'valorizacion.editar',
  'maquinaria.leer', 'parte_maquinaria.leer',
  'logistica.crear', 'logistica.leer', 'personal.leer',
  'reporte.ver', 'publicacion.leer'
])
on conflict do nothing;

-- RES: ejecución de obra.
insert into public.rol_permiso (rol_codigo, permiso_codigo)
select 'RES', codigo from public.permisos where codigo = any(array[
  'cliente.leer', 'cotizacion.leer', 'contrato.leer', 'proyecto.leer', 'presupuesto.leer',
  'ejecucion.crear', 'ejecucion.leer', 'ejecucion.editar', 'ejecucion.enviar',
  'valorizacion.crear', 'valorizacion.leer', 'valorizacion.editar', 'valorizacion.enviar',
  'maquinaria.leer',
  'parte_maquinaria.crear', 'parte_maquinaria.leer', 'parte_maquinaria.editar', 'parte_maquinaria.enviar',
  'mantenimiento.crear', 'mantenimiento.leer',
  'logistica.crear', 'logistica.leer', 'personal.leer',
  'tareo.crear', 'tareo.leer', 'tareo.editar', 'tareo.enviar',
  'finanzas.crear', 'reporte.ver', 'publicacion.leer'
])
on conflict do nothing;

-- CLI: solo portal de publicaciones.
insert into public.rol_permiso (rol_codigo, permiso_codigo)
select 'CLI', codigo from public.permisos where codigo = 'portal.leer'
on conflict do nothing;

-- ================================================================
-- 4. USUARIO - ROL (multirol)
--    Se apunta a auth.users para que un cliente también pueda tener rol CLI.
-- ================================================================
create table if not exists public.usuario_rol (
  usuario_id uuid not null references auth.users(id) on delete cascade,
  rol_codigo text not null references public.roles(codigo) on delete cascade,
  asignado_por uuid,
  asignado_en timestamptz not null default now(),
  activo boolean not null default true,
  primary key (usuario_id, rol_codigo)
);

create index if not exists idx_usuario_rol_rol on public.usuario_rol (rol_codigo) where activo;

-- Migración de los roles legados de staff_profiles.
insert into public.usuario_rol (usuario_id, rol_codigo)
select id, 'GER' from public.staff_profiles where role in ('admin', 'gerencia')
on conflict do nothing;

insert into public.usuario_rol (usuario_id, rol_codigo)
select id, 'ADM' from public.staff_profiles where role = 'admin'
on conflict do nothing;

insert into public.usuario_rol (usuario_id, rol_codigo)
select id, 'ING' from public.staff_profiles where role in ('coordinador', 'especialista_bim')
on conflict do nothing;

insert into public.usuario_rol (usuario_id, rol_codigo)
select id, 'RES' from public.staff_profiles where role in ('residente_obra', 'supervisor')
on conflict do nothing;

-- ================================================================
-- 5. ALCANCES: qué obras/proyectos puede ver cada usuario
-- ================================================================
create table if not exists public.usuario_alcance (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references auth.users(id) on delete cascade,
  tipo text not null check (tipo in ('OBRA', 'PROYECTO')),
  referencia_id bigint not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  unique (usuario_id, tipo, referencia_id)
);

create index if not exists idx_usuario_alcance_ref on public.usuario_alcance (tipo, referencia_id);

-- ================================================================
-- 6. DELEGACIONES DE APROBACIÓN
-- ================================================================
create table if not exists public.delegaciones (
  id uuid primary key default gen_random_uuid(),
  de_usuario uuid not null references auth.users(id) on delete cascade,
  a_usuario uuid not null references auth.users(id) on delete cascade,
  tipo_documento text not null,
  fecha_inicio timestamptz not null default now(),
  fecha_fin timestamptz not null,
  activa boolean not null default true,
  motivo text,
  created_at timestamptz not null default now(),
  created_by uuid,
  check (fecha_fin > fecha_inicio),
  check (de_usuario <> a_usuario)
);

create index if not exists idx_delegaciones_vigentes
  on public.delegaciones (a_usuario, tipo_documento, fecha_fin)
  where activa;

-- ================================================================
-- 7. CONFIGURACIÓN POR TIPO DE DOCUMENTO
-- ================================================================
create table if not exists public.tipos_documento_config (
  tipo text primary key,
  nombre text not null,
  requiere_aprobacion boolean not null default true,
  publicable_cliente boolean not null default false,
  auto_publicar_al_aprobar boolean not null default false,
  monto_limite_gerencia numeric(14,2),
  activo boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.tipos_documento_config
  (tipo, nombre, requiere_aprobacion, publicable_cliente, auto_publicar_al_aprobar)
values
  ('cotizacion',       'Cotización',                    true,  true,  false),
  ('contrato',         'Contrato',                      true,  true,  false),
  ('adenda',           'Adenda de contrato',            true,  true,  false),
  ('proyecto',         'Proyecto / expediente',         true,  true,  false),
  ('presupuesto',      'Presupuesto',                   true,  true,  false),
  ('cronograma',       'Cronograma',                    true,  true,  false),
  ('entregable',       'Entregable / plano',            true,  true,  false),
  ('valorizacion',     'Valorización',                  true,  true,  false),
  ('informe_avance',   'Informe de avance',             true,  true,  false),
  ('cuaderno_obra',    'Cuaderno de obra',              true,  false, false),
  ('parte_maquinaria', 'Parte de maquinaria',           true,  true,  false),
  ('orden_compra',     'Orden de compra',               true,  false, false),
  ('requerimiento',    'Requerimiento de material',     true,  false, false),
  ('gasto_caja_chica', 'Gasto de caja chica',           true,  false, false),
  ('tareo',            'Tareo de personal',             true,  false, false),
  ('comprobante',      'Comprobante de pago',           true,  true,  false)
on conflict (tipo) do nothing;

-- ================================================================
-- 8. APROBACIONES (una fila por versión)
-- ================================================================
create table if not exists public.aprobaciones (
  id uuid primary key default gen_random_uuid(),
  entidad text not null,
  entidad_id text not null,
  version integer not null default 1 check (version > 0),
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'EN_REVISION', 'OBSERVADO', 'APROBADO', 'PUBLICADO', 'ANULADO')),
  titulo text,
  obra_id bigint,
  solicitado_por uuid not null default auth.uid(),
  solicitado_en timestamptz,
  resuelto_por uuid,
  resuelto_en timestamptz,
  comentario text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (entidad, entidad_id, version)
);

create index if not exists idx_aprobaciones_pendientes on public.aprobaciones (estado, solicitado_en);
create index if not exists idx_aprobaciones_entidad on public.aprobaciones (entidad, entidad_id);
create index if not exists idx_aprobaciones_obra on public.aprobaciones (obra_id);
create index if not exists idx_aprobaciones_solicitante on public.aprobaciones (solicitado_por);

-- ================================================================
-- 9. OBSERVACIONES
-- ================================================================
create table if not exists public.observaciones (
  id uuid primary key default gen_random_uuid(),
  aprobacion_id uuid not null references public.aprobaciones(id) on delete cascade,
  seccion_o_campo text,
  texto text not null,
  resuelto boolean not null default false,
  resuelto_por uuid,
  resuelto_en timestamptz,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);

create index if not exists idx_observaciones_aprobacion on public.observaciones (aprobacion_id);

-- ================================================================
-- 10. PUBLICACIONES (snapshot congelado para la app de clientes)
-- ================================================================
create table if not exists public.publicaciones (
  id uuid primary key default gen_random_uuid(),
  aprobacion_id uuid not null unique references public.aprobaciones(id) on delete restrict,
  entidad text not null,
  entidad_id text not null,
  version integer not null check (version > 0),
  cliente_id uuid references public.clients(id) on delete set null,
  obra_id bigint,
  titulo text,
  snapshot_json jsonb not null,
  archivos_json jsonb not null default '[]'::jsonb,
  publicado_por uuid default auth.uid(),
  publicado_en timestamptz not null default now(),
  visto_por_cliente_en timestamptz,
  anulado_en timestamptz,
  motivo_anulacion text,
  unique (entidad, entidad_id, version)
);

create index if not exists idx_publicaciones_cliente on public.publicaciones (cliente_id, publicado_en desc);
create index if not exists idx_publicaciones_obra on public.publicaciones (obra_id, publicado_en desc);
create index if not exists idx_publicaciones_entidad on public.publicaciones (entidad, entidad_id);

-- ================================================================
-- 11. HELPERS DE PERMISOS
-- ================================================================
create or replace function public.es_gerente()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.usuario_rol
    where usuario_id = auth.uid() and rol_codigo = 'GER' and activo
  )
  or (
    not exists (select 1 from public.usuario_rol where usuario_id = auth.uid() and activo)
    and exists (
      select 1 from public.staff_profiles
      where id = auth.uid() and role in ('admin', 'gerencia')
    )
  );
$$;

create or replace function public.tiene_permiso(p_codigo text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.usuario_rol ur
    join public.rol_permiso rp on rp.rol_codigo = ur.rol_codigo
    where ur.usuario_id = auth.uid()
      and ur.activo
      and rp.permiso_codigo = p_codigo
  )
  or (
    not exists (select 1 from public.usuario_rol where usuario_id = auth.uid() and activo)
    and exists (
      select 1 from public.staff_profiles
      where id = auth.uid() and role in ('admin', 'gerencia')
    )
  );
$$;

create or replace function public.es_delegado(p_tipo text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.delegaciones
    where a_usuario = auth.uid()
      and tipo_documento = p_tipo
      and activa
      and now() between fecha_inicio and fecha_fin
  );
$$;

create or replace function public.puede_aprobar(p_tipo text, p_creado_por uuid default null)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when auth.uid() is null then false
    when public.es_gerente() then true
    when p_creado_por is not null and p_creado_por = auth.uid() then false
    when public.es_delegado(p_tipo) then true
    else public.tiene_permiso(p_tipo || '.aprobar')
  end;
$$;

create or replace function public.puede_publicar(p_tipo text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
     and public.es_gerente()
     and public.tiene_permiso(p_tipo || '.publicar');
$$;

create or replace function public.tiene_alcance(p_tipo text, p_referencia_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or exists (
        select 1 from public.usuario_rol ur
        where ur.usuario_id = auth.uid() and ur.activo and ur.rol_codigo in ('ADM')
      )
      or exists (
        select 1 from public.usuario_alcance ua
        where ua.usuario_id = auth.uid()
          and ua.tipo = p_tipo
          and ua.referencia_id = p_referencia_id
      );
$$;

grant execute on function public.es_gerente() to authenticated;
grant execute on function public.tiene_permiso(text) to authenticated;
grant execute on function public.es_delegado(text) to authenticated;
grant execute on function public.puede_aprobar(text, uuid) to authenticated;
grant execute on function public.puede_publicar(text) to authenticated;
grant execute on function public.tiene_alcance(text, bigint) to authenticated;

-- ================================================================
-- 12. MIS ACCESOS (una sola llamada para el panel)
-- ================================================================
create or replace function public.mis_accesos()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_roles jsonb;
  v_permisos jsonb;
  v_alcances jsonb;
  v_delegaciones jsonb;
begin
  select coalesce(jsonb_agg(distinct ur.rol_codigo), '[]'::jsonb)
  into v_roles
  from public.usuario_rol ur
  where ur.usuario_id = auth.uid() and ur.activo;

  -- Compatibilidad mientras se termina de migrar el personal legado.
  if v_roles = '[]'::jsonb then
    select coalesce(jsonb_agg(distinct mapped.rol), '[]'::jsonb)
    into v_roles
    from (
      select case
        when sp.role in ('admin', 'gerencia') then 'GER'
        when sp.role in ('coordinador', 'especialista_bim') then 'ING'
        when sp.role in ('residente_obra', 'supervisor') then 'RES'
      end as rol
      from public.staff_profiles sp
      where sp.id = auth.uid()
      union
      select 'ADM' from public.staff_profiles sp
      where sp.id = auth.uid() and sp.role = 'admin'
    ) mapped
    where mapped.rol is not null;
  end if;

  select coalesce(jsonb_agg(distinct rp.permiso_codigo), '[]'::jsonb)
  into v_permisos
  from public.rol_permiso rp
  where rp.rol_codigo in (select jsonb_array_elements_text(v_roles));

  select coalesce(jsonb_agg(jsonb_build_object(
           'tipo', ua.tipo,
           'referencia_id', ua.referencia_id
         )), '[]'::jsonb)
  into v_alcances
  from public.usuario_alcance ua
  where ua.usuario_id = auth.uid();

  select coalesce(jsonb_agg(jsonb_build_object(
           'de_usuario', d.de_usuario,
           'tipo_documento', d.tipo_documento,
           'fecha_fin', d.fecha_fin
         )), '[]'::jsonb)
  into v_delegaciones
  from public.delegaciones d
  where d.a_usuario = auth.uid()
    and d.activa
    and now() between d.fecha_inicio and d.fecha_fin;

  return jsonb_build_object(
    'roles', v_roles,
    'permisos', v_permisos,
    'alcances', v_alcances,
    'delegaciones', v_delegaciones
  );
end;
$$;

grant execute on function public.mis_accesos() to authenticated;

-- ================================================================
-- 13. MÁQUINA DE ESTADOS
-- ================================================================
create or replace function public.validar_aprobacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Mantenimiento directo desde SQL Editor / service role.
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

  -- No se permite cambiar la identidad del documento ni su versión.
  new.entidad := old.entidad;
  new.entidad_id := old.entidad_id;
  new.version := old.version;
  new.solicitado_por := old.solicitado_por;
  new.created_at := old.created_at;
  new.updated_at := now();

  if new.estado is not distinct from old.estado then
    return new;
  end if;

  if not (
    (old.estado = 'BORRADOR'    and new.estado in ('EN_REVISION', 'ANULADO')) or
    (old.estado = 'EN_REVISION' and new.estado in ('OBSERVADO', 'APROBADO', 'ANULADO')) or
    (old.estado = 'OBSERVADO'   and new.estado in ('BORRADOR', 'EN_REVISION', 'ANULADO')) or
    (old.estado = 'APROBADO'    and new.estado in ('PUBLICADO', 'ANULADO')) or
    (old.estado = 'PUBLICADO'   and new.estado = 'ANULADO')
  ) then
    raise exception 'Transición de % a % no permitida', old.estado, new.estado;
  end if;

  if new.estado in ('OBSERVADO', 'ANULADO')
     and coalesce(btrim(new.comentario), '') = '' then
    raise exception 'El comentario o motivo es obligatorio para %', new.estado;
  end if;

  if new.estado = 'EN_REVISION' then
    if auth.uid() <> old.solicitado_por and not public.es_gerente() then
      raise exception 'Solo el autor puede enviar el documento a revisión';
    end if;
    new.solicitado_en := coalesce(new.solicitado_en, now());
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

-- ================================================================
-- 14. RPCs DEL FLUJO
-- ================================================================
create or replace function public.crear_aprobacion(
  p_entidad text,
  p_entidad_id text,
  p_titulo text default null,
  p_obra_id bigint default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_version integer;
begin
  if auth.uid() is null then
    raise exception 'Sesión requerida';
  end if;
  if not public.is_staff() then
    raise exception 'Solo el personal interno puede iniciar aprobaciones';
  end if;
  if p_obra_id is not null
     and not exists (select 1 from public.projects where id = p_obra_id) then
    raise exception 'El proyecto/obra indicado no existe (%).', p_obra_id;
  end if;

  select coalesce(max(version), 0) + 1 into v_version
  from public.aprobaciones
  where entidad = p_entidad and entidad_id = p_entidad_id;

  insert into public.aprobaciones (entidad, entidad_id, version, estado, titulo, obra_id, solicitado_por)
  values (p_entidad, p_entidad_id, v_version, 'BORRADOR', p_titulo, p_obra_id, auth.uid())
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.enviar_aprobacion(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.aprobaciones
  set estado = 'EN_REVISION', solicitado_en = coalesce(solicitado_en, now())
  where id = p_id
    and solicitado_por = auth.uid()
    and estado in ('BORRADOR', 'OBSERVADO');

  if not found then
    raise exception 'No se encontró una aprobación propia en estado editable';
  end if;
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

  update public.aprobaciones
  set estado = v_estado,
      comentario = coalesce(p_comentario, comentario),
      resuelto_por = auth.uid(),
      resuelto_en = now(),
      solicitado_en = coalesce(solicitado_en, now())
  where id = p_id;

  if v_estado = 'PUBLICADO' then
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
  if v_aprobacion.estado <> 'EN_REVISION' then
    raise exception 'Solo se puede observar un documento EN_REVISION';
  end if;
  if not public.puede_aprobar(v_aprobacion.entidad, v_aprobacion.solicitado_por) then
    raise exception 'No autorizado a observar este documento';
  end if;

  update public.aprobaciones
  set estado = 'OBSERVADO', comentario = p_comentario, resuelto_por = auth.uid(), resuelto_en = now()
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

create or replace function public.publicar_aprobacion(
  p_id uuid,
  p_snapshot jsonb,
  p_archivos jsonb default '[]'::jsonb,
  p_cliente_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_aprobacion record;
  v_publicacion_id uuid;
begin
  if p_snapshot is null then
    raise exception 'La publicación requiere el snapshot congelado del documento';
  end if;

  select * into v_aprobacion from public.aprobaciones where id = p_id for update;
  if not found then
    raise exception 'Aprobación no encontrada';
  end if;
  if v_aprobacion.estado <> 'APROBADO' then
    raise exception 'Solo se puede publicar un documento APROBADO';
  end if;
  if not public.puede_publicar(v_aprobacion.entidad) then
    raise exception 'No autorizado a publicar este tipo de documento';
  end if;
  if exists (select 1 from public.publicaciones where aprobacion_id = p_id) then
    raise exception 'La versión ya fue publicada; crea una nueva versión para modificarla';
  end if;

  update public.aprobaciones
  set estado = 'PUBLICADO', resuelto_por = auth.uid(), resuelto_en = now()
  where id = p_id;

  insert into public.publicaciones
    (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo, snapshot_json, archivos_json, publicado_por)
  values
    (p_id, v_aprobacion.entidad, v_aprobacion.entidad_id, v_aprobacion.version,
     p_cliente_id, v_aprobacion.obra_id, v_aprobacion.titulo, p_snapshot, coalesce(p_archivos, '[]'::jsonb), auth.uid())
  returning id into v_publicacion_id;

  return v_publicacion_id;
end;
$$;

create or replace function public.anular_aprobacion(p_id uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_aprobacion record;
begin
  if coalesce(btrim(p_motivo), '') = '' then
    raise exception 'El motivo de anulación es obligatorio';
  end if;
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede anular';
  end if;

  select * into v_aprobacion from public.aprobaciones where id = p_id for update;
  if not found then
    raise exception 'Aprobación no encontrada';
  end if;
  if v_aprobacion.estado = 'ANULADO' then
    return;
  end if;

  update public.aprobaciones
  set estado = 'ANULADO', comentario = p_motivo, resuelto_por = auth.uid(), resuelto_en = now()
  where id = p_id;

  update public.publicaciones
  set anulado_en = now(), motivo_anulacion = p_motivo
  where aprobacion_id = p_id and anulado_en is null;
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

create or replace function public.nueva_version_aprobacion(p_entidad text, p_entidad_id text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ultima record;
  v_id uuid;
begin
  select * into v_ultima
  from public.aprobaciones
  where entidad = p_entidad and entidad_id = p_entidad_id
  order by version desc
  limit 1;

  if found and v_ultima.estado not in ('APROBADO', 'PUBLICADO', 'ANULADO') then
    raise exception 'La versión actual todavía está en trámite';
  end if;

  select public.crear_aprobacion(
    p_entidad,
    p_entidad_id,
    coalesce(v_ultima.titulo, p_entidad || ' ' || p_entidad_id),
    v_ultima.obra_id
  ) into v_id;

  return v_id;
end;
$$;

grant execute on function public.crear_aprobacion(text, text, text, bigint) to authenticated;
grant execute on function public.enviar_aprobacion(uuid) to authenticated;
grant execute on function public.aprobar_aprobacion(uuid, text, jsonb, jsonb, uuid) to authenticated;
grant execute on function public.observar_aprobacion(uuid, text, jsonb) to authenticated;
grant execute on function public.publicar_aprobacion(uuid, jsonb, jsonb, uuid) to authenticated;
grant execute on function public.anular_aprobacion(uuid, text) to authenticated;
grant execute on function public.aprobar_aprobaciones_lote(uuid[], text) to authenticated;
grant execute on function public.nueva_version_aprobacion(text, text) to authenticated;

-- ================================================================
-- 15. BANDEJA "POR APROBAR"
-- ================================================================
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
  solicitado_por uuid,
  solicitante_nombre text,
  solicitado_en timestamptz,
  comentario text,
  puede_aprobar boolean,
  puede_publicar boolean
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
    a.solicitado_por,
    coalesce(s.full_name, 'Usuario ' || left(a.solicitado_por::text, 8)) as solicitante_nombre,
    a.solicitado_en,
    a.comentario,
    public.puede_aprobar(a.entidad, a.solicitado_por) as puede_aprobar,
    public.puede_publicar(a.entidad) as puede_publicar
  from public.aprobaciones a
  left join public.projects p on p.id = a.obra_id
  left join public.staff_profiles s on s.id = a.solicitado_por
  where a.estado in ('EN_REVISION', 'OBSERVADO', 'APROBADO')
    and (p_entidad is null or a.entidad = p_entidad)
    and (p_obra_id is null or a.obra_id = p_obra_id)
    and (
      public.es_gerente()
      or public.puede_aprobar(a.entidad, a.solicitado_por)
    )
  order by a.solicitado_en asc nulls last, a.created_at asc;
$$;

grant execute on function public.aprobaciones_pendientes(text, bigint) to authenticated;

-- ================================================================
-- 16. RLS
-- ================================================================
alter table public.roles enable row level security;
alter table public.permisos enable row level security;
alter table public.rol_permiso enable row level security;
alter table public.usuario_rol enable row level security;
alter table public.usuario_alcance enable row level security;
alter table public.delegaciones enable row level security;
alter table public.tipos_documento_config enable row level security;
alter table public.aprobaciones enable row level security;
alter table public.observaciones enable row level security;
alter table public.publicaciones enable row level security;

-- Catálogos: lectura para staff, escritura para Gerencia.
drop policy if exists roles_select_staff on public.roles;
create policy roles_select_staff on public.roles for select to authenticated using (public.is_staff());
drop policy if exists roles_manage_ger on public.roles;
create policy roles_manage_ger on public.roles for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists permisos_select_staff on public.permisos;
create policy permisos_select_staff on public.permisos for select to authenticated using (public.is_staff());
drop policy if exists permisos_manage_ger on public.permisos;
create policy permisos_manage_ger on public.permisos for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists rol_permiso_select_staff on public.rol_permiso;
create policy rol_permiso_select_staff on public.rol_permiso for select to authenticated using (public.is_staff());
drop policy if exists rol_permiso_manage_ger on public.rol_permiso;
create policy rol_permiso_manage_ger on public.rol_permiso for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

-- Asignaciones: cada quien ve las suyas; Gerencia ve todas.
drop policy if exists usuario_rol_select on public.usuario_rol;
create policy usuario_rol_select on public.usuario_rol for select to authenticated
  using (usuario_id = auth.uid() or public.es_gerente() or public.tiene_permiso('usuario.leer'));
drop policy if exists usuario_rol_manage_ger on public.usuario_rol;
create policy usuario_rol_manage_ger on public.usuario_rol for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists usuario_alcance_select on public.usuario_alcance;
create policy usuario_alcance_select on public.usuario_alcance for select to authenticated
  using (usuario_id = auth.uid() or public.es_gerente() or public.tiene_permiso('usuario.leer'));
drop policy if exists usuario_alcance_manage_ger on public.usuario_alcance;
create policy usuario_alcance_manage_ger on public.usuario_alcance for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists delegaciones_select on public.delegaciones;
create policy delegaciones_select on public.delegaciones for select to authenticated
  using (de_usuario = auth.uid() or a_usuario = auth.uid() or public.es_gerente());
drop policy if exists delegaciones_manage_ger on public.delegaciones;
create policy delegaciones_manage_ger on public.delegaciones for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists tipos_documento_select_staff on public.tipos_documento_config;
create policy tipos_documento_select_staff on public.tipos_documento_config for select to authenticated
  using (public.is_staff());
drop policy if exists tipos_documento_manage_ger on public.tipos_documento_config;
create policy tipos_documento_manage_ger on public.tipos_documento_config for all to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

-- Aprobaciones: autor, aprobador/delegado y Gerencia.
drop policy if exists aprobaciones_select on public.aprobaciones;
create policy aprobaciones_select on public.aprobaciones for select to authenticated
  using (
    solicitado_por = auth.uid()
    or resuelto_por = auth.uid()
    or public.es_gerente()
    or public.puede_aprobar(entidad, solicitado_por)
  );
drop policy if exists aprobaciones_insert_autor on public.aprobaciones;
create policy aprobaciones_insert_autor on public.aprobaciones for insert to authenticated
  with check (public.is_staff() and solicitado_por = auth.uid() and estado = 'BORRADOR');
drop policy if exists aprobaciones_update on public.aprobaciones;
create policy aprobaciones_update on public.aprobaciones for update to authenticated
  using (solicitado_por = auth.uid() or public.puede_aprobar(entidad, solicitado_por))
  with check (solicitado_por = auth.uid() or public.puede_aprobar(entidad, solicitado_por));

-- Observaciones: visibles para el autor y para quien puede resolver.
drop policy if exists observaciones_select on public.observaciones;
create policy observaciones_select on public.observaciones for select to authenticated
  using (
    exists (
      select 1 from public.aprobaciones a
      where a.id = observaciones.aprobacion_id
        and (a.solicitado_por = auth.uid() or public.es_gerente() or public.puede_aprobar(a.entidad, a.solicitado_por))
    )
  );
drop policy if exists observaciones_insert_aprobador on public.observaciones;
create policy observaciones_insert_aprobador on public.observaciones for insert to authenticated
  with check (
    exists (
      select 1 from public.aprobaciones a
      where a.id = observaciones.aprobacion_id
        and public.puede_aprobar(a.entidad, a.solicitado_por)
    )
  );
drop policy if exists observaciones_update_autor on public.observaciones;
create policy observaciones_update_autor on public.observaciones for update to authenticated
  using (
    exists (
      select 1 from public.aprobaciones a
      where a.id = observaciones.aprobacion_id
        and (a.solicitado_por = auth.uid() or public.es_gerente() or public.puede_aprobar(a.entidad, a.solicitado_por))
    )
  );

-- Publicaciones: staff con permiso + cliente dueño del snapshot.
drop policy if exists publicaciones_select_staff on public.publicaciones;
create policy publicaciones_select_staff on public.publicaciones for select to authenticated
  using (public.is_staff() and (public.es_gerente() or public.tiene_permiso('publicacion.leer')));
drop policy if exists publicaciones_insert_ger on public.publicaciones;
create policy publicaciones_insert_ger on public.publicaciones for insert to authenticated
  with check (public.es_gerente() and public.tiene_permiso('publicacion.publicar'));
drop policy if exists publicaciones_update_ger on public.publicaciones;
create policy publicaciones_update_ger on public.publicaciones for update to authenticated
  using (public.es_gerente()) with check (public.es_gerente());

drop policy if exists publicaciones_select_cliente on public.publicaciones;
create policy publicaciones_select_cliente on public.publicaciones for select to authenticated
  using (
    anulado_en is null
    and cliente_id is not null
    and exists (
      select 1 from public.clients c
      where c.id = publicaciones.cliente_id and c.auth_user_id = auth.uid()
    )
  );

-- Marcar como vista sin permitir que el cliente modifique el snapshot.
create or replace function public.marcar_publicacion_vista(p_id uuid)
returns void
language sql
security definer
set search_path = public
as $$
  update public.publicaciones p
  set visto_por_cliente_en = coalesce(p.visto_por_cliente_en, now())
  where p.id = p_id
    and p.anulado_en is null
    and exists (
      select 1 from public.clients c
      where c.id = p.cliente_id and c.auth_user_id = auth.uid()
    );
$$;

grant execute on function public.marcar_publicacion_vista(uuid) to authenticated;

-- ================================================================
-- 17. GRANTS
-- ================================================================
grant select, insert, update on public.usuario_rol to authenticated;
grant select, insert, update on public.usuario_alcance to authenticated;
grant select, insert, update on public.delegaciones to authenticated;
grant select, insert, update on public.aprobaciones to authenticated;
grant select, insert, update on public.observaciones to authenticated;
grant select, insert, update on public.publicaciones to authenticated;
grant select on public.roles to authenticated;
grant select on public.permisos to authenticated;
grant select on public.rol_permiso to authenticated;
grant select on public.tipos_documento_config to authenticated;
grant insert, update on public.tipos_documento_config to authenticated;

-- ================================================================
-- 18. PERMISOS EN LAS TABLAS OPERATIVAS EXISTENTES
--     Reemplaza las políticas viejas basadas en staff_profiles.role.
-- ================================================================
do $$
declare
  p record;
  t text;
begin
  foreach t in array array['clients', 'contracts', 'quotations', 'projects'] loop
    for p in
      select policyname from pg_policies
      where schemaname = 'public'
        and tablename = t
        and (
          policyname ilike '%staff%'
          or policyname ilike '%admin%'
          or policyname ilike '%gerencia%'
          or policyname ilike '%coordinador%'
        )
    loop
      execute format('drop policy %I on public.%I', p.policyname, t);
    end loop;
  end loop;
end $$;

-- Clientes
drop policy if exists clients_select_perm on public.clients;
create policy clients_select_perm on public.clients for select to authenticated
  using (public.is_staff() and public.tiene_permiso('cliente.leer'));
drop policy if exists clients_insert_perm on public.clients;
create policy clients_insert_perm on public.clients for insert to authenticated
  with check (public.tiene_permiso('cliente.crear'));
drop policy if exists clients_update_perm on public.clients;
create policy clients_update_perm on public.clients for update to authenticated
  using (public.tiene_permiso('cliente.editar'))
  with check (public.tiene_permiso('cliente.editar'));

-- Cotizaciones
drop policy if exists quotations_select_perm on public.quotations;
create policy quotations_select_perm on public.quotations for select to authenticated
  using (public.tiene_permiso('cotizacion.leer'));
drop policy if exists quotations_insert_perm on public.quotations;
create policy quotations_insert_perm on public.quotations for insert to authenticated
  with check (public.tiene_permiso('cotizacion.crear'));
drop policy if exists quotations_update_perm on public.quotations;
create policy quotations_update_perm on public.quotations for update to authenticated
  using (
    public.tiene_permiso('cotizacion.editar')
    or public.puede_aprobar('cotizacion', quotations.created_by)
  )
  with check (
    public.tiene_permiso('cotizacion.editar')
    or public.puede_aprobar('cotizacion', quotations.created_by)
  );
drop policy if exists quotations_delete_perm on public.quotations;
create policy quotations_delete_perm on public.quotations for delete to authenticated
  using (public.tiene_permiso('cotizacion.anular'));

-- Contratos
drop policy if exists contracts_select_perm on public.contracts;
create policy contracts_select_perm on public.contracts for select to authenticated
  using (public.tiene_permiso('contrato.leer'));
drop policy if exists contracts_insert_perm on public.contracts;
create policy contracts_insert_perm on public.contracts for insert to authenticated
  with check (public.tiene_permiso('contrato.crear'));
drop policy if exists contracts_update_perm on public.contracts;
create policy contracts_update_perm on public.contracts for update to authenticated
  using (public.tiene_permiso('contrato.editar'))
  with check (public.tiene_permiso('contrato.editar'));
drop policy if exists contracts_delete_perm on public.contracts;
create policy contracts_delete_perm on public.contracts for delete to authenticated
  using (public.es_gerente());

-- Proyectos: lectura y edición acotadas por alcance.
drop policy if exists projects_select_perm on public.projects;
create policy projects_select_perm on public.projects for select to authenticated
  using (
    public.tiene_permiso('proyecto.leer')
    and public.tiene_alcance('PROYECTO', projects.id)
  );
drop policy if exists projects_insert_perm on public.projects;
create policy projects_insert_perm on public.projects for insert to authenticated
  with check (public.tiene_permiso('proyecto.crear'));
drop policy if exists projects_update_perm on public.projects;
create policy projects_update_perm on public.projects for update to authenticated
  using (
    public.tiene_permiso('proyecto.editar')
    and public.tiene_alcance('PROYECTO', projects.id)
  )
  with check (
    public.tiene_permiso('proyecto.editar')
    and public.tiene_alcance('PROYECTO', projects.id)
  );
drop policy if exists projects_delete_perm on public.projects;
create policy projects_delete_perm on public.projects for delete to authenticated
  using (public.es_gerente());

-- Al crear un proyecto, su autor queda asignado automáticamente.
create or replace function public.registrar_alcance_proyecto()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
     and exists (select 1 from public.staff_profiles where id = auth.uid()) then
    insert into public.usuario_alcance (usuario_id, tipo, referencia_id, created_by)
    values (auth.uid(), 'PROYECTO', new.id, auth.uid())
    on conflict (usuario_id, tipo, referencia_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_registrar_alcance_proyecto on public.projects;
create trigger trg_registrar_alcance_proyecto
after insert on public.projects
for each row execute function public.registrar_alcance_proyecto();

-- Asignación inicial para proyectos ya existentes (solo si el usuario es staff).
insert into public.usuario_alcance (usuario_id, tipo, referencia_id)
select p.user_id, 'PROYECTO', p.id
from public.projects p
join public.staff_profiles s on s.id = p.user_id
on conflict (usuario_id, tipo, referencia_id) do nothing;

insert into public.usuario_alcance (usuario_id, tipo, referencia_id)
select p.created_by, 'PROYECTO', p.id
from public.projects p
join public.staff_profiles s on s.id = p.created_by
on conflict (usuario_id, tipo, referencia_id) do nothing;

-- ================================================================
-- 19. RPCs LEGADAS DE COTIZACIONES CON EL NUEVO PERMISO
-- ================================================================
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

  insert into public.contracts (client_id, contract_number, service_line, title, status)
  values (v_quotation.client_id, p_contract_number, v_quotation.service_line, v_quotation.title, 'activo')
  returning id into v_contract_id;

  v_project_code := upper(left(v_quotation.service_line, 3)) || '-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into public.projects (
    project_code, title, discipline, status, progress, user_id, client_id,
    service_line, contract_id, contract_number, coordinator_name, coordinator_phone
  )
  values (
    v_project_code,
    v_quotation.title,
    coalesce(v_quotation.discipline, 'General'),
    'En progreso',
    0.05,
    (select auth_user_id from public.clients where id = v_quotation.client_id),
    v_quotation.client_id,
    v_quotation.service_line,
    v_contract_id,
    p_contract_number,
    p_coordinator_name,
    p_coordinator_phone
  )
  returning id into v_project_id;

  -- El autor de la cotización también ve el proyecto que generó su aprobación.
  if v_quotation.created_by is not null
     and exists (select 1 from public.staff_profiles where id = v_quotation.created_by) then
    insert into public.usuario_alcance (usuario_id, tipo, referencia_id, created_by)
    values (v_quotation.created_by, 'PROYECTO', v_project_id, auth.uid())
    on conflict (usuario_id, tipo, referencia_id) do nothing;
  end if;

  update public.quotations
  set status = 'aprobada', contract_id = v_contract_id
  where id = p_quotation_id;

  return v_contract_id;
end;
$$;

create or replace function public.reject_quotation(
  p_quotation_id uuid,
  p_reason text default null::text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_created_by uuid;
begin
  select created_by into v_created_by from public.quotations where id = p_quotation_id;
  if not found then
    raise exception 'Cotización no encontrada';
  end if;
  if not public.puede_aprobar('cotizacion', v_created_by) then
    raise exception 'No autorizado a rechazar esta cotización';
  end if;

  update public.quotations
  set status = 'rechazada', rejection_reason = p_reason
  where id = p_quotation_id and status = 'en_revision';

  if not found then
    raise exception 'Cotización no encontrada o ya procesada';
  end if;
end;
$$;

revoke execute on function public.approve_quotation(uuid, text, text, text) from public, anon;
revoke execute on function public.reject_quotation(uuid, text) from public, anon;
grant execute on function public.approve_quotation(uuid, text, text, text) to authenticated;
grant execute on function public.reject_quotation(uuid, text) to authenticated;

commit;

-- ============================================================================
-- PASO 08/14: consultoria_bim.sql
-- ============================================================================

-- ============================================================================
-- PARTE 4 · CONSULTORÍA BIM
-- Ficha de proyecto, miembros, entregables/revisiones, tareas, horas,
-- consultas RFI, incidencias y costos por centro de costo.
--
-- Requiere haber aplicado antes:
--   supabase/configuracion_sync.sql
--   supabase/roles_permisos_aprobacion.sql
--
-- No reejecutar quotations_control.sql ni seguridad_projects.sql después.
-- Verificación posterior: supabase/consultoria_bim_verificacion.sql
-- ============================================================================

begin;

-- ================================================================
-- 0. PERMISOS Y TIPOS DE APROBACIÓN
-- ================================================================
insert into public.tipos_documento_config
  (tipo, nombre, requiere_aprobacion, publicable_cliente, auto_publicar_al_aprobar, activo)
values ('entregable', 'Entregable BIM', true, true, false, true)
on conflict (tipo) do update
set nombre = excluded.nombre,
    requiere_aprobacion = true,
    publicable_cliente = true,
    activo = true;

-- ================================================================
-- 1. PROYECTO: DATOS DE CONSULTORÍA Y CENTRO DE COSTO
-- ================================================================
alter table public.projects add column if not exists tipo text;
alter table public.projects add column if not exists ubicacion text;
alter table public.projects add column if not exists ubigeo text;
alter table public.projects add column if not exists latitud numeric(10, 7);
alter table public.projects add column if not exists longitud numeric(10, 7);
alter table public.projects add column if not exists responsable_id uuid references public.staff_profiles(id) on delete set null;
alter table public.projects add column if not exists fecha_inicio date;
alter table public.projects add column if not exists fecha_fin date;
alter table public.projects add column if not exists estado text;
alter table public.projects add column if not exists centro_costo_id bigint;

update public.projects
set tipo = case service_line
             when 'obra' then 'OBRA'
             when 'consultoria' then 'CONSULTORIA'
             else coalesce(tipo, 'CONSULTORIA')
           end,
    estado = coalesce(
      estado,
      case status
        when 'En revisión' then 'PLANIFICADO'
        when 'En progreso' then 'EN_EJECUCION'
        when 'Aprobado' then 'EN_EJECUCION'
        when 'Completado' then 'CERRADO'
        when 'Suspendido' then 'PAUSADO'
        else 'PLANIFICADO'
      end
    )
where tipo is null or estado is null;

update public.projects
set centro_costo_id = id
where centro_costo_id is null;

alter table public.projects drop constraint if exists projects_tipo_check;
alter table public.projects
  add constraint projects_tipo_check check (tipo in ('CONSULTORIA', 'OBRA', 'MIXTO'));

alter table public.projects drop constraint if exists projects_estado_check;
alter table public.projects
  add constraint projects_estado_check
  check (estado in ('PLANIFICADO', 'EN_EJECUCION', 'EN_REVISION', 'PAUSADO', 'CERRADO', 'CANCELADO'));

alter table public.projects drop constraint if exists projects_ubigeo_check;
alter table public.projects
  add constraint projects_ubigeo_check check (ubigeo is null or ubigeo ~ '^[0-9]{6}$');

alter table public.projects drop constraint if exists projects_latitud_check;
alter table public.projects
  add constraint projects_latitud_check check (latitud is null or latitud between -90 and 90);

alter table public.projects drop constraint if exists projects_longitud_check;
alter table public.projects
  add constraint projects_longitud_check check (longitud is null or longitud between -180 and 180);

alter table public.projects drop constraint if exists projects_fechas_check;
alter table public.projects
  add constraint projects_fechas_check check (fecha_fin is null or fecha_inicio is null or fecha_fin >= fecha_inicio);

create index if not exists projects_responsable_idx on public.projects (responsable_id);
create index if not exists projects_centro_costo_idx on public.projects (centro_costo_id);

-- Sincroniza el estado nuevo con el status legado (y viceversa) sin romper
-- las pantallas y reportes que todavía leen `status`.
create or replace function public.sync_proyecto_estado()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.centro_costo_id := coalesce(new.centro_costo_id, new.id);

  new.tipo := coalesce(
    new.tipo,
    case new.service_line
      when 'obra' then 'OBRA'
      when 'consultoria' then 'CONSULTORIA'
      else 'CONSULTORIA'
    end
  );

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

  if new.tipo = 'OBRA' then
    new.service_line := 'obra';
  elsif new.tipo = 'CONSULTORIA' then
    new.service_line := 'consultoria';
  end if;

  return new;
end;
$$;

drop trigger if exists sync_proyecto_estado on public.projects;
create trigger sync_proyecto_estado
  before insert or update on public.projects
  for each row execute function public.sync_proyecto_estado();

-- ================================================================
-- 2. MIEMBROS DEL PROYECTO
-- ================================================================
create table if not exists public.proyecto_miembros (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  usuario_id uuid not null references public.staff_profiles(id) on delete cascade,
  rol_proyecto text not null default 'MIEMBRO'
    check (rol_proyecto in ('RESPONSABLE', 'COORDINADOR', 'INGENIERO', 'ARQUITECTO', 'REVISOR', 'MIEMBRO')),
  created_at timestamptz not null default now(),
  created_by uuid,
  unique (proyecto_id, usuario_id)
);

create index if not exists proyecto_miembros_usuario_idx on public.proyecto_miembros (usuario_id);
create index if not exists proyecto_miembros_proyecto_idx on public.proyecto_miembros (proyecto_id);

create or replace function public.es_miembro_proyecto(p_proyecto_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.proyecto_miembros pm
    where pm.proyecto_id = p_proyecto_id
      and pm.usuario_id = auth.uid()
  );
$$;

create or replace function public.puede_gestionar_proyecto(p_proyecto_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or (public.es_miembro_proyecto(p_proyecto_id) and public.tiene_permiso('proyecto.editar'));
$$;

revoke execute on function public.es_miembro_proyecto(bigint) from public, anon;
revoke execute on function public.puede_gestionar_proyecto(bigint) from public, anon;
grant execute on function public.es_miembro_proyecto(bigint) to authenticated;
grant execute on function public.puede_gestionar_proyecto(bigint) to authenticated;

-- Alta automática: creador, responsable y usuario legado del proyecto.
create or replace function public.registrar_miembros_proyecto()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
     and exists (select 1 from public.staff_profiles s where s.id = auth.uid()) then
    insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
    values (new.id, auth.uid(), 'RESPONSABLE')
    on conflict (proyecto_id, usuario_id) do nothing;
  end if;

  if new.responsable_id is not null then
    insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
    values (new.id, new.responsable_id, 'RESPONSABLE')
    on conflict (proyecto_id, usuario_id) do nothing;
  end if;

  if new.user_id is not null
     and exists (select 1 from public.staff_profiles s where s.id = new.user_id) then
    insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
    values (new.id, new.user_id, 'MIEMBRO')
    on conflict (proyecto_id, usuario_id) do nothing;
  end if;

  return new;
end;
$$;

drop trigger if exists registrar_miembros_proyecto on public.projects;
create trigger registrar_miembros_proyecto
  after insert or update of responsable_id, user_id on public.projects
  for each row execute function public.registrar_miembros_proyecto();

-- Mantiene usuario_alcance en espejo para las pantallas y políticas antiguas.
create or replace function public.sync_miembro_alcance()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.usuario_alcance
    where usuario_id = old.usuario_id
      and tipo = 'PROYECTO'
      and referencia_id = old.proyecto_id;
    return old;
  end if;

  insert into public.usuario_alcance (usuario_id, tipo, referencia_id, created_by)
  values (new.usuario_id, 'PROYECTO', new.proyecto_id, auth.uid())
  on conflict (usuario_id, tipo, referencia_id) do nothing;

  return new;
end;
$$;

drop trigger if exists sync_miembro_alcance on public.proyecto_miembros;
create trigger sync_miembro_alcance
  after insert or delete on public.proyecto_miembros
  for each row execute function public.sync_miembro_alcance();

-- Los RPC de cotizaciones siguen creando usuario_alcance. Convertimos ese
-- alcance en membresía para que el autor no pierda acceso al proyecto.
create or replace function public.sync_alcance_a_miembro()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.tipo = 'PROYECTO'
     and exists (select 1 from public.staff_profiles s where s.id = new.usuario_id) then
    insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
    values (new.referencia_id, new.usuario_id, 'MIEMBRO')
    on conflict (proyecto_id, usuario_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists sync_alcance_a_miembro on public.usuario_alcance;
create trigger sync_alcance_a_miembro
  after insert on public.usuario_alcance
  for each row execute function public.sync_alcance_a_miembro();

-- Miembro implica alcance. El alcance por sí solo ya no basta para ver
-- un proyecto: se exige pertenecer al equipo (Gerencia/Administración exentas).
create or replace function public.tiene_alcance(p_tipo text, p_referencia_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.es_gerente()
      or public.tiene_permiso('usuario.leer')
      or case
           when p_tipo = 'PROYECTO' then exists (
             select 1 from public.proyecto_miembros pm
             where pm.proyecto_id = p_referencia_id
               and pm.usuario_id = auth.uid()
           )
           else exists (
             select 1 from public.usuario_alcance ua
             where ua.usuario_id = auth.uid()
               and ua.tipo = p_tipo
               and ua.referencia_id = p_referencia_id
           )
         end;
$$;

revoke execute on function public.tiene_alcance(text, bigint) from public, anon;
grant execute on function public.tiene_alcance(text, bigint) to authenticated;

-- Backfill: todos los que ya tenían alcance o eran responsables.
insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
select ua.referencia_id, ua.usuario_id, 'MIEMBRO'
from public.usuario_alcance ua
join public.projects p on p.id = ua.referencia_id
join public.staff_profiles s on s.id = ua.usuario_id
where ua.tipo = 'PROYECTO'
on conflict (proyecto_id, usuario_id) do nothing;

insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
select p.id, p.responsable_id, 'RESPONSABLE'
from public.projects p
join public.staff_profiles s on s.id = p.responsable_id
where p.responsable_id is not null
on conflict (proyecto_id, usuario_id) do nothing;

insert into public.proyecto_miembros (proyecto_id, usuario_id, rol_proyecto)
select p.id, p.user_id, 'MIEMBRO'
from public.projects p
join public.staff_profiles s on s.id = p.user_id
where p.user_id is not null
on conflict (proyecto_id, usuario_id) do nothing;

-- ================================================================
-- 3. ENTREGABLES Y REVISIONES
-- ================================================================
create table if not exists public.entregables (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  codigo text,
  nombre text not null,
  especialidad text not null
    check (especialidad in ('ARQUITECTURA', 'ESTRUCTURAS', 'MEP', 'COORDINACION', 'MODELADO', 'OTRO')),
  formato text not null check (formato in ('RVT', 'IFC', 'DWG', 'PDF', 'XLSX')),
  fecha_comprometida date,
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  horas_presupuestadas numeric(10, 2) not null default 0 check (horas_presupuestadas >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  unique (proyecto_id, codigo, nombre)
);

create index if not exists entregables_proyecto_idx on public.entregables (proyecto_id);
create index if not exists entregables_responsable_idx on public.entregables (responsable_id);

create table if not exists public.entregable_revisiones (
  id uuid primary key default gen_random_uuid(),
  entregable_id uuid not null references public.entregables(id) on delete cascade,
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  numero integer not null check (numero > 0),
  version_label text not null,
  archivo_path text,
  archivo_nombre text,
  archivo_tipo text,
  archivo_bytes bigint,
  notas_cambio text,
  aprobacion_id uuid references public.aprobaciones(id) on delete set null,
  cliente_estado text not null default 'PENDIENTE'
    check (cliente_estado in ('PENDIENTE', 'CONFORME', 'OBSERVADO')),
  cliente_comentario text,
  cliente_respondido_en timestamptz,
  publicada_en timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  unique (entregable_id, numero),
  unique (entregable_id, version_label)
);

create index if not exists entregable_revisiones_proyecto_idx on public.entregable_revisiones (proyecto_id);
create index if not exists entregable_revisiones_entregable_idx on public.entregable_revisiones (entregable_id);
create index if not exists entregable_revisiones_aprobacion_idx on public.entregable_revisiones (aprobacion_id);

create or replace function public.bim_version_label(p_numero integer)
returns text
language sql
immutable
as $$
  select case
    when p_numero between 1 and 26 then chr(64 + p_numero)
    else p_numero::text
  end;
$$;

create or replace function public.preparar_revision_entregable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_entregable public.entregables%rowtype;
  v_numero integer;
  v_aprobacion uuid;
begin
  select * into v_entregable
  from public.entregables
  where id = new.entregable_id;

  if not found then
    raise exception 'El entregable no existe.';
  end if;

  new.proyecto_id := v_entregable.proyecto_id;

  if new.numero is null or new.numero <= 0 then
    select coalesce(max(er.numero), 0) + 1
      into new.numero
    from public.entregable_revisiones er
    where er.entregable_id = new.entregable_id;
  end if;

  new.version_label := coalesce(nullif(btrim(new.version_label), ''), 'Rev ' || public.bim_version_label(new.numero));

  if new.aprobacion_id is null then
    v_aprobacion := public.crear_aprobacion(
      'entregable',
      new.id,
      v_entregable.nombre || ' · ' || new.version_label,
      v_entregable.proyecto_id
    );
    new.aprobacion_id := v_aprobacion;
  end if;

  return new;
end;
$$;

create or replace function public.enviar_revision_entregable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.aprobacion_id is not null then
    perform public.enviar_aprobacion(new.aprobacion_id);
  end if;
  return new;
end;
$$;

drop trigger if exists preparar_revision_entregable on public.entregable_revisiones;
create trigger preparar_revision_entregable
  before insert on public.entregable_revisiones
  for each row execute function public.preparar_revision_entregable();

drop trigger if exists enviar_revision_entregable on public.entregable_revisiones;
create trigger enviar_revision_entregable
  after insert on public.entregable_revisiones
  for each row execute function public.enviar_revision_entregable();

-- Numeración consecutiva por entregable. El código calcula el número, pero
-- este trigger protege también inserciones externas o reintentos.
create or replace function public.numerar_revision_entregable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or new.numero <= 0 then
    select coalesce(max(er.numero), 0) + 1
      into new.numero
    from public.entregable_revisiones er
    where er.entregable_id = new.entregable_id;
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_revision_entregable on public.entregable_revisiones;
create trigger numerar_revision_entregable
  before insert on public.entregable_revisiones
  for each row execute function public.numerar_revision_entregable();

-- ================================================================
-- 4. TAREAS
-- ================================================================
create table if not exists public.tareas_entregable (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  entregable_id uuid references public.entregables(id) on delete cascade,
  titulo text not null,
  descripcion text,
  estado text not null default 'PENDIENTE'
    check (estado in ('PENDIENTE', 'EN_PROCESO', 'BLOQUEADA', 'HECHA')),
  origen text not null default 'INTERNA'
    check (origen in ('INTERNA', 'CLIENTE', 'RFI', 'INCIDENCIA')),
  responsable_id uuid references public.staff_profiles(id) on delete set null,
  fecha_limite date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid
);

create index if not exists tareas_entregable_proyecto_idx on public.tareas_entregable (proyecto_id);
create index if not exists tareas_entregable_entregable_idx on public.tareas_entregable (entregable_id);
create index if not exists tareas_entregable_responsable_idx on public.tareas_entregable (responsable_id);

create or replace function public.preparar_tarea_entregable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_entregable public.entregables%rowtype;
begin
  if new.entregable_id is not null then
    select * into v_entregable from public.entregables where id = new.entregable_id;
    if not found then
      raise exception 'El entregable no existe.';
    end if;
    if new.proyecto_id is null then
      new.proyecto_id := v_entregable.proyecto_id;
    end if;
    if new.responsable_id is null then
      new.responsable_id := v_entregable.responsable_id;
    end if;
  end if;

  if new.proyecto_id is null then
    raise exception 'La tarea necesita un proyecto.';
  end if;

  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_tarea_entregable on public.tareas_entregable;
create trigger preparar_tarea_entregable
  before insert or update on public.tareas_entregable
  for each row execute function public.preparar_tarea_entregable();

-- ================================================================
-- 5. HORAS Y COSTOS
-- ================================================================
alter table public.staff_profiles
  add column if not exists tarifa_hora numeric(12, 2) not null default 0;

alter table public.staff_profiles drop constraint if exists staff_profiles_tarifa_check;
alter table public.staff_profiles
  add constraint staff_profiles_tarifa_check check (tarifa_hora >= 0);

-- La tarifa es un dato sensible: se cambia por RPC con permiso, no con un
-- update directo desde el panel.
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
  if not (public.es_gerente() or public.tiene_permiso('proyecto.editar')) then
    raise exception 'No tienes permiso para actualizar tarifas.';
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

create table if not exists public.registros_horas (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  entregable_id uuid references public.entregables(id) on delete set null,
  tarea_id uuid references public.tareas_entregable(id) on delete set null,
  usuario_id uuid not null references public.staff_profiles(id) on delete restrict,
  fecha date not null default current_date,
  horas numeric(6, 2) not null check (horas > 0 and horas <= 24),
  tarifa_hora numeric(12, 2) not null default 0 check (tarifa_hora >= 0),
  costo numeric(14, 2) generated always as (round(horas * tarifa_hora, 2)) stored,
  centro_costo_id bigint generated always as (proyecto_id) stored,
  notas text,
  created_at timestamptz not null default now(),
  created_by uuid
);

create index if not exists registros_horas_proyecto_idx on public.registros_horas (proyecto_id);
create index if not exists registros_horas_entregable_idx on public.registros_horas (entregable_id);
create index if not exists registros_horas_usuario_idx on public.registros_horas (usuario_id);
create index if not exists registros_horas_fecha_idx on public.registros_horas (fecha);

create or replace function public.preparar_registro_horas()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tarea public.tareas_entregable%rowtype;
  v_tarifa numeric(12, 2);
begin
  if new.tarifa_hora is null or new.tarifa_hora = 0 then
    select coalesce(s.tarifa_hora, 0) into v_tarifa
    from public.staff_profiles s
    where s.id = new.usuario_id;
    new.tarifa_hora := coalesce(v_tarifa, 0);
  end if;

  if new.tarea_id is not null then
    select * into v_tarea from public.tareas_entregable where id = new.tarea_id;
    if not found then
      raise exception 'La tarea no existe.';
    end if;
    if new.proyecto_id is null then
      new.proyecto_id := v_tarea.proyecto_id;
    end if;
    if new.entregable_id is null then
      new.entregable_id := v_tarea.entregable_id;
    end if;
  end if;

  if new.entregable_id is not null then
    if not exists (
      select 1 from public.entregables e
      where e.id = new.entregable_id and e.proyecto_id = new.proyecto_id
    ) then
      raise exception 'El entregable no pertenece al proyecto.';
    end if;
  end if;

  if new.proyecto_id is null then
    raise exception 'El registro de horas necesita un proyecto.';
  end if;

  return new;
end;
$$;

drop trigger if exists preparar_registro_horas on public.registros_horas;
create trigger preparar_registro_horas
  before insert or update on public.registros_horas
  for each row execute function public.preparar_registro_horas();

-- ================================================================
-- 6. CONSULTAS RFI
-- ================================================================
create table if not exists public.consultas_rfi (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  numero integer not null,
  asunto text not null,
  pregunta text not null,
  respuesta text,
  fecha_limite date,
  impacto_plazo_dias integer not null default 0,
  impacto_costo numeric(14, 2) not null default 0,
  estado text not null default 'BORRADOR'
    check (estado in ('BORRADOR', 'ENVIADA', 'RESPONDIDA', 'CERRADA')),
  origen text not null default 'INTERNA'
    check (origen in ('INTERNA', 'PORTAL')),
  publicada_en timestamptz,
  publicada_por uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  unique (proyecto_id, numero)
);

create index if not exists consultas_rfi_proyecto_idx on public.consultas_rfi (proyecto_id);
create index if not exists consultas_rfi_estado_idx on public.consultas_rfi (estado);

create or replace function public.numerar_consulta_rfi()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or new.numero <= 0 then
    select coalesce(max(c.numero), 0) + 1
      into new.numero
    from public.consultas_rfi c
    where c.proyecto_id = new.proyecto_id;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_consulta_rfi on public.consultas_rfi;
create trigger numerar_consulta_rfi
  before insert or update on public.consultas_rfi
  for each row execute function public.numerar_consulta_rfi();

-- ================================================================
-- 7. INCIDENCIAS BIM
-- ================================================================
create table if not exists public.incidencias_bim (
  id uuid primary key default gen_random_uuid(),
  proyecto_id bigint not null references public.projects(id) on delete cascade,
  numero integer not null,
  especialidad text not null
    check (especialidad in ('ARQUITECTURA', 'ESTRUCTURAS', 'MEP', 'COORDINACION', 'MODELADO', 'OTRO')),
  descripcion text not null,
  captura_path text,
  estado text not null default 'ABIERTA'
    check (estado in ('ABIERTA', 'EN_REVISION', 'RESUELTA', 'CERRADA')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  unique (proyecto_id, numero)
);

create index if not exists incidencias_bim_proyecto_idx on public.incidencias_bim (proyecto_id);
create index if not exists incidencias_bim_estado_idx on public.incidencias_bim (estado);

create or replace function public.numerar_incidencia_bim()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.numero is null or new.numero <= 0 then
    select coalesce(max(i.numero), 0) + 1
      into new.numero
    from public.incidencias_bim i
    where i.proyecto_id = new.proyecto_id;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists numerar_incidencia_bim on public.incidencias_bim;
create trigger numerar_incidencia_bim
  before insert or update on public.incidencias_bim
  for each row execute function public.numerar_incidencia_bim();

-- ================================================================
-- 8. PUBLICACIONES: RESPUESTA DEL CLIENTE Y VIGENCIA
-- ================================================================
alter table public.publicaciones add column if not exists cliente_estado text not null default 'PENDIENTE';
alter table public.publicaciones add column if not exists cliente_comentario text;
alter table public.publicaciones add column if not exists cliente_respondido_en timestamptz;

alter table public.publicaciones drop constraint if exists publicaciones_cliente_estado_check;
alter table public.publicaciones
  add constraint publicaciones_cliente_estado_check
  check (cliente_estado in ('PENDIENTE', 'CONFORME', 'OBSERVADO'));

-- Al publicar una revisión nueva, la anterior deja de estar vigente.
create or replace function public.reemplazar_publicacion_entregable()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_entregable_id uuid;
begin
  if new.entidad <> 'entregable' then
    return new;
  end if;

  if (new.snapshot_json ->> 'entregable_id') ~ '^[0-9a-fA-F-]{36}$' then
    v_entregable_id := (new.snapshot_json ->> 'entregable_id')::uuid;

    update public.publicaciones
    set anulado_en = coalesce(anulado_en, now()),
        motivo_anulacion = coalesce(motivo_anulacion, 'Reemplazada por una revisión más reciente')
    where entidad = 'entregable'
      and id <> new.id
      and anulado_en is null
      and snapshot_json ->> 'entregable_id' = v_entregable_id::text;

    update public.entregable_revisiones
    set publicada_en = now()
    where id::text = new.entidad_id
      and publicada_en is null;
  end if;

  return new;
end;
$$;

drop trigger if exists reemplazar_publicacion_entregable on public.publicaciones;
create trigger reemplazar_publicacion_entregable
  after insert on public.publicaciones
  for each row execute function public.reemplazar_publicacion_entregable();

-- El cliente responde desde la app. Una observación genera una tarea para el
-- autor del entregable y queda registrada como observación de la aprobación.
create or replace function public.cliente_responder_entregable(
  p_publicacion_id uuid,
  p_conforme boolean,
  p_comentario text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pub public.publicaciones%rowtype;
  v_rev public.entregable_revisiones%rowtype;
  v_entregable public.entregables%rowtype;
  v_project public.projects%rowtype;
  v_tarea_id uuid;
  v_comentario text := nullif(btrim(coalesce(p_comentario, '')), '');
begin
  select * into v_pub
  from public.publicaciones
  where id = p_publicacion_id
    and entidad = 'entregable'
    and anulado_en is null;

  if not found then
    raise exception 'La publicación no existe o ya no está vigente.';
  end if;

  select * into v_project from public.projects where id = v_pub.obra_id;
  if not found then
    raise exception 'El proyecto de la publicación no existe.';
  end if;

  if not (
    v_project.user_id = auth.uid()
    or exists (
      select 1 from public.clients c
      where c.id = v_project.client_id and c.auth_user_id = auth.uid()
    )
  ) then
    raise exception 'Solo el cliente del proyecto puede responder este entregable.';
  end if;

  if not p_conforme and v_comentario is null then
    raise exception 'Escribe el detalle de la observación.';
  end if;

  select * into v_rev
  from public.entregable_revisiones
  where id::text = v_pub.entidad_id;

  if not found then
    raise exception 'La revisión publicada no existe.';
  end if;

  select * into v_entregable
  from public.entregables
  where id = v_rev.entregable_id;

  update public.entregable_revisiones
  set cliente_estado = case when p_conforme then 'CONFORME' else 'OBSERVADO' end,
      cliente_comentario = v_comentario,
      cliente_respondido_en = now()
  where id = v_rev.id;

  update public.publicaciones
  set cliente_estado = case when p_conforme then 'CONFORME' else 'OBSERVADO' end,
      cliente_comentario = v_comentario,
      cliente_respondido_en = now()
  where id = v_pub.id;

  if not p_conforme then
    insert into public.tareas_entregable (
      proyecto_id, entregable_id, titulo, descripcion, estado, origen,
      responsable_id, fecha_limite, created_by
    )
    values (
      v_project.id,
      v_entregable.id,
      'Observación del cliente · ' || coalesce(v_entregable.codigo, v_entregable.nombre),
      v_comentario,
      'PENDIENTE',
      'CLIENTE',
      coalesce(v_entregable.responsable_id, v_project.responsable_id),
      current_date + 3,
      auth.uid()
    )
    returning id into v_tarea_id;

    insert into public.observaciones (aprobacion_id, seccion_o_campo, texto, created_by)
    values (v_pub.aprobacion_id, 'Cliente', v_comentario, auth.uid());
  end if;

  return v_tarea_id;
end;
$$;

revoke execute on function public.cliente_responder_entregable(uuid, boolean, text) from public, anon;
grant execute on function public.cliente_responder_entregable(uuid, boolean, text) to authenticated;

-- El cliente puede crear una consulta desde el portal; nace enviada y visible
-- para el equipo. El número y el proyecto los fija el servidor.
create or replace function public.cliente_crear_consulta_rfi(
  p_proyecto_id bigint,
  p_asunto text,
  p_pregunta text,
  p_fecha_limite date default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_project public.projects%rowtype;
  v_id uuid;
begin
  select * into v_project from public.projects where id = p_proyecto_id;
  if not found then
    raise exception 'El proyecto no existe.';
  end if;

  if not (
    v_project.user_id = auth.uid()
    or exists (
      select 1 from public.clients c
      where c.id = v_project.client_id and c.auth_user_id = auth.uid()
    )
  ) then
    raise exception 'Solo el cliente del proyecto puede crear consultas.';
  end if;

  if nullif(btrim(coalesce(p_asunto, '')), '') is null
     or nullif(btrim(coalesce(p_pregunta, '')), '') is null then
    raise exception 'El asunto y la pregunta son obligatorios.';
  end if;

  insert into public.consultas_rfi (
    proyecto_id, numero, asunto, pregunta, fecha_limite, estado, origen,
    publicada_en, publicada_por, created_by
  )
  values (
    p_proyecto_id, 0, btrim(p_asunto), btrim(p_pregunta), p_fecha_limite,
    'ENVIADA', 'PORTAL', now(), auth.uid(), auth.uid()
  )
  returning id into v_id;

  return v_id;
end;
$$;

revoke execute on function public.cliente_crear_consulta_rfi(bigint, text, text, date) from public, anon;
grant execute on function public.cliente_crear_consulta_rfi(bigint, text, text, date) to authenticated;

-- Publicar una RFI interna para el cliente.
create or replace function public.publicar_consulta_rfi(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_consulta public.consultas_rfi%rowtype;
begin
  select * into v_consulta from public.consultas_rfi where id = p_id;
  if not found then
    raise exception 'La consulta no existe.';
  end if;

  if not public.puede_gestionar_proyecto(v_consulta.proyecto_id) then
    raise exception 'No tienes permiso para publicar esta consulta.';
  end if;

  update public.consultas_rfi
  set publicada_en = coalesce(publicada_en, now()),
      publicada_por = coalesce(publicada_por, auth.uid()),
      estado = case when estado = 'BORRADOR' then 'ENVIADA' else estado end
  where id = p_id;
end;
$$;

revoke execute on function public.publicar_consulta_rfi(uuid) from public, anon;
grant execute on function public.publicar_consulta_rfi(uuid) to authenticated;

-- ================================================================
-- 9. VISTAS DE COSTOS (RLS heredada)
-- ================================================================
create or replace view public.v_costos_entregable
with (security_invoker = true)
as
select
  e.id as entregable_id,
  e.proyecto_id,
  e.codigo,
  e.nombre,
  e.horas_presupuestadas,
  coalesce(sum(rh.horas), 0)::numeric(12, 2) as horas_reales,
  coalesce(sum(rh.costo), 0)::numeric(14, 2) as costo_real
from public.entregables e
left join public.registros_horas rh on rh.entregable_id = e.id
group by e.id, e.proyecto_id, e.codigo, e.nombre, e.horas_presupuestadas;

create or replace view public.v_costos_persona
with (security_invoker = true)
as
select
  rh.proyecto_id,
  rh.usuario_id,
  s.full_name,
  s.tarifa_hora,
  sum(rh.horas)::numeric(12, 2) as horas,
  sum(rh.costo)::numeric(14, 2) as costo
from public.registros_horas rh
join public.staff_profiles s on s.id = rh.usuario_id
group by rh.proyecto_id, rh.usuario_id, s.full_name, s.tarifa_hora;

-- ================================================================
-- 10. RLS
-- ================================================================
-- El equipo interno necesita ver a sus compañeros para asignar responsables.
drop policy if exists staff_profiles_select_team on public.staff_profiles;
create policy staff_profiles_select_team on public.staff_profiles
  for select to authenticated
  using (public.is_staff());

alter table public.proyecto_miembros enable row level security;
alter table public.entregables enable row level security;
alter table public.entregable_revisiones enable row level security;
alter table public.tareas_entregable enable row level security;
alter table public.registros_horas enable row level security;
alter table public.consultas_rfi enable row level security;
alter table public.incidencias_bim enable row level security;

-- Miembros
drop policy if exists proyecto_miembros_select on public.proyecto_miembros;
create policy proyecto_miembros_select on public.proyecto_miembros
  for select to authenticated
  using (
    public.es_miembro_proyecto(proyecto_id)
    or public.es_gerente()
    or public.tiene_permiso('usuario.leer')
  );

drop policy if exists proyecto_miembros_gestion on public.proyecto_miembros;
create policy proyecto_miembros_gestion on public.proyecto_miembros
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- Entregables
drop policy if exists entregables_select on public.entregables;
create policy entregables_select on public.entregables
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists entregables_gestion on public.entregables;
create policy entregables_gestion on public.entregables
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- Revisiones
drop policy if exists entregable_revisiones_select on public.entregable_revisiones;
create policy entregable_revisiones_select on public.entregable_revisiones
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists entregable_revisiones_gestion on public.entregable_revisiones;
create policy entregable_revisiones_gestion on public.entregable_revisiones
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- Tareas
drop policy if exists tareas_entregable_select on public.tareas_entregable;
create policy tareas_entregable_select on public.tareas_entregable
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists tareas_entregable_gestion on public.tareas_entregable;
create policy tareas_entregable_gestion on public.tareas_entregable
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- Horas: cada miembro registra las suyas; edición/borrado propio o manager.
drop policy if exists registros_horas_select on public.registros_horas;
create policy registros_horas_select on public.registros_horas
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists registros_horas_insert on public.registros_horas;
create policy registros_horas_insert on public.registros_horas
  for insert to authenticated
  with check (
    usuario_id = auth.uid()
    and (public.es_miembro_proyecto(proyecto_id) or public.puede_gestionar_proyecto(proyecto_id))
  );

drop policy if exists registros_horas_update on public.registros_horas;
create policy registros_horas_update on public.registros_horas
  for update to authenticated
  using (usuario_id = auth.uid() or public.puede_gestionar_proyecto(proyecto_id))
  with check (usuario_id = auth.uid() or public.puede_gestionar_proyecto(proyecto_id));

drop policy if exists registros_horas_delete on public.registros_horas;
create policy registros_horas_delete on public.registros_horas
  for delete to authenticated
  using (usuario_id = auth.uid() or public.puede_gestionar_proyecto(proyecto_id));

-- RFI: el equipo ve las internas; el cliente solo las publicadas de su proyecto.
drop policy if exists consultas_rfi_select_staff on public.consultas_rfi;
create policy consultas_rfi_select_staff on public.consultas_rfi
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists consultas_rfi_select_cliente on public.consultas_rfi;
create policy consultas_rfi_select_cliente on public.consultas_rfi
  for select to authenticated
  using (
    publicada_en is not null
    and exists (
      select 1
      from public.projects p
      join public.clients c on c.id = p.client_id
      where p.id = consultas_rfi.proyecto_id
        and c.auth_user_id = auth.uid()
    )
  );

drop policy if exists consultas_rfi_gestion on public.consultas_rfi;
create policy consultas_rfi_gestion on public.consultas_rfi
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- Incidencias
drop policy if exists incidencias_bim_select on public.incidencias_bim;
create policy incidencias_bim_select on public.incidencias_bim
  for select to authenticated
  using (public.tiene_alcance('PROYECTO', proyecto_id));

drop policy if exists incidencias_bim_gestion on public.incidencias_bim;
create policy incidencias_bim_gestion on public.incidencias_bim
  for all to authenticated
  using (public.puede_gestionar_proyecto(proyecto_id))
  with check (public.puede_gestionar_proyecto(proyecto_id));

-- ================================================================
-- 11. STORAGE DE ENTREGABLES
-- ================================================================
insert into storage.buckets (id, name, public)
values ('entregables', 'entregables', false)
on conflict (id) do nothing;

drop policy if exists entregables_storage_select on storage.objects;
create policy entregables_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.tiene_alcance('PROYECTO', ((storage.foldername(name))[1])::bigint)
  );

drop policy if exists entregables_storage_insert on storage.objects;
create policy entregables_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_gestionar_proyecto(((storage.foldername(name))[1])::bigint)
  );

drop policy if exists entregables_storage_update on storage.objects;
create policy entregables_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_gestionar_proyecto(((storage.foldername(name))[1])::bigint)
  );

drop policy if exists entregables_storage_delete on storage.objects;
create policy entregables_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] ~ '^[0-9]+$'
    and public.puede_gestionar_proyecto(((storage.foldername(name))[1])::bigint)
  );

-- ================================================================
-- 12. GRANTS
-- ================================================================
grant select, insert, update, delete on public.proyecto_miembros to authenticated;
grant select, insert, update, delete on public.entregables to authenticated;
grant select, insert, update, delete on public.entregable_revisiones to authenticated;
grant select, insert, update, delete on public.tareas_entregable to authenticated;
grant select, insert, update, delete on public.registros_horas to authenticated;
grant select, insert, update, delete on public.consultas_rfi to authenticated;
grant select, insert, update, delete on public.incidencias_bim to authenticated;
grant select on public.v_costos_entregable to authenticated;
grant select on public.v_costos_persona to authenticated;
grant update (tarifa_hora) on public.staff_profiles to authenticated;

commit;

-- ============================================================================
-- PASO 09/14: obras_civiles.sql
-- ============================================================================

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
  avance_pct numeric(8, 4) not null default 0 check (avance_pct between 0 and 100),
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
  avance_pct numeric(8, 4) not null default 0 check (avance_pct between 0 and 100),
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
      then round(least(100::numeric, greatest(0::numeric,
        ((coalesce(e.anterior, 0) + coalesce(e.periodo, 0)) / pp.metrado) * 100)), 4)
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
    then round(least(100::numeric, greatest(0::numeric,
      v_acumulado / v_presupuesto.costo_directo * 100)), 4)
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

  return round(least(100::numeric, greatest(0::numeric, v_avance)), 4);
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

drop view if exists public.vw_dashboard_finanzas;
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

  -- Alquiler: no crea proyecto ni obra.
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

revoke execute on function public.generar_contrato_desde_solicitud(uuid, text, text, text) from public, anon;
grant execute on function public.generar_contrato_desde_solicitud(uuid, text, text, text) to authenticated;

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
    raise exception 'La solicitud ya fue % y no admite otro precio.', v_solicitud.estado;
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

insert into storage.buckets (id, name, public)
values
  ('contracts', 'contracts', false),
  ('entregables', 'entregables', false),
  ('obras', 'obras', false),
  ('maquinaria', 'maquinaria', false),
  ('logistica', 'logistica', false),
  ('comprobantes', 'comprobantes', false),
  ('caja-chica', 'caja-chica', false)
on conflict (id) do nothing;

drop policy if exists publicaciones_archivos_select_cliente on storage.objects;
create policy publicaciones_archivos_select_cliente
on storage.objects for select to authenticated
using (
  storage.objects.bucket_id in (
    'contracts', 'entregables', 'obras', 'maquinaria', 'logistica',
    'comprobantes', 'caja-chica'
  )
  and exists (
    select 1
    from public.publicaciones p
    join public.clients c on c.id = p.cliente_id
    where p.anulado_en is null
      and c.auth_user_id = auth.uid()
      and (
        coalesce(p.archivos_json, '[]'::jsonb) @> jsonb_build_array(
          jsonb_build_object(
            'ruta_storage', storage.objects.name,
            'bucket', storage.objects.bucket_id
          )
        )
        or coalesce(p.snapshot_json -> 'archivos', '[]'::jsonb) @> jsonb_build_array(
          jsonb_build_object(
            'ruta_storage', storage.objects.name,
            'bucket', storage.objects.bucket_id
          )
        )
      )
  )
);

do $$
declare
  v_usuario uuid;
  v_gerente uuid;
  v_proyecto bigint;
  v_cliente uuid;
  v_rvt text;
  v_ifc text;
  v_pdf text;
  v_archivo_rvt jsonb;
  v_archivo_ifc jsonb;
  v_archivo_pdf jsonb;
begin
  select id into v_usuario
  from public.staff_profiles
  where role in ('ING', 'RES', 'ADM', 'GER')
  order by case role when 'ING' then 1 when 'RES' then 2 when 'ADM' then 3 else 4 end
  limit 1;

  if v_usuario is null then
    select id into v_usuario from auth.users order by created_at limit 1;
  end if;

  select id into v_gerente
  from public.staff_profiles
  where role = 'GER'
  order by full_name
  limit 1;

  v_gerente := coalesce(v_gerente, v_usuario);

  if v_usuario is null then
    raise exception 'No hay usuarios para crear las aprobaciones demo.';
  end if;

  select p.id, p.client_id into v_proyecto, v_cliente
  from public.projects p
  where p.project_code = 'OBR-DEMO-001' and p.service_line = 'obra'
  limit 1;

  if v_proyecto is null then
    select id, client_id into v_proyecto, v_cliente
    from public.projects
    order by id
    limit 1;
  end if;

  if v_proyecto is null then
    v_rvt := 'demo/modelo-bim-demo.rvt';
    v_ifc := 'demo/modelo-bim-demo.ifc';
    v_pdf := 'demo/avance-demo.pdf';
  else
    v_rvt := v_proyecto::text || '/demo/modelo-bim-demo.rvt';
    v_ifc := v_proyecto::text || '/demo/modelo-bim-demo.ifc';
    v_pdf := v_proyecto::text || '/demo/avance-demo.pdf';
  end if;

  v_archivo_rvt := jsonb_build_array(jsonb_build_object(
    'nombre', 'modelo-bim-demo.rvt',
    'ruta_storage', v_rvt,
    'bucket', 'entregables',
    'tipo_mime', 'application/octet-stream',
    'tamano', 1048576
  ));
  v_archivo_ifc := jsonb_build_array(jsonb_build_object(
    'nombre', 'modelo-bim-demo.ifc',
    'ruta_storage', v_ifc,
    'bucket', 'entregables',
    'tipo_mime', 'application/octet-stream',
    'tamano', 2097152
  ));
  v_archivo_pdf := jsonb_build_array(jsonb_build_object(
    'nombre', 'avance-demo.pdf',
    'ruta_storage', v_pdf,
    'bucket', 'entregables',
    'tipo_mime', 'application/pdf',
    'tamano', 524288
  ));

  insert into public.aprobaciones
    (id, entidad, entidad_id, version, estado, titulo, obra_id, solicitado_por, solicitado_en, comentario)
  values
    ('a1000000-0000-4000-8000-000000000001', 'cronograma', 'DEMO-CRONOGRAMA-01', 1, 'EN_REVISION', 'Cronograma · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '4 hours', 'Revisar programación de hitos BIM'),
    ('a1000000-0000-4000-8000-000000000002', 'presupuesto', 'DEMO-PRESUPUESTO-01', 1, 'EN_REVISION', 'Presupuesto · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '3 hours', 'Validar metrados y costos 2026'),
    ('a1000000-0000-4000-8000-000000000003', 'informe_avance', 'DEMO-INFORME-01', 1, 'EN_REVISION', 'Informe de avance · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '2 hours', 'Revisar avance fisico y fotografias'),
    ('a1000000-0000-4000-8000-000000000004', 'entregable', 'DEMO-ENTREGABLE-RVT-01', 1, 'APROBADO', 'Modelo BIM RVT LOD 300 · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '6 hours', 'Aprobado por Gerencia; pendiente de publicación'),
    ('a1000000-0000-4000-8000-000000000005', 'valorizacion', 'DEMO-VALORIZACION-01', 1, 'APROBADO', 'Valorización · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '5 hours', 'Aprobado por Gerencia; pendiente de publicación'),
    ('a1000000-0000-4000-8000-000000000006', 'avance', 'DEMO-AVANCE-01', 1, 'PUBLICADO', 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '8 hours', 'Publicado para el cliente'),
    ('a1000000-0000-4000-8000-000000000007', 'entregable', 'DEMO-ENTREGABLE-IFC-01', 1, 'PUBLICADO', 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '7 hours', 'Publicado para el cliente')
  on conflict (id) do update set
    entidad = excluded.entidad,
    entidad_id = excluded.entidad_id,
    version = excluded.version,
    estado = excluded.estado,
    titulo = excluded.titulo,
    solicitado_por = excluded.solicitado_por,
    solicitado_en = excluded.solicitado_en,
    comentario = excluded.comentario,
    resuelto_por = case when excluded.estado in ('APROBADO', 'PUBLICADO') then v_gerente else null end,
    resuelto_en = case when excluded.estado in ('APROBADO', 'PUBLICADO') then now() else null end,
    updated_at = now();

  if exists (
    select 1 from pg_trigger
    where tgrelid = 'public.publicaciones'::regclass
      and tgname = 'trg_proteger_publicacion_snapshot'
      and not tgisinternal
  ) then
    alter table public.publicaciones disable trigger trg_proteger_publicacion_snapshot;
  end if;

  insert into public.publicaciones
    (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo, snapshot_json, archivos_json, publicado_por, publicado_en)
  values
    (
      'a1000000-0000-4000-8000-000000000006',
      'avance', 'DEMO-AVANCE-01', 1, v_cliente, v_proyecto,
      'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras',
      jsonb_build_object(
        'tipo', 'avance',
        'titulo', 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras',
        'proyecto_id', v_proyecto,
        'cliente_id', v_cliente,
        'avance_diseno_pct', 86,
        'avance_modelado_pct', 74,
        'archivos', v_archivo_rvt,
        'nota', 'Publicación demo con modelo RVT'
      ),
      v_archivo_rvt, v_gerente, now() - interval '8 hours'
    ),
    (
      'a1000000-0000-4000-8000-000000000007',
      'entregable', 'DEMO-ENTREGABLE-IFC-01', 1, v_cliente, v_proyecto,
      'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras',
      jsonb_build_object(
        'tipo', 'entregable',
        'titulo', 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras',
        'proyecto_id', v_proyecto,
        'cliente_id', v_cliente,
        'entregable_codigo', 'DEMO-IFC-01',
        'version_label', 'v1.0',
        'archivo_path', v_ifc,
        'archivo_nombre', 'modelo-bim-demo.ifc',
        'archivos', v_archivo_ifc,
        'nota', 'Publicación demo con modelo IFC'
      ),
      v_archivo_ifc, v_gerente, now() - interval '7 hours'
    )
  on conflict (aprobacion_id) do update set
    cliente_id = excluded.cliente_id,
    obra_id = excluded.obra_id,
    titulo = excluded.titulo,
    snapshot_json = excluded.snapshot_json,
    archivos_json = excluded.archivos_json,
    anulado_en = null,
    motivo_anulacion = null;

  if exists (
    select 1 from pg_trigger
    where tgrelid = 'public.publicaciones'::regclass
      and tgname = 'trg_proteger_publicacion_snapshot'
      and not tgisinternal
  ) then
    alter table public.publicaciones enable trigger trg_proteger_publicacion_snapshot;
  end if;
end $$;

update public.quotations
set estado_comercial = case
  when upper(btrim(estado_comercial)) in (
    'EN_REVISION', 'ENVIADA', 'OBSERVADA_POR_CLIENTE',
    'ACEPTADA', 'RECHAZADA', 'VENCIDA',
    'ACEPTADA_CLIENTE', 'RECHAZADA_CLIENTE'
  ) then upper(btrim(estado_comercial))
  else null
end
where estado_comercial is not null
  and (
    estado_comercial <> upper(btrim(estado_comercial))
    or upper(btrim(estado_comercial)) not in (
      'EN_REVISION', 'ENVIADA', 'OBSERVADA_POR_CLIENTE',
      'ACEPTADA', 'RECHAZADA', 'VENCIDA',
      'ACEPTADA_CLIENTE', 'RECHAZADA_CLIENTE'
    )
  );

update public.quotations
set status = 'en_revision'
where status is null or status not in ('en_revision', 'pendiente_contrato', 'aprobada', 'rechazada');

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

alter table public.quotations drop constraint if exists quotations_status_check;
alter table public.quotations
  add constraint quotations_status_check
  check (status in ('en_revision', 'pendiente_contrato', 'aprobada', 'rechazada'));

update public.quotations
set status = case
  when status in ('en_revision', 'pendiente_contrato', 'aprobada', 'rechazada') then status
  when upper(trim(status)) in ('EN_REVISION', 'PENDIENTE_CONTRATO', 'APROBADA', 'RECHAZADA') then lower(trim(status))
  else 'en_revision'
end
where status is null
   or status not in ('en_revision', 'pendiente_contrato', 'aprobada', 'rechazada');

alter table public.solicitudes_servicio
  add column if not exists publicacion_id uuid references public.publicaciones(id) on delete set null,
  add column if not exists publicada_por uuid references auth.users(id) on delete set null,
  add column if not exists publicada_en timestamptz,
  add column if not exists cliente_respuesta_en timestamptz,
  add column if not exists cliente_acepta boolean,
  add column if not exists contrato_id uuid references public.contracts(id) on delete set null;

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

    update public.solicitudes_servicio
    set contrato_id = r.id,
        cliente_acepta = true,
        cliente_respuesta_en = coalesce(cliente_respuesta_en, now())
    where id = v_solicitud_id;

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
  r record;
begin
  for r in
    select conname
    from pg_constraint
    where conrelid = 'public.solicitudes_servicio'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%estado%'
  loop
    execute format('alter table public.solicitudes_servicio drop constraint %I', r.conname);
  end loop;
end $$;

alter table public.solicitudes_servicio
  add constraint solicitudes_servicio_estado_check
  check (estado in (
    'PENDIENTE_PRECIO', 'COTIZADA', 'APROBADA', 'PUBLICADA',
    'ACEPTADA', 'RECHAZADA'
  ));

do $$
begin
  insert into public.permisos (codigo, modulo, accion, descripcion)
  values ('solicitud.publicar', 'solicitud', 'publicar', 'Publicar cotización de solicitud al cliente')
  on conflict (codigo) do nothing;

  insert into public.rol_permiso (rol_codigo, permiso_codigo)
  select 'GER', 'solicitud.publicar'
  where exists (select 1 from public.roles where codigo = 'GER')
  on conflict do nothing;

  delete from public.rol_permiso
  where rol_codigo = 'ADM' and permiso_codigo = 'solicitud.publicar';
end $$;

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

  if v_solicitud.cotizacion_id is null then
    insert into public.quotations (
      client_id, tipo, service_line, title, description, discipline,
      estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
      servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
      created_by, solicitud_id, created_at, updated_at
    ) values (
      v_solicitud.cliente_id, v_solicitud.tipo, v_service_line, v_solicitud.titulo,
      v_solicitud.descripcion, 'General', v_solicitud.cantidad, 'en_revision', 'EN_REVISION',
      v_solicitud.moneda, v_subtotal, round(v_subtotal * 0.18, 2), v_subtotal + round(v_subtotal * 0.18, 2),
      'SOLICITUD-SERVICIO', v_solicitud.titulo, v_solicitud.unidad, v_precio,
      auth.uid(), v_solicitud.id, now(), now()
    )
    returning id into v_quotation_id;
  else
    v_quotation_id := v_solicitud.cotizacion_id;
    update public.quotations
    set service_line = v_service_line,
        title = v_solicitud.titulo,
        description = v_solicitud.descripcion,
        estimated_area = v_solicitud.cantidad,
        estado_comercial = 'EN_REVISION',
        moneda = v_solicitud.moneda,
        subtotal = v_subtotal,
        igv = round(v_subtotal * 0.18, 2),
        total = v_subtotal + round(v_subtotal * 0.18, 2),
        servicio_codigo = 'SOLICITUD-SERVICIO',
        servicio_nombre = v_solicitud.titulo,
        servicio_unidad = v_solicitud.unidad,
        servicio_precio_referencial = v_precio,
        updated_at = now()
    where id = v_quotation_id;
  end if;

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

create or replace function public.publicar_cotizacion_solicitud(
  p_solicitud_id uuid,
  p_mensaje text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_quotation public.quotations%rowtype;
  v_aprobacion_id uuid;
  v_publicacion_id uuid;
  v_version integer;
  v_titulo text;
begin
  if not public.puede_publicar('solicitud') then
    raise exception 'Solo Gerencia puede publicar la cotización al cliente.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada.';
  end if;
  if v_solicitud.estado <> 'APROBADA' then
    raise exception 'La solicitud debe estar APROBADA antes de publicar la cotización.';
  end if;
  if v_solicitud.cotizacion_id is null then
    raise exception 'La solicitud no tiene cotización oficial.';
  end if;

  select * into v_quotation
  from public.quotations
  where id = v_solicitud.cotizacion_id;

  if not found then
    raise exception 'Cotización no encontrada.';
  end if;
  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % y no se puede publicar nuevamente.', v_quotation.status;
  end if;

  v_titulo := coalesce(v_solicitud.titulo, 'Cotización de servicio');
  v_version := coalesce((
    select max(version) + 1
    from public.aprobaciones
    where entidad = 'cotizacion' and entidad_id = v_quotation.id::text
  ), 1);

  insert into public.aprobaciones (
    entidad, entidad_id, version, estado, titulo, obra_id,
    solicitado_por, solicitado_en, resuelto_por, resuelto_en, comentario
  ) values (
    'cotizacion', v_quotation.id::text, v_version, 'PUBLICADO', v_titulo, null,
    auth.uid(), now(), auth.uid(), now(),
    nullif(trim(coalesce(p_mensaje, '')), '')
  )
  returning id into v_aprobacion_id;

  insert into public.publicaciones (
    aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
    snapshot_json, archivos_json, publicado_por, publicado_en
  ) values (
    v_aprobacion_id, 'cotizacion', v_quotation.id::text, v_version,
    v_solicitud.cliente_id, null, v_titulo,
    jsonb_build_object(
      'tipo', 'cotizacion',
      'solicitud_id', v_solicitud.id,
      'titulo', v_titulo,
      'cliente_id', v_solicitud.cliente_id,
      'moneda', v_solicitud.moneda,
      'cantidad', v_solicitud.cantidad,
      'precio_unitario', v_solicitud.precio_aprobado,
      'subtotal', v_quotation.subtotal,
      'igv', v_quotation.igv,
      'total', v_quotation.total,
      'mensaje', nullif(trim(coalesce(p_mensaje, '')), ''),
      'estado', 'ENVIADA_AL_CLIENTE'
    ),
    '[]'::jsonb, auth.uid(), now()
  )
  returning id into v_publicacion_id;

  update public.solicitudes_servicio
  set estado = 'PUBLICADA',
      publicacion_id = v_publicacion_id,
      publicada_por = auth.uid(),
      publicada_en = now(),
      updated_at = now()
  where id = p_solicitud_id;

  update public.quotations
  set estado_comercial = 'ENVIADA'
  where id = v_quotation.id;

  return v_publicacion_id;
end
$$;

create or replace function public.cliente_responder_solicitud(
  p_solicitud_id uuid,
  p_acepta boolean,
  p_cliente_id uuid default null,
  p_motivo text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cliente_id uuid;
  v_solicitud public.solicitudes_servicio%rowtype;
begin
  select c.id into v_cliente_id
  from public.clients c
  where c.auth_user_id = auth.uid()
    and (p_cliente_id is null or c.id = p_cliente_id)
  limit 1;

  if v_cliente_id is null then
    raise exception 'No autorizado: el usuario no está vinculado a un cliente.';
  end if;
  if p_acepta is null then
    raise exception 'Debes aceptar o rechazar la cotización.';
  end if;
  if not p_acepta and (p_motivo is null or char_length(trim(p_motivo)) < 5) then
    raise exception 'Indica el motivo del rechazo.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id and cliente_id = v_cliente_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada para este cliente.';
  end if;
  if v_solicitud.estado <> 'PUBLICADA' then
    raise exception 'La cotización no está pendiente de respuesta del cliente.';
  end if;

  update public.solicitudes_servicio
  set estado = case when p_acepta then 'ACEPTADA' else 'RECHAZADA' end,
      cliente_acepta = p_acepta,
      cliente_respuesta_en = now(),
      motivo_rechazo = case when p_acepta then null else trim(p_motivo) end,
      updated_at = now()
  where id = p_solicitud_id;

  if v_solicitud.cotizacion_id is not null then
    update public.quotations
    set estado_comercial = case when p_acepta then 'ACEPTADA_CLIENTE' else 'RECHAZADA_CLIENTE' end,
        status = case when p_acepta then 'pendiente_contrato' else 'rechazada' end,
        updated_at = now()
    where id = v_solicitud.cotizacion_id;
  end if;

  if v_solicitud.publicacion_id is not null then
    update public.publicaciones
    set cliente_estado = case when p_acepta then 'CONFORME' else 'OBSERVADO' end,
        cliente_comentario = nullif(trim(coalesce(p_motivo, '')), ''),
        cliente_respondido_en = now()
    where id = v_solicitud.publicacion_id;
  end if;

  return p_acepta;
end
$$;

grant execute on function public.publicar_cotizacion_solicitud(uuid, text) to authenticated;
grant execute on function public.cliente_responder_solicitud(uuid, boolean, uuid, text) to authenticated;

create table if not exists public.solicitud_archivos (
  id uuid primary key default gen_random_uuid(),
  solicitud_id uuid not null references public.solicitudes_servicio(id) on delete cascade,
  nombre text not null,
  ruta_storage text not null,
  bucket text not null default 'entregables',
  tipo_mime text,
  tamano bigint,
  uploaded_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (solicitud_id, bucket, ruta_storage)
);

alter table public.solicitud_archivos enable row level security;

drop policy if exists solicitud_archivos_select_internal on public.solicitud_archivos;
create policy solicitud_archivos_select_internal on public.solicitud_archivos
  for select to authenticated
  using (public.es_gerente() or public.tiene_permiso('solicitud.leer'));

drop policy if exists solicitud_archivos_insert_internal on public.solicitud_archivos;
create policy solicitud_archivos_insert_internal on public.solicitud_archivos
  for insert to authenticated
  with check (public.es_gerente() or public.tiene_permiso('solicitud.preciar'));

drop policy if exists solicitud_archivos_delete_internal on public.solicitud_archivos;
create policy solicitud_archivos_delete_internal on public.solicitud_archivos
  for delete to authenticated
  using (
    public.es_gerente()
    or uploaded_by = auth.uid()
  );

grant select, insert, delete on public.solicitud_archivos to authenticated;

drop policy if exists solicitud_archivos_storage_select on storage.objects;
create policy solicitud_archivos_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] = 'solicitudes'
    and (public.es_gerente() or public.tiene_permiso('solicitud.leer'))
  );

drop policy if exists solicitud_archivos_storage_insert on storage.objects;
create policy solicitud_archivos_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] = 'solicitudes'
    and (storage.foldername(name))[2] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (public.es_gerente() or public.tiene_permiso('solicitud.preciar'))
  );

drop policy if exists solicitud_archivos_storage_delete on storage.objects;
create policy solicitud_archivos_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'entregables'
    and (storage.foldername(name))[1] = 'solicitudes'
    and (public.es_gerente() or exists (
      select 1
      from public.solicitud_archivos sa
      where sa.ruta_storage = storage.objects.name
        and sa.bucket = storage.objects.bucket_id
        and sa.uploaded_by = auth.uid()
    ))
  );

create or replace function public.registrar_archivo_solicitud(
  p_solicitud_id uuid,
  p_nombre text,
  p_ruta_storage text,
  p_bucket text default 'entregables',
  p_tipo_mime text default null,
  p_tamano bigint default null
)
returns uuid
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_archivo_id uuid;
begin
  if not (public.es_gerente() or public.tiene_permiso('solicitud.preciar')) then
    raise exception 'Solo Gerencia o Ingeniería pueden subir archivos de la solicitud.';
  end if;
  if p_bucket <> 'entregables' then
    raise exception 'El bucket permitido es entregables.';
  end if;
  if p_nombre is null or char_length(trim(p_nombre)) = 0 then
    raise exception 'El nombre del archivo es obligatorio.';
  end if;
  if p_ruta_storage is null or p_ruta_storage !~ ('^solicitudes/' || p_solicitud_id::text || '/[^/]+$') then
    raise exception 'La ruta del archivo no corresponde a la solicitud.';
  end if;
  if coalesce(p_tamano, 0) <= 0 then
    raise exception 'El archivo debe tener contenido.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id;

  if not found then
    raise exception 'Solicitud no encontrada.';
  end if;
  if v_solicitud.estado not in ('PENDIENTE_PRECIO', 'COTIZADA', 'APROBADA') then
    raise exception 'La solicitud ya fue enviada al cliente; no se pueden agregar archivos.';
  end if;
  if not exists (
    select 1
    from storage.objects
    where bucket_id = p_bucket and name = p_ruta_storage
  ) then
    raise exception 'El archivo no existe en Storage.';
  end if;

  insert into public.solicitud_archivos (
    solicitud_id, nombre, ruta_storage, bucket, tipo_mime, tamano, uploaded_by
  ) values (
    p_solicitud_id, trim(p_nombre), p_ruta_storage, p_bucket, p_tipo_mime, p_tamano, auth.uid()
  )
  on conflict (solicitud_id, bucket, ruta_storage) do update set
    nombre = excluded.nombre,
    tipo_mime = excluded.tipo_mime,
    tamano = excluded.tamano,
    uploaded_by = excluded.uploaded_by,
    created_at = now()
  returning id into v_archivo_id;

  return v_archivo_id;
end
$$;

create or replace function public.eliminar_archivo_solicitud(
  p_archivo_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_archivo public.solicitud_archivos%rowtype;
  v_estado text;
begin
  select * into v_archivo
  from public.solicitud_archivos
  where id = p_archivo_id;

  if not found then
    raise exception 'Archivo no encontrado.';
  end if;

  select estado into v_estado
  from public.solicitudes_servicio
  where id = v_archivo.solicitud_id;

  if v_estado not in ('PENDIENTE_PRECIO', 'COTIZADA', 'APROBADA') then
    raise exception 'La solicitud ya fue enviada al cliente; no se pueden eliminar archivos.';
  end if;
  if not (public.es_gerente() or v_archivo.uploaded_by = auth.uid()) then
    raise exception 'No tienes permiso para eliminar este archivo.';
  end if;

  delete from storage.objects
  where bucket_id = v_archivo.bucket and name = v_archivo.ruta_storage;

  delete from public.solicitud_archivos
  where id = p_archivo_id;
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
  if not exists (
    select 1 from public.solicitud_archivos where solicitud_id = p_solicitud_id
  ) then
    raise exception 'Sube al menos un archivo antes de aprobar la cotización.';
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

  if v_solicitud.cotizacion_id is null then
    insert into public.quotations (
      client_id, tipo, service_line, title, description, discipline,
      estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
      servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
      created_by, solicitud_id, created_at, updated_at
    ) values (
      v_solicitud.cliente_id, v_solicitud.tipo, v_service_line, v_solicitud.titulo,
      v_solicitud.descripcion, 'General', v_solicitud.cantidad, 'en_revision', 'EN_REVISION',
      v_solicitud.moneda, v_subtotal, round(v_subtotal * 0.18, 2), v_subtotal + round(v_subtotal * 0.18, 2),
      'SOLICITUD-SERVICIO', v_solicitud.titulo, v_solicitud.unidad, v_precio,
      auth.uid(), v_solicitud.id, now(), now()
    )
    returning id into v_quotation_id;
  else
    v_quotation_id := v_solicitud.cotizacion_id;
    update public.quotations
    set service_line = v_service_line,
        title = v_solicitud.titulo,
        description = v_solicitud.descripcion,
        estimated_area = v_solicitud.cantidad,
        estado_comercial = 'EN_REVISION',
        moneda = v_solicitud.moneda,
        subtotal = v_subtotal,
        igv = round(v_subtotal * 0.18, 2),
        total = v_subtotal + round(v_subtotal * 0.18, 2),
        servicio_codigo = 'SOLICITUD-SERVICIO',
        servicio_nombre = v_solicitud.titulo,
        servicio_unidad = v_solicitud.unidad,
        servicio_precio_referencial = v_precio,
        updated_at = now()
    where id = v_quotation_id;
  end if;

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

create or replace function public.publicar_cotizacion_solicitud(
  p_solicitud_id uuid,
  p_mensaje text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_quotation public.quotations%rowtype;
  v_aprobacion_id uuid;
  v_publicacion_id uuid;
  v_version integer;
  v_titulo text;
  v_archivos jsonb;
begin
  if not public.puede_publicar('solicitud') then
    raise exception 'Solo Gerencia puede publicar la cotización al cliente.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada.';
  end if;
  if v_solicitud.estado <> 'APROBADA' then
    raise exception 'La solicitud debe estar APROBADA antes de publicar la cotización.';
  end if;
  if v_solicitud.cotizacion_id is null then
    raise exception 'La solicitud no tiene cotización oficial.';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'nombre', sa.nombre,
        'ruta_storage', sa.ruta_storage,
        'bucket', sa.bucket,
        'tipo_mime', sa.tipo_mime,
        'tamano', sa.tamano
      )
      order by sa.created_at
    ),
    '[]'::jsonb
  )
  into v_archivos
  from public.solicitud_archivos sa
  where sa.solicitud_id = p_solicitud_id;

  if jsonb_array_length(v_archivos) = 0 then
    raise exception 'No hay archivos aprobados para publicar al cliente.';
  end if;

  select * into v_quotation
  from public.quotations
  where id = v_solicitud.cotizacion_id;

  if not found then
    raise exception 'Cotización no encontrada.';
  end if;
  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % y no se puede publicar nuevamente.', v_quotation.status;
  end if;

  v_titulo := coalesce(v_solicitud.titulo, 'Cotización de servicio');
  v_version := coalesce((
    select max(version) + 1
    from public.aprobaciones
    where entidad = 'cotizacion' and entidad_id = v_quotation.id::text
  ), 1);

  insert into public.aprobaciones (
    entidad, entidad_id, version, estado, titulo, obra_id,
    solicitado_por, solicitado_en, resuelto_por, resuelto_en, comentario
  ) values (
    'cotizacion', v_quotation.id::text, v_version, 'PUBLICADO', v_titulo, null,
    auth.uid(), now(), auth.uid(), now(),
    nullif(trim(coalesce(p_mensaje, '')), '')
  )
  returning id into v_aprobacion_id;

  insert into public.publicaciones (
    aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
    snapshot_json, archivos_json, publicado_por, publicado_en
  ) values (
    v_aprobacion_id, 'cotizacion', v_quotation.id::text, v_version,
    v_solicitud.cliente_id, null, v_titulo,
    jsonb_build_object(
      'tipo', 'cotizacion',
      'solicitud_id', v_solicitud.id,
      'titulo', v_titulo,
      'cliente_id', v_solicitud.cliente_id,
      'moneda', v_solicitud.moneda,
      'cantidad', v_solicitud.cantidad,
      'precio_unitario', v_solicitud.precio_aprobado,
      'subtotal', v_quotation.subtotal,
      'igv', v_quotation.igv,
      'total', v_quotation.total,
      'mensaje', nullif(trim(coalesce(p_mensaje, '')), ''),
      'estado', 'ENVIADA_AL_CLIENTE',
      'archivos', v_archivos
    ),
    v_archivos, auth.uid(), now()
  )
  returning id into v_publicacion_id;

  update public.solicitudes_servicio
  set estado = 'PUBLICADA',
      publicacion_id = v_publicacion_id,
      publicada_por = auth.uid(),
      publicada_en = now(),
      updated_at = now()
  where id = p_solicitud_id;

  update public.quotations
  set estado_comercial = 'ENVIADA'
  where id = v_quotation.id;

  return v_publicacion_id;
end
$$;

grant execute on function public.registrar_archivo_solicitud(uuid, text, text, text, text, bigint) to authenticated;
grant execute on function public.eliminar_archivo_solicitud(uuid) to authenticated;
grant execute on function public.aprobar_precio_solicitud_servicio(uuid, numeric) to authenticated;
grant execute on function public.publicar_cotizacion_solicitud(uuid, text) to authenticated;
grant execute on function public.cliente_responder_solicitud(uuid, boolean, uuid, text) to authenticated;

do $$
declare
  v_cliente uuid;
  v_cliente_usuario uuid;
  v_gerente uuid;
  v_ingeniero uuid;
  v_proyecto bigint;
  v_cotizacion uuid := 'b2000000-0000-4000-8000-000000000001';
  v_aprobacion uuid := 'b3000000-0000-4000-8000-000000000001';
  v_publicacion uuid := 'b4000000-0000-4000-8000-000000000001';
  v_archivo jsonb;
begin
  select c.id, c.auth_user_id into v_cliente, v_cliente_usuario
  from public.clients c
  order by c.created_at
  limit 1;

  select id into v_gerente
  from public.staff_profiles
  where role in ('GER', 'gerencia', 'admin')
  order by case when role = 'GER' then 1 else 2 end, full_name
  limit 1;

  select id into v_ingeniero
  from public.staff_profiles
  where role in ('ING', 'coordinador', 'especialista_bim')
  order by full_name
  limit 1;

  if v_cliente is null then
    raise exception 'No hay clientes para crear la demo del flujo del cliente.';
  end if;
  if v_gerente is null then
    raise exception 'No hay personal de Gerencia para crear la demo del flujo del cliente.';
  end if;

  select id into v_proyecto from public.projects order by id limit 1;

  if v_proyecto is null then
    v_archivo := jsonb_build_array(jsonb_build_object(
      'nombre', 'propuesta-cotizacion-demo.pdf',
      'ruta_storage', 'demo/propuesta-cotizacion-demo.pdf',
      'bucket', 'entregables',
      'tipo_mime', 'application/pdf',
      'tamano', 262144
    ));
  else
    v_archivo := jsonb_build_array(jsonb_build_object(
      'nombre', 'propuesta-cotizacion-demo.pdf',
      'ruta_storage', v_proyecto::text || '/demo/propuesta-cotizacion-demo.pdf',
      'bucket', 'entregables',
      'tipo_mime', 'application/pdf',
      'tamano', 262144
    ));
  end if;

  insert into public.solicitudes_servicio (
    id, cliente_id, titulo, descripcion, tipo, unidad, cantidad, ubicacion,
    fecha_deseada, estado, moneda, origen, creado_por
  ) values
    (
      'b1000000-0000-4000-8000-000000000001', v_cliente,
      'Modelado BIM de casa de dos pisos',
      'El cliente solicita modelo arquitectónico BIM LOD 300 de vivienda de dos pisos, con plantas, elevaciones y memorias de metrados.',
      'BIM', 'm2', 180, 'Ayacucho',
      current_date + 20, 'PENDIENTE_PRECIO', 'PEN', 'CLIENTE', v_cliente_usuario
    ),
    (
      'b1000000-0000-4000-8000-000000000002', v_cliente,
      'Modelado BIM de departamento tipo',
      'Modelo BIM de departamento tipo para repetición en bloque, con coordinación de especialidades y entregables IFC/RVT.',
      'BIM', 'm2', 95, 'Lima',
      current_date + 15, 'COTIZADA', 'PEN', 'CLIENTE', v_cliente_usuario
    ),
    (
      'b1000000-0000-4000-8000-000000000003', v_cliente,
      'Elaboración de modelo BIM para casa de playa',
      'Servicio integral de modelado BIM, compatibilización y entrega de planos para casa de playa de 120 m2.',
      'MIXTO', 'glb', 1, 'Paracas',
      current_date + 30, 'PUBLICADA', 'PEN', 'CLIENTE', v_cliente_usuario
    )
  on conflict (id) do update set
    cliente_id = excluded.cliente_id,
    titulo = excluded.titulo,
    descripcion = excluded.descripcion,
    tipo = excluded.tipo,
    unidad = excluded.unidad,
    cantidad = excluded.cantidad,
    ubicacion = excluded.ubicacion,
    fecha_deseada = excluded.fecha_deseada,
    estado = excluded.estado,
    moneda = excluded.moneda,
    origen = excluded.origen,
    creado_por = excluded.creado_por,
    updated_at = now();

  update public.solicitudes_servicio
  set precio_ingeniero = 185.00,
      precio_observacion = 'Incluye modelado arquitectónico y coordinación BIM.',
      ingeniero_responsable_id = v_ingeniero,
      preciado_por = v_ingeniero,
      preciado_en = now() - interval '1 day'
  where id = 'b1000000-0000-4000-8000-000000000002';

  insert into public.quotations (
    id, client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  ) values (
    v_cotizacion, v_cliente, 'MIXTO', 'mixto',
    'Elaboración de modelo BIM para casa de playa',
    'Servicio integral de modelado BIM, compatibilización y entrega de planos para casa de playa de 120 m2.',
    'General', 1, 'en_revision', 'ENVIADA', 'PEN',
    25800.00, 4644.00, 30444.00,
    'SOLICITUD-SERVICIO', 'Elaboración de modelo BIM para casa de playa', 'glb', 25800.00,
    v_gerente, 'b1000000-0000-4000-8000-000000000003', now() - interval '2 days', now() - interval '2 days'
  )
  on conflict (id) do update set
    client_id = excluded.client_id,
    title = excluded.title,
    description = excluded.description,
    status = 'en_revision',
    estado_comercial = 'ENVIADA',
    subtotal = excluded.subtotal,
    igv = excluded.igv,
    total = excluded.total,
    updated_at = now();

  update public.solicitudes_servicio
  set estado = 'PUBLICADA',
      precio_ingeniero = 25800.00,
      precio_aprobado = 25800.00,
      precio_observacion = 'Precio aprobado por Gerencia y enviado a la app del cliente.',
      ingeniero_responsable_id = v_ingeniero,
      preciado_por = v_ingeniero,
      preciado_en = now() - interval '2 days',
      aprobado_por = v_gerente,
      aprobado_en = now() - interval '1 day',
      cotizacion_id = v_cotizacion,
      publicada_por = v_gerente,
      publicada_en = now() - interval '1 day'
  where id = 'b1000000-0000-4000-8000-000000000003';

  insert into public.aprobaciones (
    id, entidad, entidad_id, version, estado, titulo, obra_id,
    solicitado_por, solicitado_en, resuelto_por, resuelto_en, comentario
  ) values (
    v_aprobacion, 'cotizacion', v_cotizacion::text, 1, 'PUBLICADO',
    'Cotización enviada al cliente · modelo BIM casa de playa', null,
    v_gerente, now() - interval '1 day', v_gerente, now() - interval '1 day',
    'Publicada desde la solicitud del cliente.'
  )
  on conflict (id) do update set
    estado = 'PUBLICADO',
    titulo = excluded.titulo,
    resuelto_por = excluded.resuelto_por,
    resuelto_en = excluded.resuelto_en,
    comentario = excluded.comentario,
    updated_at = now();

  insert into public.publicaciones (
    id, aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
    snapshot_json, archivos_json, publicado_por, publicado_en
  ) values (
    v_publicacion, v_aprobacion, 'cotizacion', v_cotizacion::text, 1,
    v_cliente, null, 'Cotización enviada al cliente · modelo BIM casa de playa',
    jsonb_build_object(
      'tipo', 'cotizacion',
      'solicitud_id', 'b1000000-0000-4000-8000-000000000003',
      'titulo', 'Elaboración de modelo BIM para casa de playa',
      'cliente_id', v_cliente,
      'moneda', 'PEN',
      'cantidad', 1,
      'precio_unitario', 25800.00,
      'subtotal', 25800.00,
      'igv', 4644.00,
      'total', 30444.00,
      'mensaje', 'Cotización oficial enviada desde Gerencia. Revisa y confirma para continuar.',
      'estado', 'ENVIADA_AL_CLIENTE',
      'archivos', v_archivo
    ),
    v_archivo, v_gerente, now() - interval '1 day'
  )
  on conflict (id) do update set
    titulo = excluded.titulo,
    anulado_en = null,
    motivo_anulacion = null;

  insert into public.solicitud_archivos (
    id, solicitud_id, nombre, ruta_storage, bucket, tipo_mime, tamano, uploaded_by
  ) values (
    'c1000000-0000-4000-8000-000000000001',
    'b1000000-0000-4000-8000-000000000003',
    'propuesta-cotizacion-demo.pdf',
    v_archivo -> 0 ->> 'ruta_storage',
    'entregables',
    'application/pdf',
    262144,
    v_gerente
  )
  on conflict (solicitud_id, bucket, ruta_storage) do update set
    nombre = excluded.nombre,
    tipo_mime = excluded.tipo_mime,
    tamano = excluded.tamano,
    uploaded_by = excluded.uploaded_by,
    created_at = now();

  update public.solicitudes_servicio
  set publicacion_id = v_publicacion
  where id = 'b1000000-0000-4000-8000-000000000003';
end $$;

create table if not exists public.cliente_eventos (
  id uuid primary key default gen_random_uuid(),
  cliente_id uuid not null references public.clients(id) on delete cascade,
  usuario_id uuid references auth.users(id) on delete set null,
  evento text not null,
  entidad text not null,
  entidad_id text not null,
  detalle jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists idx_cliente_eventos_cliente
  on public.cliente_eventos (cliente_id, created_at desc);

alter table public.cliente_eventos enable row level security;

drop policy if exists cliente_eventos_select_propio on public.cliente_eventos;
create policy cliente_eventos_select_propio on public.cliente_eventos
  for select to authenticated
  using (
    public.es_gerente()
    or exists (
      select 1 from public.clients c
      where c.id = cliente_id and c.auth_user_id = auth.uid()
    )
  );

grant select on public.cliente_eventos to authenticated;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'solicitud_archivos_bucket_check') then
    alter table public.solicitud_archivos
      add constraint solicitud_archivos_bucket_check check (bucket = 'entregables');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'solicitud_archivos_tamano_check') then
    alter table public.solicitud_archivos
      add constraint solicitud_archivos_tamano_check
      check (tamano is null or (tamano > 0 and tamano <= 52428800));
  end if;
end $$;

create or replace function public.notificar_usuario_app(
  p_usuario_id uuid,
  p_evento text,
  p_titulo text,
  p_mensaje text,
  p_entidad text,
  p_entidad_id text
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_usuario_id is null then
    return 0;
  end if;
  if not public.prefiere_notificacion_app(p_usuario_id, p_evento) then
    return 0;
  end if;

  insert into public.notificaciones
    (usuario_id, tipo, evento, titulo, mensaje, entidad, entidad_id, por_correo, created_by)
  values
    (p_usuario_id, p_evento, p_evento, p_titulo, p_mensaje, p_entidad, p_entidad_id,
     public.prefiere_notificacion_correo(p_usuario_id, p_evento), auth.uid());

  return 1;
end
$$;

create or replace function public.registrar_evento_cliente(
  p_cliente_id uuid,
  p_evento text,
  p_entidad text,
  p_entidad_id text,
  p_detalle jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_cliente_id is null then
    return;
  end if;

  insert into public.cliente_eventos
    (cliente_id, usuario_id, evento, entidad, entidad_id, detalle)
  values
    (p_cliente_id, auth.uid(), p_evento, p_entidad, p_entidad_id, coalesce(p_detalle, '{}'::jsonb));
end
$$;

create or replace function public._aplicar_respuesta_cliente_solicitud(
  p_solicitud_id uuid,
  p_cliente_id uuid,
  p_acepta boolean,
  p_motivo text,
  p_actor uuid,
  p_simulado boolean default false
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud public.solicitudes_servicio%rowtype;
  v_usuario_cliente uuid;
  v_evento text;
  v_titulo text;
begin
  if p_acepta is null then
    raise exception 'Debes aceptar o rechazar la cotización.';
  end if;
  if not p_acepta and (p_motivo is null or char_length(trim(p_motivo)) < 5) then
    raise exception 'Indica el motivo del rechazo.';
  end if;

  select * into v_solicitud
  from public.solicitudes_servicio
  where id = p_solicitud_id and cliente_id = p_cliente_id
  for update;

  if not found then
    raise exception 'Solicitud no encontrada para este cliente.';
  end if;
  if v_solicitud.estado <> 'PUBLICADA' then
    raise exception 'La cotización no está pendiente de respuesta del cliente.';
  end if;

  update public.solicitudes_servicio
  set estado = case when p_acepta then 'ACEPTADA' else 'RECHAZADA' end,
      cliente_acepta = p_acepta,
      cliente_respuesta_en = now(),
      motivo_rechazo = case when p_acepta then null else trim(p_motivo) end,
      updated_at = now()
  where id = p_solicitud_id;

  if v_solicitud.cotizacion_id is not null then
    update public.quotations
    set estado_comercial = case when p_acepta then 'ACEPTADA_CLIENTE' else 'RECHAZADA_CLIENTE' end,
        status = case when p_acepta then 'pendiente_contrato' else 'rechazada' end,
        updated_at = now()
    where id = v_solicitud.cotizacion_id;
  end if;

  if v_solicitud.publicacion_id is not null then
    update public.publicaciones
    set cliente_estado = case when p_acepta then 'CONFORME' else 'OBSERVADO' end,
        cliente_comentario = nullif(trim(coalesce(p_motivo, '')), ''),
        cliente_respondido_en = now()
    where id = v_solicitud.publicacion_id;
  end if;

  v_evento := case when p_acepta then 'COTIZACION_ACEPTADA_CLIENTE' else 'COTIZACION_RECHAZADA_CLIENTE' end;
  v_titulo := case when p_acepta then 'Cotización aceptada' else 'Cotización rechazada' end;

  select auth_user_id into v_usuario_cliente
  from public.clients
  where id = p_cliente_id;

  perform public.notificar_usuario_app(
    v_usuario_cliente,
    v_evento,
    v_titulo,
    case when p_acepta
      then 'Gerencia continuará con la aprobación comercial.'
      else coalesce(trim(p_motivo), 'El cliente rechazó la cotización.')
    end,
    'solicitud_servicio',
    p_solicitud_id::text
  );

  perform public.notificar_evento(
    'SOLICITUD_CLIENTE_RESPONDIDA',
    'solicitud_servicio',
    p_solicitud_id::text,
    v_titulo,
    left(trim(coalesce(v_solicitud.titulo, 'Solicitud de servicio')), 120),
    array['GER'],
    null
  );

  perform public.registrar_evento_cliente(
    p_cliente_id,
    v_evento,
    'solicitud_servicio',
    p_solicitud_id::text,
    jsonb_build_object(
      'acepta', p_acepta,
      'motivo', nullif(trim(coalesce(p_motivo, '')), ''),
      'simulado', p_simulado,
      'actor', p_actor
    )
  );

  return p_acepta;
end
$$;

create or replace function public.cliente_responder_solicitud(
  p_solicitud_id uuid,
  p_acepta boolean,
  p_cliente_id uuid default null,
  p_motivo text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cliente_id uuid;
begin
  select c.id into v_cliente_id
  from public.clients c
  where c.auth_user_id = auth.uid()
    and (p_cliente_id is null or c.id = p_cliente_id)
  limit 1;

  if v_cliente_id is null then
    raise exception 'No autorizado: el usuario no está vinculado a un cliente.';
  end if;

  return public._aplicar_respuesta_cliente_solicitud(
    p_solicitud_id, v_cliente_id, p_acepta, p_motivo, auth.uid(), false
  );
end
$$;

create or replace function public.gerente_simular_respuesta_cliente(
  p_solicitud_id uuid,
  p_cliente_id uuid,
  p_acepta boolean,
  p_motivo text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.es_gerente() then
    raise exception 'Solo Gerencia puede simular la respuesta del cliente.';
  end if;
  if p_cliente_id is null or not exists (select 1 from public.clients where id = p_cliente_id) then
    raise exception 'Cliente no válido para la simulación.';
  end if;

  return public._aplicar_respuesta_cliente_solicitud(
    p_solicitud_id, p_cliente_id, p_acepta, p_motivo, auth.uid(), true
  );
end
$$;

create or replace function public.cliente_solicitar_servicio(
  p_titulo text,
  p_descripcion text,
  p_tipo text,
  p_unidad text,
  p_cantidad numeric,
  p_ubicacion text default null,
  p_fecha_deseada date default null,
  p_cliente_id uuid default null,
  p_solicitud_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cliente_id uuid;
  v_owner uuid;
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

  if p_solicitud_id is not null then
    select cliente_id into v_owner
    from public.solicitudes_servicio
    where id = p_solicitud_id;

    if found then
      if v_owner is distinct from v_cliente_id then
        raise exception 'La solicitud ya existe para otro cliente.';
      end if;
      return p_solicitud_id;
    end if;
  end if;

  insert into public.solicitudes_servicio (
    id, cliente_id, titulo, descripcion, tipo, unidad, cantidad,
    ubicacion, fecha_deseada, origen, creado_por
  ) values (
    coalesce(p_solicitud_id, gen_random_uuid()),
    v_cliente_id, trim(p_titulo), trim(p_descripcion), p_tipo, p_unidad, p_cantidad,
    nullif(trim(coalesce(p_ubicacion, '')), ''), p_fecha_deseada, 'CLIENTE', auth.uid()
  )
  returning id into v_id;

  perform public.notificar_evento(
    'SOLICITUD_CLIENTE_CREADA',
    'solicitud_servicio',
    v_id::text,
    'Nueva solicitud de servicio',
    left(trim(p_titulo), 120),
    array['GER', 'ING'],
    null
  );

  perform public.registrar_evento_cliente(
    v_cliente_id,
    'SOLICITUD_CREADA',
    'solicitud_servicio',
    v_id::text,
    jsonb_build_object('titulo', trim(p_titulo), 'tipo', p_tipo)
  );

  return v_id;
end
$$;

drop function if exists public.cliente_solicitar_servicio(text, text, text, text, numeric, text, date, uuid);

create or replace function public.proteger_publicacion_snapshot()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' then
    if new.snapshot_json is distinct from old.snapshot_json
       or new.archivos_json is distinct from old.archivos_json
       or new.cliente_id is distinct from old.cliente_id
       or new.entidad is distinct from old.entidad
       or new.entidad_id is distinct from old.entidad_id
       or new.version is distinct from old.version
       or new.publicado_por is distinct from old.publicado_por
       or new.publicado_en is distinct from old.publicado_en then
      raise exception 'El snapshot de la publicación es inmutable.';
    end if;
  end if;
  return new;
end
$$;

drop trigger if exists trg_proteger_publicacion_snapshot on public.publicaciones;
create trigger trg_proteger_publicacion_snapshot
before update on public.publicaciones
for each row execute function public.proteger_publicacion_snapshot();

create or replace function public.notificar_publicacion_cotizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_usuario_cliente uuid;
  v_titulo text;
  v_total text;
begin
  if new.entidad <> 'cotizacion' or new.cliente_id is null or new.anulado_en is not null then
    return new;
  end if;

  select auth_user_id into v_usuario_cliente
  from public.clients
  where id = new.cliente_id;

  v_titulo := coalesce(nullif(new.snapshot_json ->> 'titulo', ''), 'Cotización publicada');
  v_total := coalesce(new.snapshot_json ->> 'total', '0');

  perform public.notificar_usuario_app(
    v_usuario_cliente,
    'COTIZACION_PUBLICADA',
    'Nueva cotización disponible',
    format('%s. Total publicado: %s. Revisa los archivos y responde desde tu app.', v_titulo, v_total),
    'publicacion',
    new.id::text
  );

  perform public.registrar_evento_cliente(
    new.cliente_id,
    'COTIZACION_PUBLICADA',
    'publicacion',
    new.id::text,
    jsonb_build_object('titulo', v_titulo, 'total', v_total)
  );

  return new;
end
$$;

drop trigger if exists trg_notificar_publicacion_cotizacion on public.publicaciones;
create trigger trg_notificar_publicacion_cotizacion
after insert on public.publicaciones
for each row execute function public.notificar_publicacion_cotizacion();

create or replace function public.sincronizar_solicitud_contrato()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_solicitud_id uuid;
  v_cliente_id uuid;
  v_usuario_cliente uuid;
begin
  if new.status <> 'aprobada' or new.contract_id is null then
    return new;
  end if;
  if old.contract_id is not distinct from new.contract_id then
    return new;
  end if;

  update public.solicitudes_servicio
  set contrato_id = new.contract_id,
      updated_at = now()
  where cotizacion_id = new.id
    and contrato_id is null
  returning id, cliente_id into v_solicitud_id, v_cliente_id;

  if v_solicitud_id is null then
    return new;
  end if;

  select auth_user_id into v_usuario_cliente
  from public.clients
  where id = v_cliente_id;

  perform public.notificar_usuario_app(
    v_usuario_cliente,
    'CONTRATO_GENERADO',
    'Contrato generado',
    'Tu cotización aceptada ya tiene contrato y el proyecto está listo para ejecutarse.',
    'solicitud_servicio',
    v_solicitud_id::text
  );

  perform public.registrar_evento_cliente(
    v_cliente_id,
    'CONTRATO_GENERADO',
    'solicitud_servicio',
    v_solicitud_id::text,
    jsonb_build_object('contrato_id', new.contract_id, 'cotizacion_id', new.id)
  );

  return new;
end
$$;

drop trigger if exists trg_sincronizar_solicitud_contrato on public.quotations;
create trigger trg_sincronizar_solicitud_contrato
after update of status, contract_id on public.quotations
for each row execute function public.sincronizar_solicitud_contrato();

grant execute on function public.notificar_usuario_app(uuid, text, text, text, text, text) to authenticated;
grant execute on function public.registrar_evento_cliente(uuid, text, text, text, jsonb) to authenticated;
grant execute on function public.cliente_solicitar_servicio(text, text, text, text, numeric, text, date, uuid, uuid) to authenticated;
grant execute on function public.cliente_responder_solicitud(uuid, boolean, uuid, text) to authenticated;
grant execute on function public.gerente_simular_respuesta_cliente(uuid, uuid, boolean, text) to authenticated;

do $$
declare
  v_item jsonb;
  v_proyecto_id bigint;
  v_cliente_id uuid;
  v_fecha_inicio date;
  v_fecha_fin date;
  v_residente uuid;
  v_presupuesto_id uuid;
  v_partida_id uuid;
  v_valorizacion_id bigint;
  v_total numeric(14,2);
  v_costo_directo numeric(14,2);
  v_gastos_generales numeric(14,2);
  v_utilidad numeric(14,2);
  v_subtotal numeric(14,2);
  v_igv numeric(14,2);
  v_monto_valorizado numeric(14,2);
  v_proveedor_id uuid;
begin
  perform set_config('aicbim.aprobacion_sync', 'on', true);

  insert into public.proveedores (
    id, ruc, razon_social, nombre_comercial, tipo, activo
  )
  values (
    'a9000000-0000-4000-8000-000000000001',
    '20999999999',
    'Proveedor DEMO · Flujo Finanzas',
    'DEMO FINANZAS',
    'SERVICIOS',
    true
  )
  on conflict (ruc) where ruc is not null and deleted_at is null do update
  set razon_social = excluded.razon_social,
      nombre_comercial = excluded.nombre_comercial,
      tipo = excluded.tipo,
      activo = true,
      deleted_at = null
  returning id into v_proveedor_id;

  if v_proveedor_id is null then
    select id into v_proveedor_id
    from public.proveedores
    where ruc = '20999999999' and deleted_at is null
    limit 1;
  end if;

  select id into v_residente
  from public.staff_profiles
  where upper(coalesce(role, '')) in ('RES', 'RESIDENTE')
     or lower(coalesce(role, '')) in ('residente', 'res')
  order by full_name
  limit 1;

  for v_item in
    select * from (values
      ('{"code":"OBR-DEMO-001","title":"Residencial Las Palmeras · Obra demo 01","offset":-12,"plazo":120,"monto":1850000,"estado":"EN_EJECUCION"}'::jsonb),
      ('{"code":"OBR-DEMO-002","title":"Edificio Aurora · Obra demo 02","offset":-5,"plazo":90,"monto":960000,"estado":"EN_EJECUCION"}'::jsonb),
      ('{"code":"OBR-DEMO-003","title":"Nave Industrial Sur · Obra demo 03","offset":20,"plazo":150,"monto":2450000,"estado":"PLANIFICADO"}'::jsonb),
      ('{"code":"OBR-DEMO-004","title":"Remodelación Oficina Central · Obra demo 04","offset":8,"plazo":60,"monto":430000,"estado":"PLANIFICADO"}'::jsonb),
      ('{"code":"OBR-DEMO-005","title":"Puente Peatonal Este · Obra demo 05","offset":-40,"plazo":180,"monto":3120000,"estado":"PAUSADO"}'::jsonb)
    ) as demo(item)
  loop
    v_fecha_inicio := current_date + (v_item ->> 'offset')::integer;
    v_fecha_fin := v_fecha_inicio + (v_item ->> 'plazo')::integer;

    insert into public.projects (
      project_code, title, discipline, status, progress,
      user_id, client_id, service_line, linea_negocio, tipo,
      contract_id, contract_number, estado,
      fecha_inicio, fecha_fin, plazo_dias, monto_contrato,
      residente_id, supervisor_externo, fecha_entrega_terreno
    )
    select
      v_item ->> 'code',
      v_item ->> 'title',
      'Obras Civiles',
      'En progreso',
      case v_item ->> 'estado'
        when 'CERRADO' then 1
        when 'EN_EJECUCION' then 0.35
        when 'PAUSADO' then 0.20
        else 0.05
      end,
      (select auth_user_id from public.clients order by created_at limit 1),
      (select id from public.clients order by created_at limit 1),
      'obra',
      'OBRA',
      'OBRA',
      null,
      null,
      v_item ->> 'estado',
      v_fecha_inicio,
      v_fecha_fin,
      (v_item ->> 'plazo')::integer,
      (v_item ->> 'monto')::numeric,
      v_residente,
      'Supervisor externo demo',
      v_fecha_inicio
    where not exists (
      select 1
      from public.projects p
      where p.project_code = v_item ->> 'code'
    )
    returning id into v_proyecto_id;

    if v_proyecto_id is null then
      select id into v_proyecto_id
      from public.projects
      where project_code = v_item ->> 'code'
      limit 1;
    end if;

    insert into public.obras (
      id, proyecto_id, codigo, nombre, residente_id, supervisor_externo,
      plazo_dias, fecha_inicio, fecha_fin, fecha_entrega_terreno,
      monto_contrato, estado, created_by
    )
    values (
      v_proyecto_id,
      v_proyecto_id,
      v_item ->> 'code',
      v_item ->> 'title',
      v_residente,
      'Supervisor externo demo',
      (v_item ->> 'plazo')::integer,
      v_fecha_inicio,
      v_fecha_fin,
      v_fecha_inicio,
      (v_item ->> 'monto')::numeric,
      v_item ->> 'estado',
      null
    )
    on conflict (proyecto_id) do update
    set codigo = excluded.codigo,
        nombre = excluded.nombre,
        residente_id = excluded.residente_id,
        supervisor_externo = excluded.supervisor_externo,
        plazo_dias = excluded.plazo_dias,
        fecha_inicio = excluded.fecha_inicio,
        fecha_fin = excluded.fecha_fin,
        fecha_entrega_terreno = excluded.fecha_entrega_terreno,
        monto_contrato = excluded.monto_contrato,
        estado = excluded.estado,
        updated_at = now();

    insert into public.centros_costo (tipo, ref_id, nombre)
    values ('OBRA', v_proyecto_id::text, v_item ->> 'title')
    on conflict (tipo, ref_id) do nothing;

    update public.projects
    set centro_costo_id = v_proyecto_id
    where id = v_proyecto_id
      and centro_costo_id is null;

    v_total := (v_item ->> 'monto')::numeric(14,2);
    v_costo_directo := round(v_total / 1.38, 2);
    v_gastos_generales := round(v_costo_directo * 0.10, 2);
    v_utilidad := round(v_costo_directo * 0.10, 2);
    v_subtotal := v_costo_directo + v_gastos_generales + v_utilidad;
    v_igv := round(v_subtotal * 0.18, 2);
    v_total := v_subtotal + v_igv;
    v_monto_valorizado := round(v_total * 0.20, 2);

    insert into public.presupuestos (
      id, obra_id, tipo, revision, estado, moneda, origen,
      gastos_generales_pct, utilidad_pct, igv_pct,
      costo_directo, gastos_generales, utilidad, subtotal, igv, total,
      aprobado_en, publicado_en
    )
    values (
      gen_random_uuid(), v_proyecto_id, 'CONTRACTUAL', 1, 'PUBLICADO', 'PEN', 'MANUAL',
      10, 10, 18,
      v_costo_directo, v_gastos_generales, v_utilidad, v_subtotal, v_igv, v_total,
      now(), now()
    )
    on conflict (obra_id, tipo, revision) do update
    set estado = excluded.estado,
        costo_directo = excluded.costo_directo,
        gastos_generales = excluded.gastos_generales,
        utilidad = excluded.utilidad,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        publicado_en = excluded.publicado_en
    returning id into v_presupuesto_id;

    insert into public.presupuesto_partidas (
      id, presupuesto_id, codigo, descripcion, unidad, metrado,
      precio_unitario, parcial, es_titulo, nivel, orden, centro_costo_id
    )
    values (
      gen_random_uuid(), v_presupuesto_id, '01', 'Partida única · demo', 'glb', 1,
      v_costo_directo, v_costo_directo, false, 1, 1, v_proyecto_id
    )
    on conflict (presupuesto_id, codigo) do update
    set descripcion = excluded.descripcion,
        unidad = excluded.unidad,
        metrado = excluded.metrado,
        precio_unitario = excluded.precio_unitario,
        parcial = excluded.parcial,
        centro_costo_id = excluded.centro_costo_id
    returning id into v_partida_id;

    insert into public.valorizaciones (
      obra_id, numero, periodo_inicio, periodo_fin, fecha, estado, moneda,
      metrado_valorizado, acumulado_actual, avance_pct, retencion_pct,
      subtotal, igv_pct, igv, total, cliente_estado, aprobado_en, publicado_en
    )
    values (
      v_proyecto_id, 1,
      date_trunc('month', current_date)::date,
      (date_trunc('month', current_date) + interval '1 month - 1 day')::date,
      current_date, 'APROBADO', 'PEN',
      1, v_monto_valorizado, 20, 5,
      v_monto_valorizado, 18, round(v_monto_valorizado * 0.18, 2),
      v_monto_valorizado + round(v_monto_valorizado * 0.18, 2),
      'CONFORME', now(), now()
    )
    on conflict (obra_id, numero) do update
    set estado = excluded.estado,
        fecha = excluded.fecha,
        metrado_valorizado = excluded.metrado_valorizado,
        acumulado_actual = excluded.acumulado_actual,
        avance_pct = excluded.avance_pct,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        cliente_estado = excluded.cliente_estado,
        publicado_en = excluded.publicado_en
    returning id into v_valorizacion_id;

    insert into public.valorizacion_partidas (
      id, valorizacion_id, partida_id, metrado_periodo, metrado_acumulado,
      precio_unitario, monto_periodo, monto_acumulado, avance_pct, centro_costo_id
    )
    values (
      gen_random_uuid(), v_valorizacion_id, v_partida_id, 0.20, 0.20,
      v_costo_directo, v_monto_valorizado, v_monto_valorizado, 20, v_proyecto_id
    )
    on conflict (valorizacion_id, partida_id) do update
    set metrado_periodo = excluded.metrado_periodo,
        metrado_acumulado = excluded.metrado_acumulado,
        precio_unitario = excluded.precio_unitario,
        monto_periodo = excluded.monto_periodo,
        monto_acumulado = excluded.monto_acumulado,
        avance_pct = excluded.avance_pct,
        centro_costo_id = excluded.centro_costo_id;

    update public.valorizaciones
    set facturada = true, facturada_en = now()
    where id = v_valorizacion_id
      and not coalesce(facturada, false);

    insert into public.comprobantes (
      tipo, origen, origen_id, cliente_id, obra_id, valorizacion_id,
      serie, numero, correlativo, fecha_emision, fecha_vencimiento, moneda,
      subtotal, igv, total, detraccion_codigo, detraccion_pct, detraccion_monto,
      retencion_pct, retencion_monto, neto_pagar, estado,
      proveedor_fe, emitido_en, aprobado_ger_en, origen_aprobado_en,
      conformidad_cliente, observacion
    )
    select
      'FACTURA', 'VALORIZACION', v_valorizacion_id::text, p.client_id,
      v_proyecto_id, v_valorizacion_id,
      coalesce((select serie_factura from public.configuracion_facturacion where id = 1), 'F001'),
      'DEMO-' || (v_item ->> 'code'), 1,
      current_date, current_date + 30, 'PEN',
      v_monto_valorizado, round(v_monto_valorizado * 0.18, 2), v_total,
      'CONSTRUCCION', 0.0400, round(v_monto_valorizado * 0.04, 2),
      0, 0, greatest(v_total - round(v_monto_valorizado * 0.04, 2), 0),
      'EMITIDA', 'DEMO-FE', now(), now(), now(), true,
      'Comprobante demo de la valorización N° 1 de ' || (v_item ->> 'code')
    from public.projects p
    where p.id = v_proyecto_id
      and p.client_id is not null
      and not exists (
        select 1 from public.comprobantes c
        where c.valorizacion_id = v_valorizacion_id
          and c.deleted_at is null
      );

    insert into public.comprobante_items (
      comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario
    )
    select c.id, 1, 'Valorización N° 1 · demo', 'GLB', 1, c.subtotal
    from public.comprobantes c
    where c.valorizacion_id = v_valorizacion_id
      and c.deleted_at is null
      and not exists (
        select 1 from public.comprobante_items ci where ci.comprobante_id = c.id
      );

    insert into public.cobros_comprobante (
      comprobante_id, fecha, monto, medio_pago, referencia, observacion
    )
    select
      c.id,
      current_date,
      case
        when c.numero in ('DEMO-OBR-DEMO-001', 'DEMO-OBR-DEMO-003') then c.neto_pagar
        else round(c.neto_pagar * 0.60, 2)
      end,
      'TRANSFERENCIA',
      'DEMO-COBRO-' || (v_item ->> 'code'),
      'Cobro demo · flujo GER → emisión → cobranza'
    from public.comprobantes c
    where c.valorizacion_id = v_valorizacion_id
      and c.deleted_at is null
      and not exists (
        select 1 from public.cobros_comprobante cob
        where cob.comprobante_id = c.id
          and cob.referencia = 'DEMO-COBRO-' || (v_item ->> 'code')
          and cob.deleted_at is null
      );

    insert into public.cuentas_por_pagar (
      proveedor_id, obra_id, origen, origen_id, fecha_emision, fecha_vencimiento,
      moneda, subtotal, igv, total, detraccion, neto_pagar, estado, observacion
    )
    values (
      v_proveedor_id,
      v_proyecto_id,
      'DEMO_FINANZAS',
      (v_item ->> 'code') || ':CXP',
      current_date,
      current_date + 15,
      'PEN',
      round(v_monto_valorizado * 0.30, 2),
      round(v_monto_valorizado * 0.30 * 0.18, 2),
      round(v_monto_valorizado * 0.30 * 1.18, 2),
      0,
      round(v_monto_valorizado * 0.30 * 1.18, 2),
      case when (v_item ->> 'code') in ('OBR-DEMO-001', 'OBR-DEMO-003') then 'PAGADA' else 'PENDIENTE' end,
      'Cuenta demo · flujo GER → emisión → pago'
    )
    on conflict (origen, origen_id) do update
    set proveedor_id = excluded.proveedor_id,
        obra_id = excluded.obra_id,
        fecha_emision = excluded.fecha_emision,
        fecha_vencimiento = excluded.fecha_vencimiento,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        detraccion = excluded.detraccion,
        neto_pagar = excluded.neto_pagar,
        estado = excluded.estado,
        observacion = excluded.observacion,
        deleted_at = null,
        updated_at = now();

    insert into public.pagos_cuenta_pagar (
      cuenta_por_pagar_id, fecha_pago, monto, medio_pago, referencia, estado, observacion
    )
    select
      cp.id,
      current_date,
      cp.neto_pagar,
      'TRANSFERENCIA',
      'DEMO-PAGO-' || (v_item ->> 'code'),
      'PAGADO',
      'Pago demo · flujo GER → emisión → pago'
    from public.cuentas_por_pagar cp
    where cp.origen = 'DEMO_FINANZAS'
      and cp.origen_id = (v_item ->> 'code') || ':CXP'
      and cp.estado = 'PAGADA'
      and cp.deleted_at is null
      and not exists (
        select 1 from public.pagos_cuenta_pagar pg
        where pg.cuenta_por_pagar_id = cp.id
          and pg.referencia = 'DEMO-PAGO-' || (v_item ->> 'code')
          and pg.deleted_at is null
      );

    insert into public.costos_obra (
      id, obra_id, centro_costo_id, origen, origen_id, fecha,
      categoria, descripcion, monto, moneda
    )
    values
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MATERIAL', current_date,
        'MATERIAL', 'Costo demo · materiales', round(v_monto_valorizado * 0.40, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MANO_OBRA', current_date,
        'MANO_OBRA', 'Costo demo · mano de obra', round(v_monto_valorizado * 0.20, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MAQUINARIA', current_date,
        'MAQUINARIA', 'Costo demo · maquinaria', round(v_monto_valorizado * 0.08, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':SUBCONTRATOS', current_date,
        'SUBCONTRATOS', 'Costo demo · subcontratos', round(v_monto_valorizado * 0.06, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':GG', current_date,
        'GASTOS_GENERALES', 'Costo demo · gastos generales', round(v_monto_valorizado * 0.06, 2), 'PEN'
      )
    on conflict (origen, origen_id) do update
    set obra_id = excluded.obra_id,
        centro_costo_id = excluded.centro_costo_id,
        fecha = excluded.fecha,
        categoria = excluded.categoria,
        descripcion = excluded.descripcion,
        monto = excluded.monto,
        moneda = excluded.moneda,
        deleted_at = null;
  end loop;

  select p.id, p.client_id into v_proyecto_id, v_cliente_id
  from public.projects p
  where p.project_code = 'OBR-DEMO-001' and p.service_line = 'obra'
  limit 1;

  if v_proyecto_id is not null then
    update public.aprobaciones a
    set obra_id = v_proyecto_id,
        titulo = case a.id::text
          when 'a1000000-0000-4000-8000-000000000001' then 'Cronograma · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000002' then 'Presupuesto · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000003' then 'Informe de avance · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000004' then 'Modelo BIM RVT LOD 300 · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000005' then 'Valorización · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000006' then 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000007' then 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras'
        end
    where a.id::text like 'a1000000-%';

    if exists (
      select 1 from pg_trigger
      where tgrelid = 'public.publicaciones'::regclass
        and tgname = 'trg_proteger_publicacion_snapshot'
        and not tgisinternal
    ) then
      alter table public.publicaciones disable trigger trg_proteger_publicacion_snapshot;
    end if;

    update public.publicaciones pu
    set cliente_id = v_cliente_id,
        obra_id = v_proyecto_id,
        titulo = a.titulo,
        snapshot_json = jsonb_set(
          jsonb_set(coalesce(pu.snapshot_json, '{}'::jsonb), '{proyecto_id}', to_jsonb(v_proyecto_id), true),
          '{cliente_id}', to_jsonb(v_cliente_id), true
        ),
        archivos_json = case
          when pu.entidad = 'avance' then jsonb_build_array(jsonb_build_object(
            'nombre', 'modelo-bim-demo.rvt',
            'ruta_storage', v_proyecto_id::text || '/demo/modelo-bim-demo.rvt',
            'bucket', 'entregables',
            'tipo_mime', 'application/octet-stream',
            'tamano', 1048576
          ))
          when pu.entidad = 'entregable' then jsonb_build_array(jsonb_build_object(
            'nombre', 'modelo-bim-demo.ifc',
            'ruta_storage', v_proyecto_id::text || '/demo/modelo-bim-demo.ifc',
            'bucket', 'entregables',
            'tipo_mime', 'application/octet-stream',
            'tamano', 2097152
          ))
          else pu.archivos_json
        end
    from public.aprobaciones a
    where pu.aprobacion_id = a.id
      and a.id::text like 'a1000000-%'
      and (pu.obra_id is distinct from v_proyecto_id
        or pu.cliente_id is distinct from v_cliente_id
        or pu.titulo is distinct from a.titulo);

    if exists (
      select 1 from pg_trigger
      where tgrelid = 'public.publicaciones'::regclass
        and tgname = 'trg_proteger_publicacion_snapshot'
        and not tgisinternal
    ) then
      alter table public.publicaciones enable trigger trg_proteger_publicacion_snapshot;
    end if;
  end if;

  perform set_config('aicbim.aprobacion_sync', 'off', true);
end $$;

insert into public.maquinaria (
  id, codigo, codigo_interno, nombre, tipo, clase, marca, modelo, anio,
  serie_chasis, placa, costo_hora, estado, activo, propiedad,
  valor_adquisicion, vida_util, tipo_medidor, lectura_actual,
  ubicacion_actual, obra_actual_id,
  tarifa_interna_hora, tarifa_comercial_hora, tarifa_comercial_dia,
  costo_operador_hora, costo_combustible_hora, costo_mantenimiento_hora,
  costo_depreciacion_hora
)
values
  (
    'd1000000-0000-4000-8000-000000000001',
    'MAQ-DEMO-001', 'MAQ-DEMO-001', 'Excavadora hidráulica 30 t',
    'EXCAVADORA', 'Pesada', 'Caterpillar', '320D2', 2021,
    'CAT320D2-DEMO001', 'A1-001', 380,
    'ASIGNADO', true, 'PROPIO',
    980000, 10, 'HOROMETRO', 3420,
    'Obra demo 01', (select id from public.obras where codigo = 'OBR-DEMO-001' limit 1),
    380, 520, 4160,
    65, 95, 28, 82
  ),
  (
    'd1000000-0000-4000-8000-000000000002',
    'MAQ-DEMO-002', 'MAQ-DEMO-002', 'Cargador frontal 3 yd3',
    'CARGADOR_FRONTAL', 'Pesada', 'Komatsu', 'WA320', 2020,
    'KOMWA320-DEMO002', 'A1-002', 320,
    'ASIGNADO', true, 'PROPIO',
    760000, 10, 'HOROMETRO', 5110,
    'Obra demo 02', (select id from public.obras where codigo = 'OBR-DEMO-002' limit 1),
    320, 450, 3600,
    58, 84, 24, 64
  ),
  (
    'd1000000-0000-4000-8000-000000000003',
    'MAQ-DEMO-003', 'MAQ-DEMO-003', 'Rodillo compactador 12 t',
    'RODILLO_COMPACTADOR', 'Pesada', 'Volvo', 'SD125', 2022,
    'VOLSD125-DEMO003', 'A1-003', 210,
    'ASIGNADO', true, 'ALQUILADO_DE_TERCERO',
    540000, 8, 'HOROMETRO', 1980,
    'Obra demo 03', (select id from public.obras where codigo = 'OBR-DEMO-003' limit 1),
    210, 310, 2480,
    42, 56, 19, 0
  ),
  (
    'd1000000-0000-4000-8000-000000000004',
    'MAQ-DEMO-004', 'MAQ-DEMO-004', 'Grua torre 8 t',
    'GRUA', 'Izamiento', 'Liebherr', 'EC-B 8', 2019,
    'LIEBECB8-DEMO004', null, 460,
    'DISPONIBLE', true, 'PROPIO',
    1450000, 15, 'HOROMETRO', 7240,
    'Almacén central', null,
    460, 640, 5120,
    85, 0, 38, 96
  ),
  (
    'd1000000-0000-4000-8000-000000000005',
    'MAQ-DEMO-005', 'MAQ-DEMO-005', 'Camión volquete 6x4',
    'VOLQUETE', 'Transporte', 'Mercedes Benz', 'Actros 3341', 2020,
    'MBACTROS-DEMO005', 'A1-005', 240,
    'EN_MANTENIMIENTO', true, 'PROPIO',
    690000, 9, 'KILOMETRAJE', 86200,
    'Taller de mantenimiento', null,
    240, 340, 2720,
    48, 78, 31, 55
  )
on conflict (codigo) do update
set codigo_interno = excluded.codigo_interno,
    nombre = excluded.nombre,
    tipo = excluded.tipo,
    clase = excluded.clase,
    marca = excluded.marca,
    modelo = excluded.modelo,
    anio = excluded.anio,
    serie_chasis = excluded.serie_chasis,
    placa = excluded.placa,
    costo_hora = excluded.costo_hora,
    estado = excluded.estado,
    activo = excluded.activo,
    propiedad = excluded.propiedad,
    valor_adquisicion = excluded.valor_adquisicion,
    vida_util = excluded.vida_util,
    tipo_medidor = excluded.tipo_medidor,
    lectura_actual = excluded.lectura_actual,
    ubicacion_actual = excluded.ubicacion_actual,
    obra_actual_id = excluded.obra_actual_id,
    tarifa_interna_hora = excluded.tarifa_interna_hora,
    tarifa_comercial_hora = excluded.tarifa_comercial_hora,
    tarifa_comercial_dia = excluded.tarifa_comercial_dia,
    costo_operador_hora = excluded.costo_operador_hora,
    costo_combustible_hora = excluded.costo_combustible_hora,
    costo_mantenimiento_hora = excluded.costo_mantenimiento_hora,
    costo_depreciacion_hora = excluded.costo_depreciacion_hora;

do $$
declare
  v_cliente uuid;
  v_gerente uuid;
  v_solicitud_alquiler uuid := 'b1000000-0000-4000-8000-000000000004';
  v_cotizacion_alquiler uuid := 'b2000000-0000-4000-8000-000000000003';
  v_contrato_alquiler uuid := 'e1000000-0000-4000-8000-000000000001';
  v_equipo record;
  v_asignacion_id uuid;
  v_costo_hora numeric(14,4);
  v_tarifa_hora numeric(14,4);
  v_parte_id uuid;
  v_asignable boolean;
begin
  perform set_config('aicbim.parte_sync', 'on', true);

  select id into v_cliente
  from public.clients
  order by created_at
  limit 1;

  if v_cliente is null then
    raise exception 'No hay clientes para las asignaciones de maquinaria demo.';
  end if;

  select id into v_gerente
  from public.staff_profiles
  where role in ('GER', 'gerencia', 'admin')
  order by case when role = 'GER' then 1 else 2 end, full_name
  limit 1;

  insert into public.solicitudes_servicio (
    id, cliente_id, titulo, descripcion, tipo, unidad, cantidad,
    estado, moneda, precio_ingeniero, precio_aprobado, origen, creado_por
  )
  values (
    v_solicitud_alquiler, v_cliente, 'Alquiler de maquinaria para obra demo',
    'Alquiler mensual de maquinaria para ejecución de obras demostrativas.',
    'ALQUILER', 'hora', 2160, 'ACEPTADA', 'PEN', 120.00, 120.00, 'INTERNO', v_gerente
  )
  on conflict (id) do update
  set cliente_id = excluded.cliente_id,
      titulo = excluded.titulo,
      descripcion = excluded.descripcion,
      estado = excluded.estado,
      precio_aprobado = excluded.precio_aprobado,
      updated_at = now();

  insert into public.quotations (
    id, client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  )
  values (
    v_cotizacion_alquiler, v_cliente, 'ALQUILER', 'alquiler',
    'Alquiler de maquinaria para obra demo',
    'Alquiler mensual de maquinaria para ejecución de obras demostrativas.',
    'General', 1, 'pendiente_contrato', 'ACEPTADA_CLIENTE', 'PEN',
    219661.02, 39538.98, 259200.00,
    'ALQUILER-MAQUINARIA', 'Alquiler de maquinaria para obra demo', 'hora', 120.00,
    v_gerente, v_solicitud_alquiler, now(), now()
  )
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      description = excluded.description,
      status = excluded.status,
      estado_comercial = excluded.estado_comercial,
      subtotal = excluded.subtotal,
      igv = excluded.igv,
      total = excluded.total,
      solicitud_id = excluded.solicitud_id,
      updated_at = now();

  update public.solicitudes_servicio
  set cotizacion_id = v_cotizacion_alquiler,
      cliente_acepta = true,
      cliente_respuesta_en = coalesce(cliente_respuesta_en, now()),
      contrato_id = v_contrato_alquiler
  where id = v_solicitud_alquiler;

  insert into public.contracts (
    id, client_id, contract_number, service_line, linea_negocio, modalidad,
    title, total_amount, status, origen, cotizacion_id, solicitud_id
  )
  values (
    v_contrato_alquiler, v_cliente, 'CT-ALQ-DEMO-001', 'alquiler', 'ALQUILER',
    'ALQUILER', 'Alquiler de maquinaria · demo', 259200.00, 'activo',
    'SOLICITUD', v_cotizacion_alquiler, v_solicitud_alquiler
  )
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      total_amount = excluded.total_amount,
      status = excluded.status,
      origen = excluded.origen,
      cotizacion_id = excluded.cotizacion_id,
      solicitud_id = excluded.solicitud_id,
      updated_at = now();

  update public.quotations
  set contract_id = v_contrato_alquiler,
      status = 'aprobada',
      estado_comercial = 'ACEPTADA',
      updated_at = now()
  where id = v_cotizacion_alquiler;

  for v_equipo in
    select
      e.id,
      e.codigo,
      e.estado,
      e.ubicacion_actual,
      e.obra_actual_id,
      e.costo_hora,
      coalesce(nullif(e.tarifa_comercial_hora, 0), e.tarifa_interna_hora, e.costo_hora) as tarifa_hora,
      (
        select a.id
        from public.asignacion_equipo a
        where a.equipo_id = e.id
          and a.estado = 'ACTIVA'
          and a.fecha_inicio <= current_date
          and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
        order by a.fecha_inicio desc
        limit 1
      ) as asignacion_id
    from public.maquinaria e
    where e.codigo like 'MAQ-DEMO-%'
  loop
    v_costo_hora := coalesce(v_equipo.costo_hora, 0);
    v_tarifa_hora := coalesce(v_equipo.tarifa_hora, 0);
    v_asignacion_id := v_equipo.asignacion_id;
    v_parte_id := null;
    v_asignable := v_equipo.estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA');

    if not v_asignable then
      update public.asignacion_equipo
      set estado = 'CANCELADA',
          contrato_id = coalesce(contrato_id, v_contrato_alquiler),
          fecha_fin_real = coalesce(fecha_fin_real, current_date)
      where equipo_id = v_equipo.id
        and estado = 'ACTIVA';
      v_asignacion_id := null;
    elsif v_asignacion_id is null then
      insert into public.asignacion_equipo (
        equipo_id, cliente_id, contrato_id, modalidad, fecha_inicio, fecha_fin_prevista,
        tarifa_unidad, estado
      )
      values (
        v_equipo.id, v_cliente, v_contrato_alquiler, 'ALQUILER_TERCERO',
        current_date, current_date + 30,
        v_tarifa_hora, 'ACTIVA'
      )
      returning id into v_asignacion_id;
    else
      update public.asignacion_equipo
      set modalidad = 'ALQUILER_TERCERO',
          cliente_id = v_cliente,
          contrato_id = v_contrato_alquiler,
          obra_id = null,
          proveedor_id = null,
          tarifa_unidad = v_tarifa_hora,
          estado = 'ACTIVA'
      where id = v_asignacion_id;
    end if;

    update public.maquinaria
    set estado = v_equipo.estado,
        ubicacion_actual = v_equipo.ubicacion_actual,
        obra_actual_id = v_equipo.obra_actual_id
    where id = v_equipo.id;

    if v_asignable then
      insert into public.partes_maquinaria (
        id, numero, equipo_id, asignacion_id, cliente_id,
        frente_trabajo, fecha,
        horometro_inicial, horometro_final, horas_trabajadas,
        horas_espera, horas_paradas_falla, combustible_galones,
        actividades, estado, aprobado_en, modalidad,
        tarifa_aplicada, tarifa_facturable, es_facturable, costo_hora
      )
      values (
        gen_random_uuid(), 1, v_equipo.id, v_asignacion_id, v_cliente,
        'Frente demo', current_date,
        1000, 1008, 8,
        0, 0, 2,
        'Parte de maquinaria · demo', 'APROBADO', now(), 'ALQUILER_TERCERO',
        v_tarifa_hora, v_tarifa_hora, true, v_costo_hora
      )
      on conflict (equipo_id, fecha) do update
      set asignacion_id = excluded.asignacion_id,
          cliente_id = excluded.cliente_id,
          frente_trabajo = excluded.frente_trabajo,
          horas_trabajadas = excluded.horas_trabajadas,
          actividades = excluded.actividades,
          estado = excluded.estado,
          aprobado_en = excluded.aprobado_en,
          modalidad = excluded.modalidad,
          tarifa_aplicada = excluded.tarifa_aplicada,
          tarifa_facturable = excluded.tarifa_facturable,
          es_facturable = excluded.es_facturable,
          costo_hora = excluded.costo_hora
      returning id into v_parte_id;
    end if;

    insert into public.costos_obra (
      id, obra_id, equipo_id, parte_id, origen, origen_id, fecha,
      categoria, descripcion, monto, moneda
    )
    values (
      gen_random_uuid(), null, v_equipo.id, v_parte_id,
      'DEMO_PARTE', v_equipo.codigo, current_date,
      'MAQUINARIA', case when v_asignable then 'Costo de maquinaria · demo' else 'Costo de mantenimiento · demo' end,
      round(8 * v_costo_hora, 2), 'PEN'
    )
    on conflict (origen, origen_id) do update
    set obra_id = excluded.obra_id,
        parte_id = excluded.parte_id,
        fecha = excluded.fecha,
        descripcion = excluded.descripcion,
        monto = excluded.monto;
  end loop;
end $$;

do $$
declare
  v_creado_por uuid := coalesce(
    (select ur.usuario_id from public.usuario_rol ur where ur.rol_codigo = 'RES' and ur.activo order by ur.asignado_en limit 1),
    (select sp.id from public.staff_profiles sp where upper(coalesce(sp.role, '')) in ('RES', 'RESIDENTE') or lower(coalesce(sp.role, '')) in ('residente', 'res') order by sp.full_name limit 1),
    (select sp.id from public.staff_profiles sp where upper(coalesce(sp.role, '')) in ('ADMIN', 'GERENCIA') or lower(coalesce(sp.role, '')) in ('admin', 'gerencia') order by sp.full_name limit 1),
    (select sp.id from public.staff_profiles sp order by sp.created_at limit 1)
  );
  v_demo jsonb := jsonb_build_array(
    jsonb_build_object('n', 1, 'worker_id', 'f1000000-0000-4000-8000-000000000001', 'link_id', 'f4000000-0000-4000-8000-000000000001', 'tareo_id', 'f2000000-0000-4000-8000-000000000001', 'detalle_id', 'f3000000-0000-4000-8000-000000000001', 'obra_code', 'OBR-DEMO-001', 'documento', 'PER-DEMO-001', 'nombre', 'Ana Rojas · DEMO', 'cargo', 'Capataz', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'OFICIAL', 'tarifa_diaria', 220, 'tarifa_horaria', 32, 'sctr_dias', 45, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 2, 'worker_id', 'f1000000-0000-4000-8000-000000000002', 'link_id', 'f4000000-0000-4000-8000-000000000002', 'tareo_id', 'f2000000-0000-4000-8000-000000000002', 'detalle_id', 'f3000000-0000-4000-8000-000000000002', 'obra_code', 'OBR-DEMO-002', 'documento', 'PER-DEMO-002', 'nombre', 'Bruno Quispe · DEMO', 'cargo', 'Operador de maquinaria', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'OPERADOR_MAQUINARIA', 'tarifa_diaria', 260, 'tarifa_horaria', 38, 'sctr_dias', 20, 'es_operador', true, 'licencia', 'B2-DEMO-002', 'licencia_categoria', 'C', 'licencia_dias', 75),
    jsonb_build_object('n', 3, 'worker_id', 'f1000000-0000-4000-8000-000000000003', 'link_id', 'f4000000-0000-4000-8000-000000000003', 'tareo_id', 'f2000000-0000-4000-8000-000000000003', 'detalle_id', 'f3000000-0000-4000-8000-000000000003', 'obra_code', 'OBR-DEMO-003', 'documento', 'PER-DEMO-003', 'nombre', 'Carla Mendoza · DEMO', 'cargo', 'Maestra de obra', 'tipo', 'PLANILLA', 'categoria', 'TECNICO', 'tarifa_diaria', 300, 'tarifa_horaria', 45, 'sctr_dias', -10, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 4, 'worker_id', 'f1000000-0000-4000-8000-000000000004', 'link_id', 'f4000000-0000-4000-8000-000000000004', 'tareo_id', 'f2000000-0000-4000-8000-000000000004', 'detalle_id', 'f3000000-0000-4000-8000-000000000004', 'obra_code', 'OBR-DEMO-004', 'documento', 'PER-DEMO-004', 'nombre', 'Diego Salazar · DEMO', 'cargo', 'Peón', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'PEON', 'tarifa_diaria', 150, 'tarifa_horaria', 22, 'sctr_dias', 90, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 5, 'worker_id', 'f1000000-0000-4000-8000-000000000005', 'link_id', 'f4000000-0000-4000-8000-000000000005', 'tareo_id', 'f2000000-0000-4000-8000-000000000005', 'detalle_id', 'f3000000-0000-4000-8000-000000000005', 'obra_code', 'OBR-DEMO-005', 'documento', 'PER-DEMO-005', 'nombre', 'Elena Torres · DEMO', 'cargo', 'Chofer', 'tipo', 'RECIBO_HONORARIOS', 'categoria', 'CHOFER', 'tarifa_diaria', 190, 'tarifa_horaria', 28, 'sctr_dias', 10, 'es_operador', true, 'licencia', 'B1-DEMO-005', 'licencia_categoria', 'B', 'licencia_dias', -5)
  );
  v_item jsonb;
  v_obra_id bigint;
  v_tareo_id uuid;
  v_detalle_id uuid;
  v_partida_id uuid;
  v_fecha date;
  v_costo_hora numeric(14,4);
  v_total numeric(14,2);
begin
  for v_item in select value from jsonb_array_elements(v_demo)
  loop
    select p.id into v_obra_id
    from public.projects p
    where p.project_code = v_item ->> 'obra_code'
    limit 1;

    if v_obra_id is null then
      continue;
    end if;

    v_costo_hora := (v_item ->> 'tarifa_horaria')::numeric(14,4);
    v_total := round(9.25 * v_costo_hora, 2);

    insert into public.trabajadores as tr (
      id, documento, nombre, cargo, costo_hora, estado, activo,
      tipo, categoria, tarifa_diaria, tarifa_horaria, sctr_vencimiento,
      es_operador, licencia_conducir, licencia_categoria, licencia_vigente_hasta,
      created_at, created_by, updated_at, updated_by
    )
    values (
      (v_item ->> 'worker_id')::uuid,
      v_item ->> 'documento',
      v_item ->> 'nombre',
      v_item ->> 'cargo',
      v_costo_hora,
      'ACTIVO',
      true,
      v_item ->> 'tipo',
      v_item ->> 'categoria',
      (v_item ->> 'tarifa_diaria')::numeric(14,4),
      v_costo_hora,
      current_date + (v_item ->> 'sctr_dias')::integer,
      (v_item ->> 'es_operador')::boolean,
      v_item ->> 'licencia',
      v_item ->> 'licencia_categoria',
      case
        when (v_item ->> 'licencia_dias') is null then null::date
        else current_date + (v_item ->> 'licencia_dias')::integer
      end,
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      documento = excluded.documento,
      nombre = excluded.nombre,
      cargo = excluded.cargo,
      costo_hora = excluded.costo_hora,
      estado = excluded.estado,
      activo = excluded.activo,
      tipo = excluded.tipo,
      categoria = excluded.categoria,
      tarifa_diaria = excluded.tarifa_diaria,
      tarifa_horaria = excluded.tarifa_horaria,
      sctr_vencimiento = excluded.sctr_vencimiento,
      es_operador = excluded.es_operador,
      licencia_conducir = excluded.licencia_conducir,
      licencia_categoria = excluded.licencia_categoria,
      licencia_vigente_hasta = excluded.licencia_vigente_hasta,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = tr.version + 1;

    insert into public.obra_personal as op (
      id, obra_id, trabajador_id, rol, fecha_ingreso, activo,
      created_at, created_by, updated_at, updated_by
    )
    values (
      (v_item ->> 'link_id')::uuid,
      v_obra_id,
      (v_item ->> 'worker_id')::uuid,
      'OBRERO',
      current_date - 30,
      true,
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (obra_id, trabajador_id) do update set
      rol = excluded.rol,
      fecha_ingreso = excluded.fecha_ingreso,
      fecha_salida = null,
      activo = true,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = op.version + 1;

    select pp.id into v_partida_id
    from public.presupuesto_partidas pp
    join public.presupuestos p on p.id = pp.presupuesto_id
    where p.obra_id = v_obra_id
      and p.estado in ('CONGELADO', 'PUBLICADO')
      and pp.es_titulo = false
    order by p.revision desc, pp.orden asc
    limit 1;

    v_tareo_id := (v_item ->> 'tareo_id')::uuid;
    v_detalle_id := (v_item ->> 'detalle_id')::uuid;
    v_fecha := current_date - (v_item ->> 'n')::integer;

    while exists (
      select 1
      from public.tareos t
      where t.obra_id = v_obra_id
        and t.fecha = v_fecha
        and t.id <> v_tareo_id
    ) loop
      v_fecha := v_fecha - 1;
    end loop;

    insert into public.tareos as ta (
      id, numero, obra_id, fecha, estado, costo_total, observacion,
      created_at, created_by, updated_at, updated_by
    )
    values (
      v_tareo_id,
      null,
      v_obra_id,
      v_fecha,
      'BORRADOR',
      v_total,
      'TAR-DEMO-' || lpad(v_item ->> 'n', 3, '0') || ' · ' || (v_item ->> 'nombre'),
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      numero = ta.numero,
      obra_id = excluded.obra_id,
      fecha = excluded.fecha,
      costo_total = excluded.costo_total,
      observacion = excluded.observacion,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = ta.version + 1;

    delete from public.tareo_detalle de0
    where de0.tareo_id = v_tareo_id
      and de0.trabajador_id = (v_item ->> 'worker_id')::uuid
      and de0.partida_id is not distinct from v_partida_id
      and de0.id <> v_detalle_id;

    insert into public.tareo_detalle as de (
      id, tareo_id, trabajador_id, partida_id,
      horas_normales, horas_extra, costo_hora, costo_total,
      centro_costo_id, observacion,
      created_at, created_by, updated_at, updated_by
    )
    values (
      v_detalle_id,
      v_tareo_id,
      (v_item ->> 'worker_id')::uuid,
      v_partida_id,
      8,
      1,
      v_costo_hora,
      v_total,
      v_obra_id,
      'TAR-DEMO-' || lpad(v_item ->> 'n', 3, '0') || ' · detalle',
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      tareo_id = excluded.tareo_id,
      trabajador_id = excluded.trabajador_id,
      partida_id = excluded.partida_id,
      horas_normales = excluded.horas_normales,
      horas_extra = excluded.horas_extra,
      costo_hora = excluded.costo_hora,
      costo_total = excluded.costo_total,
      centro_costo_id = excluded.centro_costo_id,
      observacion = excluded.observacion,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = de.version + 1;

    perform public.recalcular_tareo(v_tareo_id);
  end loop;

  with roles_demo as (
    select distinct on (r.usuario_id) r.usuario_id, r.rol_codigo
    from (
      select ur.usuario_id, ur.rol_codigo
      from public.usuario_rol ur
      where ur.activo and ur.rol_codigo in ('GER', 'ING', 'RES')
      union
      select sp.id,
        case
          when lower(coalesce(sp.role, '')) in ('admin', 'gerencia') then 'GER'
          when lower(coalesce(sp.role, '')) in ('coordinador', 'especialista_bim') then 'ING'
          when lower(coalesce(sp.role, '')) in ('residente_obra', 'supervisor', 'residente', 'res') then 'RES'
          else null
        end
      from public.staff_profiles sp
    ) r
    where r.rol_codigo is not null
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  )
  insert into public.proyecto_miembros (
    proyecto_id, usuario_id, rol_proyecto, created_at, created_by
  )
  select
    p.id,
    r.usuario_id,
    case r.rol_codigo when 'GER' then 'RESPONSABLE' when 'ING' then 'INGENIERO' else 'RESPONSABLE' end,
    now(),
    v_creado_por
  from public.projects p
  cross join roles_demo r
  where p.project_code like 'OBR-DEMO-%'
  on conflict (proyecto_id, usuario_id) do nothing;

  with roles_demo as (
    select distinct on (r.usuario_id) r.usuario_id, r.rol_codigo
    from (
      select ur.usuario_id, ur.rol_codigo
      from public.usuario_rol ur
      where ur.activo and ur.rol_codigo in ('GER', 'ING', 'RES')
      union
      select sp.id,
        case
          when lower(coalesce(sp.role, '')) in ('admin', 'gerencia') then 'GER'
          when lower(coalesce(sp.role, '')) in ('coordinador', 'especialista_bim') then 'ING'
          when lower(coalesce(sp.role, '')) in ('residente_obra', 'supervisor', 'residente', 'res') then 'RES'
          else null
        end
      from public.staff_profiles sp
    ) r
    where r.rol_codigo is not null
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  ), vinculos as (
    select distinct on (r.usuario_id)
      r.usuario_id,
      case r.rol_codigo
        when 'GER' then 'f1000000-0000-4000-8000-000000000001'::uuid
        when 'ING' then 'f1000000-0000-4000-8000-000000000002'::uuid
        else 'f1000000-0000-4000-8000-000000000003'::uuid
      end as trabajador_id
    from roles_demo r
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  )
  update public.staff_profiles sp
  set trabajador_id = v.trabajador_id
  from vinculos v
  where sp.id = v.usuario_id
    and sp.trabajador_id is null;
end $$;

insert into public.servicios_catalogo
  (codigo, nombre, linea_negocio, unidad, precio_referencial,
   tipo_detraccion_id, descripcion_para_cotizacion, activo)
select
  v.codigo, v.nombre, v.linea_negocio, v.unidad, v.precio,
  d.id, v.descripcion, true
from (values
  ('BIM-MOD-001', 'Modelado BIM arquitectónico', 'BIM', 'm2', 25.00, 'DEMAS_SERVICIOS', 'Modelado arquitectónico LOD 300 con familias, plantas y elevaciones.'),
  ('BIM-MOD-002', 'Modelado BIM estructural', 'BIM', 'm2', 18.00, 'DEMAS_SERVICIOS', 'Modelado estructural LOD 300 coordinado con arquitectura.'),
  ('BIM-MOD-003', 'Modelado BIM MEP', 'BIM', 'm2', 12.00, 'DEMAS_SERVICIOS', 'Instalaciones eléctricas, sanitarias y mecánicas en BIM.'),
  ('BIM-COORD-001', 'Compatibilización y detección de interferencias', 'BIM', 'glb', 3500.00, 'DEMAS_SERVICIOS', 'Coordinación integral entre especialidades y matriz de interferencias.'),
  ('BIM-4D-001', 'Planificación de construcción 4D', 'BIM', 'glb', 4500.00, 'DEMAS_SERVICIOS', 'Vinculación del modelo al cronograma de obra.'),
  ('BIM-5D-001', 'Metrados y estimación de costos 5D', 'BIM', 'glb', 4000.00, 'DEMAS_SERVICIOS', 'Metrados automáticos y presupuesto desde el modelo.'),
  ('BIM-DOSSIER-001', 'Expediente técnico BIM LOD 300', 'BIM', 'entregable', 15000.00, 'DEMAS_SERVICIOS', 'Expediente técnico BIM coordinado con modelos IFC, planos y memoria.'),
  ('BIM-BEP-001', 'Plan de Ejecución BIM', 'BIM', 'glb', 48000.00, 'DEMAS_SERVICIOS', 'Plan de ejecución BIM, estándares y flujos de información.'),
  ('BIM-HORA-001', 'Consultoría y modelado BIM por hora', 'BIM', 'hora', 85.00, 'DEMAS_SERVICIOS', 'Consultoría y modelado BIM por hora.'),
  ('OBRA-EJEC-001', 'Ejecución de obra civil', 'OBRA', 'm2', 1600.00, 'CONSTRUCCION', 'Ejecución de partidas de obra civil según expediente.'),
  ('OBRA-SUP-001', 'Dirección técnica y supervisión de obra', 'OBRA', 'mes', 6500.00, 'DEMAS_SERVICIOS', 'Supervisión técnica, calidad y SSOMA en obra.'),
  ('OBRA-APU-001', 'Elaboración de APU y presupuesto de obra', 'OBRA', 'glb', 2500.00, 'CONSTRUCCION', 'Análisis de precios unitarios y presupuesto detallado.'),
  ('MAQ-ALQ-001', 'Alquiler de excavadora con operador', 'ALQUILER', 'hora', 275.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de excavadora con operador y combustible según cotización.'),
  ('MAQ-CARGADOR-001', 'Alquiler de cargador frontal con operador', 'ALQUILER', 'hora', 215.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de cargador frontal con operador.'),
  ('MAQ-RODILLO-001', 'Alquiler de rodillo compactador', 'ALQUILER', 'hora', 140.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de rodillo compactador con operador.'),
  ('MAQ-VOLQUETE-001', 'Alquiler de volquete con conductor', 'ALQUILER', 'hora', 130.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de volquete con conductor.'),
  ('MAQ-GRUA-001', 'Alquiler de grúa móvil', 'ALQUILER', 'hora', 320.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de grúa móvil con operador.')
) as v(codigo, nombre, linea_negocio, unidad, precio, detraccion_codigo, descripcion)
left join public.detraccion_tipos d on d.codigo = v.detraccion_codigo
on conflict (codigo) do update
set nombre = excluded.nombre,
    linea_negocio = excluded.linea_negocio,
    unidad = excluded.unidad,
    precio_referencial = excluded.precio_referencial,
    tipo_detraccion_id = coalesce(excluded.tipo_detraccion_id, public.servicios_catalogo.tipo_detraccion_id),
    descripcion_para_cotizacion = excluded.descripcion_para_cotizacion,
    activo = true,
    deleted_at = null,
    updated_at = now();

update public.servicios_catalogo
set activo = false,
    updated_at = now()
where deleted_at is null
  and activo
  and codigo in (
    'BIM-MODELO-ARQ', 'BIM-MODELO-EST', 'BIM-MODELO-MEP', 'BIM-COORD',
    'BIM-4D', 'BIM-5D', 'BIM-EXPEDIENTE', 'BIM-PEB', 'BIM-HORA',
    'OBRA-CASCO-GRIS', 'OBRA-HABITABLE', 'OBRA-RESIDENCIAL', 'OBRA-ALTA',
    'OBRA-REMODELACION', 'OBRA-NAVE', 'OBRA-APU', 'OBRA-SUPERVISION',
    'MAQ-EXCAVADORA', 'MAQ-RETRO', 'MAQ-MOTONIVELADORA', 'MAQ-RODILLO',
    'MAQ-MINICARGADOR', 'MAQ-VOLQUETE', 'MAQ-CARGADOR', 'MAQ-GRUA',
    'MAQ-PLATAFORMA'
  );

update public.servicios_catalogo
set activo = false,
    updated_at = now()
where deleted_at is null
  and activo
  and coalesce(precio_referencial, 0) <= 0;

create or replace function public.calcular_precio_cotizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tasa numeric;
  v_moneda text;
begin
  if coalesce(new.total, 0) > 0 then
    return new;
  end if;
  if coalesce(new.servicio_precio_referencial, 0) <= 0
     or coalesce(new.estimated_area, 0) <= 0 then
    return new;
  end if;

  select igv_tasa, moneda_base into v_tasa, v_moneda
  from public.parametros where id = 1;

  new.moneda := coalesce(nullif(btrim(new.moneda::text), ''), v_moneda, 'PEN');
  new.subtotal := round(new.servicio_precio_referencial * new.estimated_area, 2);
  new.igv := round(new.subtotal * coalesce(v_tasa, 0.1800), 2);
  new.total := new.subtotal + new.igv;
  return new;
end;
$$;

drop trigger if exists trg_calcular_precio_cotizacion on public.quotations;
create trigger trg_calcular_precio_cotizacion
before insert or update of servicio_precio_referencial, estimated_area, subtotal, igv, total
on public.quotations
for each row execute function public.calcular_precio_cotizacion();

update public.quotations q
set servicio_precio_referencial = s.precio_referencial,
    servicio_codigo = s.codigo,
    servicio_nombre = s.nombre,
    servicio_unidad = s.unidad,
    updated_at = now()
from public.servicios_catalogo s
where q.servicio_id = s.id
  and coalesce(q.servicio_precio_referencial, 0) = 0
  and coalesce(s.precio_referencial, 0) > 0;

with v as (
  select coalesce((select igv_tasa from public.parametros where id = 1), 0.1800) as tasa,
         coalesce((select moneda_base from public.parametros where id = 1), 'PEN') as moneda
)
update public.quotations q
set subtotal = round(q.servicio_precio_referencial * q.estimated_area, 2),
    igv = round(round(q.servicio_precio_referencial * q.estimated_area, 2) * v.tasa, 2),
    total = round(q.servicio_precio_referencial * q.estimated_area, 2)
            + round(round(q.servicio_precio_referencial * q.estimated_area, 2) * v.tasa, 2),
    moneda = coalesce(nullif(btrim(q.moneda::text), ''), v.moneda),
    updated_at = now()
from v
where coalesce(q.total, 0) = 0
  and coalesce(q.servicio_precio_referencial, 0) > 0
  and coalesce(q.estimated_area, 0) > 0;

with v as (
  select coalesce((select igv_tasa from public.parametros where id = 1), 0.1800) as tasa,
         coalesce((select moneda_base from public.parametros where id = 1), 'PEN') as moneda
)
update public.quotations q
set servicio_precio_referencial = ss.precio_aprobado,
    subtotal = round(ss.precio_aprobado * ss.cantidad, 2),
    igv = round(round(ss.precio_aprobado * ss.cantidad, 2) * v.tasa, 2),
    total = round(ss.precio_aprobado * ss.cantidad, 2)
            + round(round(ss.precio_aprobado * ss.cantidad, 2) * v.tasa, 2),
    moneda = coalesce(nullif(btrim(q.moneda::text), ''), v.moneda),
    updated_at = now()
from public.solicitudes_servicio ss, v
where q.solicitud_id = ss.id
  and coalesce(q.total, 0) = 0
  and coalesce(ss.precio_aprobado, 0) > 0
  and coalesce(ss.cantidad, 0) > 0;

update public.contracts c
set total_amount = q.total,
    updated_at = now()
from public.quotations q
where q.contract_id = c.id
  and coalesce(c.total_amount, 0) = 0
  and coalesce(q.total, 0) > 0;

do $$
declare
  v_ingeniero uuid;
  v_cotizacion uuid := 'b2000000-0000-4000-8000-000000000002';
begin
  select id into v_ingeniero
  from public.staff_profiles
  where role in ('ING', 'coordinador', 'especialista_bim')
  order by full_name
  limit 1;

  insert into public.quotations (
    id, client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  )
  select
    v_cotizacion, ss.cliente_id, 'BIM', 'consultoria', ss.titulo, ss.descripcion,
    'Arquitectura', ss.cantidad, 'en_revision', 'ENVIADA', 'PEN',
    round(185.00 * ss.cantidad, 2),
    round(round(185.00 * ss.cantidad, 2) * 0.18, 2),
    round(185.00 * ss.cantidad, 2) + round(round(185.00 * ss.cantidad, 2) * 0.18, 2),
    'SOLICITUD-SERVICIO', ss.titulo, ss.unidad, 185.00,
    v_ingeniero, ss.id, now() - interval '2 days', now()
  from public.solicitudes_servicio ss
  where ss.id = 'b1000000-0000-4000-8000-000000000001'
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      description = excluded.description,
      subtotal = excluded.subtotal,
      igv = excluded.igv,
      total = excluded.total,
      updated_at = now();

  update public.solicitudes_servicio
  set estado = 'COTIZADA',
      precio_ingeniero = coalesce(nullif(precio_ingeniero, 0), 185.00),
      precio_observacion = 'Precio negociado por Ingeniería; incluye modelado arquitectónico y coordinación BIM.',
      ingeniero_responsable_id = v_ingeniero,
      preciado_por = v_ingeniero,
      preciado_en = now() - interval '2 days',
      cotizacion_id = v_cotizacion,
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000001'
    and (coalesce(precio_ingeniero, 0) = 0 or cotizacion_id is null);

  update public.solicitudes_servicio
  set precio_ingeniero = 185.00,
      precio_observacion = 'Precio negociado por Ingeniería para el departamento tipo.',
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000002'
    and coalesce(precio_ingeniero, 0) = 0;

  update public.solicitudes_servicio
  set precio_ingeniero = 25800.00,
      precio_aprobado = 25800.00,
      precio_observacion = 'Precio aprobado por Gerencia y enviado a la app del cliente.',
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000003'
    and (coalesce(precio_ingeniero, 0) = 0 or coalesce(precio_aprobado, 0) = 0);
end $$;

create or replace function public.es_gerente_precios()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    exists (
      select 1 from public.usuario_rol
      where usuario_id = auth.uid() and rol_codigo = 'GER' and activo
    )
    or (
      not exists (select 1 from public.usuario_rol where usuario_id = auth.uid() and activo)
      and exists (
        select 1 from public.staff_profiles
        where id = auth.uid() and role = 'gerencia'
      )
    )
  );
$$;

create or replace function public.solo_gerente_campos_precio()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_col text;
  v_valor jsonb;
  v_texto text;
begin
  if tg_op = 'DELETE' then
    return old;
  end if;
  if auth.uid() is null or public.es_gerente_precios() then
    return new;
  end if;

  foreach v_col in array tg_argv loop
    if tg_op = 'INSERT' then
      v_valor := to_jsonb(new) -> v_col;
      v_texto := coalesce(v_valor #>> '{}', '');
      if v_valor is not null
         and v_valor <> 'null'::jsonb
         and v_texto <> ''
         and v_texto !~ '^0+(\.0+)?$' then
        raise exception using
          errcode = '42501',
          message = format('Solo GER puede fijar precios/tarifas: %s.', v_col);
      end if;
    elsif to_jsonb(new) -> v_col is distinct from to_jsonb(old) -> v_col then
      raise exception using
        errcode = '42501',
        message = format('Solo GER puede fijar precios/tarifas: %s.', v_col);
    end if;
  end loop;

  return new;
end;
$$;

drop trigger if exists aa_solo_gerente_precios_servicios on public.servicios_catalogo;
create trigger aa_solo_gerente_precios_servicios
  before insert or update of precio_referencial on public.servicios_catalogo
  for each row execute function public.solo_gerente_campos_precio('precio_referencial');

drop trigger if exists aa_solo_gerente_precios_maquinaria on public.maquinaria;
create trigger aa_solo_gerente_precios_maquinaria
  before insert or update of
    tarifa_interna_hora, tarifa_comercial_hora, tarifa_comercial_dia,
    costo_hora, costo_operador_hora, costo_combustible_hora,
    costo_mantenimiento_hora, costo_depreciacion_hora
  on public.maquinaria
  for each row execute function public.solo_gerente_campos_precio(
    'tarifa_interna_hora', 'tarifa_comercial_hora', 'tarifa_comercial_dia',
    'costo_hora', 'costo_operador_hora', 'costo_combustible_hora',
    'costo_mantenimiento_hora', 'costo_depreciacion_hora'
  );

drop trigger if exists aa_solo_gerente_precios_asignacion on public.asignacion_equipo;
create trigger aa_solo_gerente_precios_asignacion
  before insert or update of tarifa_unidad on public.asignacion_equipo
  for each row execute function public.solo_gerente_campos_precio('tarifa_unidad');

drop trigger if exists aa_solo_gerente_precios_solicitudes on public.solicitudes_servicio;
create trigger aa_solo_gerente_precios_solicitudes
  before insert or update of precio_aprobado, aprobado_por, aprobado_en on public.solicitudes_servicio
  for each row execute function public.solo_gerente_campos_precio('precio_aprobado', 'aprobado_por', 'aprobado_en');

drop trigger if exists aa_solo_gerente_precios_contratos on public.contracts;
create trigger aa_solo_gerente_precios_contratos
  before insert or update of total_amount on public.contracts
  for each row execute function public.solo_gerente_campos_precio('total_amount');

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
-- VERIFICACIÓN RÁPIDA
-- Para la validación completa ejecuta después, uno por uno, los 7 *_verificacion.sql
-- ============================================================================
notify pgrst, 'reload schema';

select jsonb_build_object(
  'tablas_public', (select count(*) from pg_tables where schemaname = 'public'),
  'vistas_public', (select count(*) from pg_views where schemaname = 'public'),
  'funciones_public', (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'),
  'politicas_rls', (select count(*) from pg_policies where schemaname = 'public'),
  'buckets', (select array_agg(id order by id) from storage.buckets
              where id = any(array['contracts', 'entregables', 'obras', 'maquinaria',
                                   'logistica', 'comprobantes', 'caja-chica'])),
  'projects_rls', (select rowsecurity from pg_tables where schemaname = 'public' and tablename = 'projects'),
  'solicitudes_servicio', (select count(*) from public.solicitudes_servicio),
  'solicitudes_publicadas', (select count(*) from public.solicitudes_servicio where estado = 'PUBLICADA'),
  'solicitudes_aceptadas', (select count(*) from public.solicitudes_servicio where estado = 'ACEPTADA'),
  'solicitudes_archivos', (select count(*) from public.solicitud_archivos),
  'cliente_eventos', (select count(*) from public.cliente_eventos),
  'obras_demo', (select count(*) from public.obras where codigo like 'OBR-DEMO-%'),
  'presupuesto_total_demo', (
    select coalesce(sum(p.total), 0) from public.presupuestos p
    join public.obras o on o.id = p.obra_id
    where o.codigo like 'OBR-DEMO-%' and p.tipo = 'CONTRACTUAL'
  ),
  'monto_valorizado_demo', (
    select coalesce(sum(vp.monto_periodo), 0)
    from public.valorizacion_partidas vp
    join public.valorizaciones v on v.id = vp.valorizacion_id
    join public.obras o on o.id = v.obra_id
    where o.codigo like 'OBR-DEMO-%' and v.estado = 'APROBADO'
  ),
  'obras_demo_rentabilidad_real', (
    select count(*) from public.vw_rentabilidad_obra
    where project_code like 'OBR-DEMO-%'
      and coalesce(facturado, 0) > 0
      and coalesce(total_costos, 0) > 0
      and coalesce(margen_real, 0) > 0
  ),
  'trabajadores_demo', (
    select count(*) from public.trabajadores where documento like 'PER-DEMO-%'
  ),
  'tareos_demo', (
    select count(*) from public.tareos where observacion like 'TAR-DEMO-%'
  ),
  'tareos_demo_con_detalle', (
    select count(*) from public.tareos t
    where t.observacion like 'TAR-DEMO-%'
      and exists (
        select 1 from public.tareo_detalle d
        where d.tareo_id = t.id and d.deleted_at is null
      )
  ),
  'aprobaciones_demo_obra_valida', (
    select count(*) from public.aprobaciones a
    join public.projects p on p.id = a.obra_id
    where a.id::text like 'a1000000-%' and p.service_line = 'obra'
  ),
  'aprobaciones_demo_titulo_inconsistente', (
    select count(*) from public.aprobaciones a
    where a.id::text like 'a1000000-%'
      and coalesce(a.titulo, '') not like '%OBR-DEMO-001%'
  ),
  'publicaciones_demo_obra_valida', (
    select count(*) from public.publicaciones pu
    join public.aprobaciones a on a.id = pu.aprobacion_id
    join public.projects p on p.id = pu.obra_id
    where a.id::text like 'a1000000-%'
      and p.project_code = 'OBR-DEMO-001'
      and p.service_line = 'obra'
  ),
  'costo_tareos_demo', (
    select coalesce(sum(t.costo_total), 0)
    from public.tareos t
    where t.observacion like 'TAR-DEMO-%' and t.deleted_at is null
  ),
  'comprobantes_demo_emitidos', (
    select count(*) from public.comprobantes
    where numero like 'DEMO-OBR-DEMO-%'
      and estado = 'EMITIDA'
      and deleted_at is null
  ),
  'cobros_demo', (
    select count(*) from public.cobros_comprobante
    where referencia like 'DEMO-COBRO-%' and deleted_at is null
  ),
  'cobrado_demo', (
    select coalesce(sum(monto), 0) from public.cobros_comprobante
    where referencia like 'DEMO-COBRO-%' and deleted_at is null
  ),
  'cuentas_por_pagar_demo', (
    select count(*) from public.cuentas_por_pagar
    where origen = 'DEMO_FINANZAS' and deleted_at is null
  ),
  'pagos_demo', (
    select count(*) from public.pagos_cuenta_pagar
    where referencia like 'DEMO-PAGO-%'
      and estado = 'PAGADO'
      and deleted_at is null
  ),
  'pagado_demo', (
    select coalesce(sum(monto), 0) from public.pagos_cuenta_pagar
    where referencia like 'DEMO-PAGO-%'
      and estado = 'PAGADO'
      and deleted_at is null
  ),
  'maquinaria_demo', (select count(*) from public.maquinaria where codigo like 'MAQ-DEMO-%'),
  'asignaciones_alquiler_sin_contrato', (
    select count(*) from public.asignacion_equipo
    where modalidad = 'ALQUILER_TERCERO'
      and estado <> 'CANCELADA'
      and cliente_id is not null
      and contrato_id is null
  ),
  'contratos_sin_procedencia', (
    select count(*) from public.contracts
    where origen is null
       or cotizacion_id is null
       or (origen = 'SOLICITUD' and solicitud_id is null)
  ),
  'cotizaciones_aceptadas_sin_contrato', (
    select count(*) from public.quotations
    where estado_comercial = 'ACEPTADA_CLIENTE'
      and contract_id is null
  ),
  'contrato_alquiler_demo_valido', (
    select count(*) from public.contracts
    where id = 'e1000000-0000-4000-8000-000000000001'
      and origen = 'SOLICITUD'
      and solicitud_id = 'b1000000-0000-4000-8000-000000000004'
      and cotizacion_id = 'b2000000-0000-4000-8000-000000000003'
  ),
  'costo_maquinaria_demo', (
    select coalesce(sum(c.monto), 0) from public.costos_obra c where c.origen = 'DEMO_PARTE'
  ),
  'servicios_con_precio_cero', (
    select count(*) from public.servicios_catalogo
    where deleted_at is null and activo and coalesce(precio_referencial, 0) <= 0
  ),
  'solicitudes_sin_precio', (
    select count(*) from public.solicitudes_servicio
    where id::text like 'b1000000-%' and coalesce(precio_ingeniero, 0) <= 0
  ),
  'cotizaciones_sin_total', (
    select count(*) from public.quotations
    where coalesce(servicio_precio_referencial, 0) > 0
      and coalesce(estimated_area, 0) > 0
      and coalesce(total, 0) <= 0
  ),
  'maquinaria_sin_costo', (
    select count(*) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%' and coalesce(costo_mes, 0) <= 0
  ),
  'maquinaria_sin_ingreso', (
    select count(*) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%'
      and estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA')
      and coalesce(ingreso_mes, 0) <= 0
  ),
  'rpc_simulacion_gerente', (
    select count(*) from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'gerente_simular_respuesta_cliente'
  ),
  'rpc_cliente_idempotente', (
    select count(*) from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'cliente_solicitar_servicio' and p.pronargs = 9
  ),
  'publicaciones_con_archivos', (
    select count(*)
    from public.publicaciones
    where anulado_en is null
      and jsonb_typeof(archivos_json) = 'array'
      and jsonb_array_length(archivos_json) > 0
  ),
  'por_aprobar', (
    select count(*)
    from public.aprobaciones
    where estado in ('REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO')
  ),
  'aprobados', (select count(*) from public.aprobaciones where estado = 'APROBADO'),
  'publicados', (select count(*) from public.aprobaciones where estado = 'PUBLICADO'),
  'ruc_valido_ejemplo', public.is_valid_ruc('20513115572')
) as resultado;
