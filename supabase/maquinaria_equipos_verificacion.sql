-- ============================================================================
-- PARTE 6 · VERIFICACIÓN EN SUPABASE
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. supabase/maquinaria_equipos.sql
--   6. este archivo
--
-- Este script NO modifica datos. Confirma tablas, columnas, funciones,
-- triggers, RLS, vistas, bucket, seed de detracción y consistencia básica.
-- ============================================================================

-- ================================================================
-- A. PREFLIGHT: DEPENDENCIAS
-- ================================================================
select 'Tabla projects' as requisito,
       case when to_regclass('public.projects') is not null then 'OK' else 'FALTA' end as estado
union all
select 'Tabla clients',
       case when to_regclass('public.clients') is not null then 'OK' else 'FALTA' end
union all
select 'Tabla staff_profiles',
       case when to_regclass('public.staff_profiles') is not null then 'OK' else 'FALTA' end
union all
select 'Tabla maquinaria (Parte 5)',
       case when to_regclass('public.maquinaria') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla trabajadores (Parte 5)',
       case when to_regclass('public.trabajadores') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla presupuesto_partidas (Parte 5)',
       case when to_regclass('public.presupuesto_partidas') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla aprobaciones',
       case when to_regclass('public.aprobaciones') is not null then 'OK' else 'FALTA: ejecutar roles_permisos_aprobacion.sql' end
union all
select 'Tabla auditoria',
       case when to_regclass('public.auditoria') is not null then 'OK' else 'FALTA: ejecutar configuracion_sync.sql' end
union all
select 'Función crear_aprobacion(text,text,text,bigint)',
       case when to_regprocedure('public.crear_aprobacion(text,text,text,bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función enviar_aprobacion(uuid)',
       case when to_regprocedure('public.enviar_aprobacion(uuid)') is not null then 'OK' else 'FALTA' end
union all
select 'Función touch_sync_row()',
       case when to_regprocedure('public.touch_sync_row()') is not null then 'OK' else 'FALTA' end
union all
select 'Función audit_trigger()',
       case when to_regprocedure('public.audit_trigger()') is not null then 'OK' else 'FALTA' end
union all
select 'Función puede_ejecutar_obra(bigint)',
       case when to_regprocedure('public.puede_ejecutar_obra(bigint)') is not null then 'OK' else 'FALTA' end
order by requisito;

-- ================================================================
-- B. TABLAS, COLUMNAS Y FUNCIONES DE LA PARTE 6
-- ================================================================
select 'Tabla ' || v.table_name as objeto,
       case when to_regclass('public.' || v.table_name) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('proveedores'), ('equipo_documentos'), ('asignacion_equipo'),
  ('partes_maquinaria'), ('combustible_movimientos'), ('planes_mantenimiento'),
  ('ordenes_trabajo'), ('orden_trabajo_repuestos'), ('orden_trabajo_mano_obra'),
  ('costos_obra'), ('cuentas_por_pagar'), ('eventos_modulo'),
  ('cotizaciones_alquiler'), ('cotizacion_alquiler_items'),
  ('valorizaciones_alquiler'), ('valorizacion_alquiler_detalle'),
  ('facturas_alquiler')
) as v(table_name)
order by objeto;

select v.table_name, v.column_name,
       case when c.column_name is not null then 'OK' else 'FALTA' end as estado
from (values
  ('maquinaria', 'codigo_interno'),
  ('maquinaria', 'clase'),
  ('maquinaria', 'anio'),
  ('maquinaria', 'serie_chasis'),
  ('maquinaria', 'placa'),
  ('maquinaria', 'foto_paths'),
  ('maquinaria', 'propiedad'),
  ('maquinaria', 'proveedor_id'),
  ('maquinaria', 'valor_adquisicion'),
  ('maquinaria', 'vida_util'),
  ('maquinaria', 'tipo_medidor'),
  ('maquinaria', 'lectura_actual'),
  ('maquinaria', 'ubicacion_actual'),
  ('maquinaria', 'obra_actual_id'),
  ('maquinaria', 'tarifa_interna_hora'),
  ('maquinaria', 'tarifa_comercial_hora'),
  ('maquinaria', 'tarifa_comercial_dia'),
  ('maquinaria', 'costo_operador_hora'),
  ('maquinaria', 'costo_combustible_hora'),
  ('maquinaria', 'costo_mantenimiento_hora'),
  ('maquinaria', 'costo_depreciacion_hora'),
  ('trabajadores', 'es_operador'),
  ('trabajadores', 'licencia_conducir'),
  ('trabajadores', 'licencia_categoria'),
  ('trabajadores', 'licencia_vigente_hasta'),
  ('trabajadores', 'proveedor_id'),
  ('equipo_documentos', 'obligatorio'),
  ('asignacion_equipo', 'modalidad'),
  ('asignacion_equipo', 'forzado_por_gerencia'),
  ('asignacion_equipo', 'motivo_forzado'),
  ('partes_maquinaria', 'estado'),
  ('partes_maquinaria', 'aprobacion_id'),
  ('partes_maquinaria', 'alerta_horometro'),
  ('partes_maquinaria', 'modalidad'),
  ('partes_maquinaria', 'cliente_id'),
  ('partes_maquinaria', 'es_facturable'),
  ('partes_maquinaria', 'costo_total'),
  ('partes_maquinaria', 'monto_facturable'),
  ('partes_maquinaria', 'centro_costo_id'),
  ('valorizaciones_alquiler', 'detraccion_pct'),
  ('valorizaciones_alquiler', 'detraccion_monto'),
  ('facturas_alquiler', 'detraccion_monto'),
  ('facturas_alquiler', 'neto_pagar'),
  ('parametros', 'desviacion_combustible_pct')
) as v(table_name, column_name)
left join information_schema.columns c
  on c.table_schema = 'public'
 and c.table_name = v.table_name
 and c.column_name = v.column_name
