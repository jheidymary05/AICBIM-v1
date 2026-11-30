begin;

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

commit;

notify pgrst, 'reload schema';
