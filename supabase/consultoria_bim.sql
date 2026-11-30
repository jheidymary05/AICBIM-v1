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
