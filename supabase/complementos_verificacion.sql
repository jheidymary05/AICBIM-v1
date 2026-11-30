-- ============================================================================
-- VERIFICACIÓN · PARTE 10 COMPLEMENTOS
-- Ejecutar después de supabase/complementos_parte10.sql
-- ============================================================================

begin;

do $$
declare
  t text;
  tablas text[] := array[
    'preferencias_notificacion', 'servicios_catalogo',
    'subcontratos', 'subcontrato_partidas',
    'subcontrato_valorizaciones', 'subcontrato_valorizacion_partidas',
    'cartas_fianza', 'carta_fianza_historial',
    'licencias_obra', 'actas_obra', 'observaciones_recepcion',
    'liquidaciones_obra', 'cierres_proyecto'
  ];
  vistas text[] := array[
    'vw_garantias_alertas', 'vw_licencias_obra_alertas', 'vw_dashboard_finanzas'
  ];
begin
  foreach t in array tablas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la tabla public.%', t;
    end if;
    if not exists (
      select 1 from pg_class c
      where c.oid = to_regclass('public.' || t) and c.relrowsecurity
    ) then
      raise exception 'La tabla public.% no tiene RLS activo', t;
    end if;
  end loop;

  foreach t in array vistas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la vista public.%', t;
    end if;
  end loop;
end $$;

do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'configuracion_empresa'
      and column_name = 'notificaciones_email_habilitadas'
  ) then raise exception 'Falta configuracion_empresa.notificaciones_email_habilitadas'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'notificaciones' and column_name = 'evento'
  ) then raise exception 'Falta notificaciones.evento'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'notificaciones' and column_name = 'por_correo'
  ) then raise exception 'Falta notificaciones.por_correo'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'notificaciones' and column_name = 'correo_enviado_en'
  ) then raise exception 'Falta notificaciones.correo_enviado_en'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'quotations' and column_name = 'servicio_id'
  ) then raise exception 'Falta quotations.servicio_id'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'quotations' and column_name = 'servicio_precio_referencial'
  ) then raise exception 'Falta quotations.servicio_precio_referencial'; end if;

  if not exists (
    select 1 from pg_trigger where tgname = 'congelar_servicio_cotizacion'
  ) then raise exception 'Falta el trigger congelar_servicio_cotizacion'; end if;

  if not exists (
    select 1 from pg_trigger where tgname = 'registrar_historial_carta_fianza'
  ) then raise exception 'Falta el trigger registrar_historial_carta_fianza'; end if;

  if not exists (
    select 1 from pg_trigger where tgname = 'validar_liquidacion_obra'
  ) then raise exception 'Falta el trigger validar_liquidacion_obra'; end if;

  if not exists (
    select 1 from storage.buckets where id = 'contracts'
  ) then
    raise exception 'Falta el bucket privado contracts para los PDF de cartas fianza. Ejecuta supabase/contracts_storage.sql';
  end if;
end $$;

do $$
begin
  if to_regprocedure('public.notificar_evento(text,text,text,text,text,text[],uuid)') is null then
    raise exception 'Falta public.notificar_evento(...)';
  end if;
  if to_regprocedure('public.marcar_todas_notificaciones_leidas()') is null then
    raise exception 'Falta public.marcar_todas_notificaciones_leidas()';
  end if;
  if to_regprocedure('public.guardar_preferencia_notificacion(text,boolean,boolean)') is null then
    raise exception 'Falta public.guardar_preferencia_notificacion(...)';
  end if;
  if to_regprocedure('public.recalcular_valorizacion_subcontrato(bigint)') is null then
    raise exception 'Falta public.recalcular_valorizacion_subcontrato(bigint)';
  end if;
  if to_regprocedure('public.aprobar_valorizacion_subcontrato(bigint)') is null then
    raise exception 'Falta public.aprobar_valorizacion_subcontrato(bigint)';
  end if;
  if to_regprocedure('public.cerrar_obra(bigint,uuid)') is null then
    raise exception 'Falta public.cerrar_obra(bigint,uuid)';
  end if;
  if to_regprocedure('public.cerrar_proyecto(bigint)') is null then
    raise exception 'Falta public.cerrar_proyecto(bigint)';
  end if;
  if to_regprocedure('public.generar_alertas_parte10()') is null then
    raise exception 'Falta public.generar_alertas_parte10()';
  end if;
end $$;

select jsonb_build_object(
  'tablas', 13,
  'vistas', 3,
  'bucket_contracts', exists (select 1 from storage.buckets where id = 'contracts'),
  'funciones', 8,
  'estado', 'OK'
) as verificacion_complementos;

commit;
