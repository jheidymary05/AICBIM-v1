select jsonb_build_object(
  'solicitudes', (select count(*) from public.solicitudes_servicio),
  'sin_precio', (select count(*) from public.solicitudes_servicio where estado = 'PENDIENTE_PRECIO'),
  'cotizadas', (select count(*) from public.solicitudes_servicio where estado = 'COTIZADA'),
  'aprobadas', (select count(*) from public.solicitudes_servicio where estado = 'APROBADA'),
  'publicadas', (select count(*) from public.solicitudes_servicio where estado = 'PUBLICADA'),
  'aceptadas', (select count(*) from public.solicitudes_servicio where estado = 'ACEPTADA'),
  'archivos_solicitud', (select count(*) from public.solicitud_archivos),
  'rpc_registrar_archivo', to_regprocedure('public.registrar_archivo_solicitud(uuid, text, text, text, text, bigint)') is not null,
  'publicaciones_cotizacion', (
    select count(*)
    from public.publicaciones
    where entidad = 'cotizacion' and anulado_en is null
  ),
  'rpc_publicar', to_regprocedure('public.publicar_cotizacion_solicitud(uuid, text)') is not null,
  'rpc_responder', to_regprocedure('public.cliente_responder_solicitud(uuid, boolean, uuid, text)') is not null
) as resultado;
