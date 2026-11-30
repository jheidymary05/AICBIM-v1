begin;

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

commit;

notify pgrst, 'reload schema';