order by v.table_name, v.column_name;

select 'Columna sync ' || v.column_name as objeto,
       case when count(c.column_name) = 16 then 'OK' else 'FALTA en ' || (16 - count(c.column_name))::text || ' tablas' end as estado
from (values
  ('created_at'), ('created_by'), ('updated_at'), ('updated_by'),
  ('deleted_at'), ('device_id'), ('sync_status'), ('version')
) as v(column_name)
left join information_schema.columns c
  on c.table_schema = 'public'
 and c.column_name = v.column_name
 and c.table_name in (
   'proveedores', 'equipo_documentos', 'asignacion_equipo', 'partes_maquinaria',
   'combustible_movimientos', 'planes_mantenimiento', 'ordenes_trabajo',
   'orden_trabajo_repuestos', 'orden_trabajo_mano_obra', 'costos_obra',
   'cuentas_por_pagar', 'cotizaciones_alquiler', 'cotizacion_alquiler_items',
   'valorizaciones_alquiler', 'valorizacion_alquiler_detalle', 'facturas_alquiler'
 )
group by v.column_name
order by objeto;

select v.signature,
       case when to_regprocedure(v.signature) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('public.preparar_maquinaria()'),
  ('public.validar_asignacion_equipo()'),
  ('public.aplicar_asignacion_equipo()'),
  ('public.numerar_parte_maquinaria()'),
  ('public.preparar_parte_maquinaria()'),
  ('public.proteger_parte_maquinaria()'),
  ('public.enviar_parte_maquinaria_aprobacion(uuid)'),
  ('public.maquinaria_sync_aprobacion()'),
  ('public.aplicar_parte_maquinaria_aprobado()'),
  ('public.validar_combustible()'),
  ('public.registrar_costo_combustible()'),
  ('public.preparar_plan_mantenimiento()'),
  ('public.recalcular_orden_trabajo(uuid)'),
  ('public.preparar_orden_trabajo()'),
  ('public.recalcular_orden_desde_detalle()'),
  ('public.aplicar_orden_trabajo()'),
  ('public.recalcular_cotizacion_alquiler(uuid)'),
  ('public.recalcular_cotizacion_desde_item()'),
  ('public.generar_valorizacion_alquiler(uuid,date,date)'),
  ('public.emitir_factura_alquiler(bigint,text,text)'),
  ('public.puede_ver_maquinaria()'),
  ('public.puede_gestionar_maquinaria()'),
  ('public.puede_editar_parte_maquinaria(bigint)'),
  ('public.puede_gestionar_alquileres()')
) as v(signature)
order by v.signature;

-- ================================================================
-- C. TRIGGERS ESPERADOS
-- ================================================================
select v.table_name || '.' || v.trigger_name as trigger,
       case when exists (
         select 1
         from pg_trigger t
         join pg_class c on c.oid = t.tgrelid
         join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'public'
           and c.relname = v.table_name
           and t.tgname = v.trigger_name
           and not t.tgisinternal
       ) then 'OK' else 'FALTA' end as estado
from (values
  ('maquinaria', 'preparar_maquinaria'),
  ('asignacion_equipo', 'validar_asignacion_equipo'),
  ('asignacion_equipo', 'aplicar_asignacion_equipo'),
  ('partes_maquinaria', 'numerar_parte_maquinaria'),
  ('partes_maquinaria', 'preparar_parte_maquinaria'),
  ('partes_maquinaria', 'proteger_parte_maquinaria'),
  ('partes_maquinaria', 'aplicar_parte_maquinaria_aprobado'),
  ('aprobaciones', 'maquinaria_sync_aprobacion'),
  ('combustible_movimientos', 'validar_combustible'),
  ('combustible_movimientos', 'registrar_costo_combustible'),
  ('planes_mantenimiento', 'preparar_plan_mantenimiento'),
  ('ordenes_trabajo', 'preparar_orden_trabajo'),
  ('ordenes_trabajo', 'aplicar_orden_trabajo'),
  ('orden_trabajo_repuestos', 'recalcular_repuestos_orden'),
  ('orden_trabajo_mano_obra', 'recalcular_mano_obra_orden'),
  ('cotizacion_alquiler_items', 'recalcular_cotizacion_desde_item')
) as v(table_name, trigger_name)
order by trigger;

