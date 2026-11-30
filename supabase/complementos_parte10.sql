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
