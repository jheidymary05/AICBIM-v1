-- ============================================================================
-- VERIFICACIÓN · CORRECCIONES DEL DOCUMENTO C1-C22
-- Ejecutar después de supabase/correcciones_documento.sql
-- ============================================================================

begin;

do $$
declare
  t text;
  tablas text[] := array[
    'obras', 'centros_costo', 'cotizacion_items',
    'documentos_requeridos', 'publicaciones_pendientes'
  ];
  vistas text[] := array[
    'vw_dashboard_finanzas', 'vw_rentabilidad_centro_costo'
  ];
begin
  foreach t in array tablas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la tabla public.%', t;
    end if;
  end loop;

  foreach t in array vistas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la vista public.%', t;
    end if;
  end loop;
end $$;

-- C1: solo las tablas sincronizables creadas por C1 deben generar el UUID en el dispositivo.
do $$
declare
  t text;
begin
  foreach t in array array['cotizacion_items'] loop
    if to_regclass('public.' || t) is not null then
      if exists (
        select 1
        from information_schema.columns
        where table_schema = 'public'
          and table_name = t
          and column_name = 'id'
          and column_default is not null
      ) then
        raise exception 'public.%.id conserva un default; el UUID debe generarse en el dispositivo', t;
      end if;
    end if;
  end loop;
end $$;

-- C2/C3/C4: columnas de línea de negocio, modalidad y compatibilidad.
do $$
declare
  r record;
begin
  for r in
    select *
    from (values
      ('clients', 'linea_negocio'),
      ('contracts', 'linea_negocio'),
      ('contracts', 'modalidad'),
      ('quotations', 'tipo'),
      ('quotations', 'estado_comercial'),
      ('quotations', 'fecha_vencimiento_comercial'),
      ('quotations', 'version_comercial'),
      ('quotations', 'servicio_detraccion_id'),
      ('projects', 'linea_negocio'),
      ('projects', 'tipo'),
      ('obras', 'proyecto_id'),
      ('obras', 'estado'),
      ('centros_costo', 'tipo'),
      ('centros_costo', 'ref_id')
    ) as x(tabla, columna)
  loop
    if not exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = r.tabla
        and column_name = r.columna
    ) then
      raise exception 'Falta la columna public.%.%', r.tabla, r.columna;
    end if;
  end loop;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.projects'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%alquiler%'
      and pg_get_constraintdef(oid) ilike '%mixto%'
  ) then
    raise exception 'projects.service_line no acepta alquiler/mixto';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.quotations'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%alquiler%'
      and pg_get_constraintdef(oid) ilike '%mixto%'
  ) then
    raise exception 'quotations.service_line no acepta alquiler/mixto';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.contracts'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%ALQUILER%'
  ) then
    raise exception 'contracts.modalidad no acepta ALQUILER';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.servicios_catalogo'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%ALQUILER%'
  ) then
    raise exception 'servicios_catalogo.linea_negocio no acepta ALQUILER';
  end if;
end $$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'preparar_contrato_linea', 'preparar_cotizacion_linea',
    'sync_proyecto_estado', 'trg_validar_aprobacion'
  ] loop
    if not exists (
      select 1 from pg_trigger
      where tgname = t and not tgisinternal
    ) then
      raise exception 'Falta el trigger %', t;
    end if;
  end loop;
end $$;

-- C5: centros de costo y obra hija.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.obras'::regclass
      and contype = 'u'
      and pg_get_constraintdef(oid) ilike '%proyecto_id%'
  ) then
    raise exception 'obras.proyecto_id debe ser único (máximo una obra por proyecto)';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.centros_costo'::regclass
      and contype = 'u'
      and pg_get_constraintdef(oid) ilike '%tipo%'
      and pg_get_constraintdef(oid) ilike '%ref_id%'
  ) then
    raise exception 'centros_costo debe tener unicidad (tipo, ref_id)';
  end if;
end $$;

-- C6: revisión técnica.
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'tipos_documento_config'
      and column_name = 'revisor_previo_rol'
  ) then raise exception 'Falta tipos_documento_config.revisor_previo_rol'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'aprobaciones'
      and column_name = 'revision_tecnica_por'
  ) then raise exception 'Falta aprobaciones.revision_tecnica_por'; end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.aprobaciones'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%REVISION_TECNICA%'
  ) then raise exception 'aprobaciones.estado no acepta REVISION_TECNICA'; end if;
end $$;