-- ================================================================
-- D. RLS Y POLÍTICAS
-- ================================================================
select c.relname as tabla,
       case when c.relrowsecurity then 'OK' else 'FALTA' end as rls,
       count(p.policyname) as politicas
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
left join pg_policies p
  on p.schemaname = 'public'
 and p.tablename = c.relname
where n.nspname = 'public'
  and c.relname in (
    'proveedores', 'equipo_documentos', 'asignacion_equipo',
    'partes_maquinaria', 'combustible_movimientos', 'planes_mantenimiento',
    'ordenes_trabajo', 'orden_trabajo_repuestos', 'orden_trabajo_mano_obra',
    'costos_obra', 'cuentas_por_pagar', 'eventos_modulo',
    'cotizaciones_alquiler', 'cotizacion_alquiler_items',
    'valorizaciones_alquiler', 'valorizacion_alquiler_detalle',
    'facturas_alquiler'
  )
group by c.relname, c.relrowsecurity
order by c.relname;

-- ================================================================
-- E. VISTAS, BUCKET Y SEED
-- ================================================================
select 'Vista vw_flota_resumen' as objeto,
       case when to_regclass('public.vw_flota_resumen') is not null then 'OK' else 'FALTA' end as estado
union all
select 'Vista vw_flota_calendario',
       case when to_regclass('public.vw_flota_calendario') is not null then 'OK' else 'FALTA' end
union all
select 'Vista vw_documentos_equipo_alertas',
       case when to_regclass('public.vw_documentos_equipo_alertas') is not null then 'OK' else 'FALTA' end
union all
select 'Vista vw_mantenimiento_alertas',
       case when to_regclass('public.vw_mantenimiento_alertas') is not null then 'OK' else 'FALTA' end
union all
select 'Vista vw_combustible_rendimiento',
       case when to_regclass('public.vw_combustible_rendimiento') is not null then 'OK' else 'FALTA' end
union all
select 'Vista vw_alquiler_facturable',
       case when to_regclass('public.vw_alquiler_facturable') is not null then 'OK' else 'FALTA' end
union all
select 'Vista vw_equipo_costos',
       case when to_regclass('public.vw_equipo_costos') is not null then 'OK' else 'FALTA' end
union all
select 'Bucket maquinaria',
       case when exists (select 1 from storage.buckets where id = 'maquinaria') then 'OK' else 'FALTA' end
union all
select 'Detracción ARRENDAMIENTO_BIENES',
       case when exists (
         select 1 from public.detraccion_tipos
         where codigo = 'ARRENDAMIENTO_BIENES'
           and activo
           and porcentaje = 0.1000
       ) then 'OK' else 'FALTA' end;

-- ================================================================
-- F. CONSISTENCIA BÁSICA
-- ================================================================
select 'Asignaciones cruzadas' as control,
       count(*) as hallazgos
from public.asignacion_equipo a
join public.asignacion_equipo b
  on b.equipo_id = a.equipo_id
 and b.id > a.id
 and b.estado <> 'CANCELADA'
 and a.estado <> 'CANCELADA'
 and daterange(a.fecha_inicio, coalesce(a.fecha_fin_real, a.fecha_fin_prevista), '[]')
     && daterange(b.fecha_inicio, coalesce(b.fecha_fin_real, b.fecha_fin_prevista), '[]');

select 'Partes con horas inválidas' as control,
       count(*) as hallazgos
from public.partes_maquinaria
where horas_trabajadas <= 0
   or horas_trabajadas > 24
   or horas_trabajadas + horas_espera + horas_paradas_falla > 24
   or horometro_final <= horometro_inicial;

select 'Partes aprobados sin costo' as control,
       count(*) as hallazgos
from public.partes_maquinaria
where estado = 'APROBADO'
  and obra_id is not null
  and costo_total > 0
  and not exists (
    select 1 from public.costos_obra c
    where c.origen = 'PARTE_MAQUINARIA' and c.origen_id = partes_maquinaria.id::text
  );

select 'Documentos obligatorios vencidos' as control,
       count(*) as hallazgos
from public.equipo_documentos
where deleted_at is null
  and obligatorio
  and fecha_vencimiento is not null
  and fecha_vencimiento < current_date;

select 'Facturas con detracción incorrecta' as control,
       count(*) as hallazgos
from public.facturas_alquiler f
where f.detraccion_pct <> 0.1000
   or (f.subtotal >= 700 and f.detraccion_monto <> round(f.subtotal * 0.1000, 2))
   or (f.subtotal < 700 and f.detraccion_monto <> 0)
   or f.neto_pagar <> f.total - f.detraccion_monto;

select 'Valorizaciones de alquiler sin detalle' as control,
       count(*) as hallazgos
from public.valorizaciones_alquiler v
where v.estado <> 'ANULADA'
  and not exists (
    select 1 from public.valorizacion_alquiler_detalle d
    where d.valorizacion_id = v.id and d.deleted_at is null
  );
