begin;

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

commit;

notify pgrst, 'reload schema';
