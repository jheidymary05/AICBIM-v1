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
