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

notify pgrst, 'reload schema';