-- C7: cola de publicación offline.
do $$
begin
  if to_regprocedure('public.sincronizar_aprobacion_offline(uuid,integer,text,text,jsonb,jsonb,uuid)') is null then
    raise exception 'Falta public.sincronizar_aprobacion_offline(...)';
  end if;

  if position('CONFLICTO' in pg_get_functiondef('public.sincronizar_aprobacion_offline(uuid,integer,text,text,jsonb,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'sincronizar_aprobacion_offline no devuelve CONFLICTO ante versión desactualizada';
  end if;

  if to_regprocedure('public.procesar_publicaciones_pendientes()') is null then
    raise exception 'Falta public.procesar_publicaciones_pendientes()';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'publicaciones_pendientes'
      and column_name = 'estado'
  ) then raise exception 'Falta publicaciones_pendientes.estado'; end if;
end $$;

-- C9: facturación, conformidad y detracción.
do $$
declare
  r record;
begin
  for r in
    select *
    from (values
      ('comprobantes', 'aprobado_ger_en'),
      ('comprobantes', 'origen_aprobado_en'),
      ('comprobantes', 'conformidad_cliente'),
      ('comprobantes', 'conformidad_registrada_en'),
      ('comprobante_items', 'detraccion_tipo_id'),
      ('comprobante_items', 'detraccion_pct'),
      ('comprobante_items', 'detraccion_monto'),
      ('payment_milestones', 'aprobado_ger_en'),
      ('payment_milestones', 'conformidad_cliente'),
      ('valorizaciones', 'conformidad_registrada_en')
    ) as x(tabla, columna)
  loop
    if not exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = r.tabla
        and column_name = r.columna
    ) then
      raise exception 'Falta la columna public.%.%', r.tabla, r.columna;
    end if;
  end loop;
end $$;

do $$
begin
  if to_regprocedure('public.validar_detraccion_item()') is null then
    raise exception 'Falta public.validar_detraccion_item()';
  end if;
  if position('deleted_at' in pg_get_functiondef('public.validar_detraccion_item()'::regprocedure)) > 0 then
    raise exception 'validar_detraccion_item referencia comprobante_items.deleted_at, columna inexistente';
  end if;

  if to_regprocedure('public.validar_comprobante_origen()') is null then
    raise exception 'Falta public.validar_comprobante_origen()';
  end if;
  if position('cliente_estado is distinct from ''CONFORME''' in pg_get_functiondef('public.validar_comprobante_origen()'::regprocedure)) = 0 then
    raise exception 'validar_comprobante_origen no exige cliente_estado = CONFORME';
  end if;
  if position('VENTA_DIRECTA' in pg_get_functiondef('public.validar_comprobante_origen()'::regprocedure)) = 0 then
    raise exception 'validar_comprobante_origen no valida VENTA_DIRECTA';
  end if;
end $$;

-- C10/C11: matriz de permisos.
do $$
begin
  if not exists (
    select 1 from public.rol_permiso
    where rol_codigo = 'GER' and permiso_codigo = 'costo.leer'
  ) then raise exception 'GER no tiene costo.leer'; end if;

  if not exists (
    select 1 from public.rol_permiso
    where rol_codigo = 'ADM' and permiso_codigo = 'costo.leer'
  ) then raise exception 'ADM no tiene costo.leer'; end if;

  if exists (
    select 1 from public.rol_permiso
    where rol_codigo = 'GER'
      and permiso_codigo in ('cliente.aprobar', 'maquinaria.aprobar')
  ) then raise exception 'GER conserva aprobación de datos maestros'; end if;

  if exists (
    select 1 from public.rol_permiso
    where rol_codigo = 'ING' and permiso_codigo = 'personal.leer'
  ) then raise exception 'ING conserva personal.leer'; end if;
end $$;

-- C14: estados del equipo.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.maquinaria'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%AVERIADO%'
  ) then raise exception 'maquinaria.estado no acepta AVERIADO'; end if;

  if not exists (
    select 1 from pg_trigger
    where tgname = 'preservar_estado_equipo_averiado' and not tgisinternal
  ) then raise exception 'Falta el trigger preservar_estado_equipo_averiado'; end if;
end $$;

-- C15: documentos obligatorios por clase de equipo.
do $$
begin
  if not exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and tablename = 'documentos_requeridos'
      and indexdef ilike '%unique%'
      and indexdef ilike '%coalesce%'
  ) then
    raise exception 'Falta el índice único con coalesce en documentos_requeridos';
  end if;

  if (select count(*) from public.documentos_requeridos where activo) < 9 then
    raise exception 'El seed de documentos_requeridos está incompleto';
  end if;

  if not exists (
    select 1 from pg_trigger
    where tgname = 'validar_asignacion_equipo' and not tgisinternal
  ) then raise exception 'Falta el trigger validar_asignacion_equipo'; end if;
end $$;

-- C16: estados comerciales de cotizaciones.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.quotations'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%VENCIDA%'
  ) then raise exception 'quotations.estado_comercial no acepta VENCIDA'; end if;

  if to_regprocedure('public.marcar_cotizaciones_vencidas()') is null then
    raise exception 'Falta public.marcar_cotizaciones_vencidas()';
  end if;

  if not exists (
    select 1 from pg_trigger
    where tgname = 'marcar_cotizacion_enviada' and not tgisinternal
  ) then raise exception 'Falta el trigger marcar_cotizacion_enviada'; end if;
end $$;

