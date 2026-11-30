select jsonb_build_object(
  'cliente_eventos', (select count(*) from public.cliente_eventos),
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
  'rpc_cliente_firma_antigua_eliminada', (
    select count(*) from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'cliente_solicitar_servicio' and p.pronargs = 8
  ),
  'trigger_snapshot_inmutable', (
    select count(*) from pg_trigger
    where tgname = 'trg_proteger_publicacion_snapshot' and not tgisinternal
  ),
  'trigger_notificacion_publicacion', (
    select count(*) from pg_trigger
    where tgname = 'trg_notificar_publicacion_cotizacion' and not tgisinternal
  ),
  'trigger_contrato_solicitud', (
    select count(*) from pg_trigger
    where tgname = 'trg_sincronizar_solicitud_contrato' and not tgisinternal
  ),
  'solicitudes_contrato_vinculado', (
    select count(*) from public.solicitudes_servicio where contrato_id is not null
  ),
  'notificaciones_cotizacion', (
    select count(*) from public.notificaciones where evento = 'COTIZACION_PUBLICADA'
  ),
  'solicitudes_archivos_bucket_check', (
    select count(*) from pg_constraint where conname = 'solicitud_archivos_bucket_check'
  ),
  'solicitudes_archivos_tamano_check', (
    select count(*) from pg_constraint where conname = 'solicitud_archivos_tamano_check'
  )
) as resultado;
