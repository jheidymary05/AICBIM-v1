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