-- C17: vínculo usuario interno -> trabajador.
do $$
begin
  if to_regclass('public.trabajadores') is not null then
    if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'staff_profiles'
        and column_name = 'trabajador_id'
    ) then raise exception 'Falta staff_profiles.trabajador_id'; end if;
  end if;
end $$;

-- C18: precisión de dinero y cantidades.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'comprobantes'
      and column_name = 'tipo_cambio'
      and (numeric_precision is distinct from 14 or numeric_scale is distinct from 4)
  ) then raise exception 'comprobantes.tipo_cambio no es numeric(14,4)'; end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'cotizacion_items'
      and column_name = 'precio_unitario'
      and (numeric_precision is distinct from 14 or numeric_scale is distinct from 4)
  ) then raise exception 'cotizacion_items.precio_unitario no es numeric(14,4)'; end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'cotizacion_items'
      and column_name = 'cantidad'
      and (numeric_precision is distinct from 14 or numeric_scale is distinct from 4)
  ) then raise exception 'cotizacion_items.cantidad no es numeric(14,4)'; end if;
end $$;

-- C20: dashboard de gerencia y orden estable de columnas.
do $$
declare
  v_orden text[];
  v_esperado text[] := array[
    'aprobaciones_pendientes', 'obras_atrasadas', 'cobros_mes', 'pagos_mes',
    'cxc_vencidas', 'equipos_disponibles', 'documentos_por_vencer',
    'comprobantes_por_emitir', 'garantias_por_vencer'
  ];
  i integer;
begin
  select array_agg(column_name order by ordinal_position)
  into v_orden
  from information_schema.columns
  where table_schema = 'public' and table_name = 'vw_dashboard_finanzas';

  if v_orden is null then
    raise exception 'No se pudo leer la estructura de vw_dashboard_finanzas';
  end if;

  for i in 1..array_length(v_esperado, 1) loop
    if v_orden[i] is distinct from v_esperado[i] then
      raise exception 'vw_dashboard_finanzas: se esperaba % en la posición %, se encontró %',
        v_esperado[i], i, coalesce(v_orden[i], 'NULL');
    end if;
  end loop;

  if not ('flujo_caja_mes' = any(v_orden)) then
    raise exception 'vw_dashboard_finanzas no expone flujo_caja_mes';
  end if;
  if not ('equipos_parados_averiados' = any(v_orden)) then
    raise exception 'vw_dashboard_finanzas no expone equipos_parados_averiados';
  end if;
  if not ('rentabilidad_centro_costo' = any(v_orden)) then
    raise exception 'vw_dashboard_finanzas no expone rentabilidad_centro_costo';
  end if;
end $$;

-- C21: detracción congelada en cotizaciones.
do $$
begin
  if not exists (
    select 1 from pg_trigger
    where tgname = 'congelar_servicio_cotizacion' and not tgisinternal
  ) then raise exception 'Falta el trigger congelar_servicio_cotizacion'; end if;
end $$;

-- C2/C4: creación de obra desde contrato y aprobación de cotización.
do $$
begin
  if to_regprocedure('public.crear_obra_para_proyecto(bigint)') is null then
    raise exception 'Falta public.crear_obra_para_proyecto(bigint)';
  end if;
  if to_regprocedure('public.crear_obra_desde_contrato(uuid,text,date,integer,numeric)') is null then
    raise exception 'Falta public.crear_obra_desde_contrato(...)';
  end if;
  if to_regprocedure('public.approve_quotation(uuid,text,text,text)') is null then
    raise exception 'Falta public.approve_quotation(...)';
  end if;
  if to_regprocedure('public.aprobar_aprobacion(uuid,text,jsonb,jsonb,uuid)') is null then
    raise exception 'Falta public.aprobar_aprobacion(...)';
  end if;
  if to_regprocedure('public.revisar_aprobacion_tecnica(uuid,boolean,text)') is null then
    raise exception 'Falta public.revisar_aprobacion_tecnica(...)';
  end if;
  if to_regprocedure('public.registrar_conformidad_cliente(text,text,boolean,text)') is null then
    raise exception 'Falta public.registrar_conformidad_cliente(...)';
  end if;
  if to_regprocedure('public.aprobar_hito_ger(uuid)') is null then
    raise exception 'Falta public.aprobar_hito_ger(uuid)';
  end if;
  if to_regprocedure('public.aprobar_comprobante_ger(uuid)') is null then
    raise exception 'Falta public.aprobar_comprobante_ger(uuid)';
  end if;
  if to_regprocedure('public.reportar_falla_equipo(uuid,text,bigint)') is null then
    raise exception 'Falta public.reportar_falla_equipo(...)';
  end if;
  if to_regprocedure('public.centro_costo_id(text,text)') is null then
    raise exception 'Falta public.centro_costo_id(text,text)';
  end if;
end $$;

select jsonb_build_object(
  'tablas', 5,
  'vistas', 2,
  'funciones', 15,
  'triggers', 8,
  'estado', 'OK'
) as verificacion_correcciones;

commit;
