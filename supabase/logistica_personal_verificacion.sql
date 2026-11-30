-- ============================================================================
-- PARTE 7 · VERIFICACIÓN EN SUPABASE
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. supabase/maquinaria_equipos.sql
--   6. supabase/logistica_personal.sql
--   7. este archivo
--
-- Este script NO modifica datos. Confirma tablas, columnas, funciones,
-- triggers, RLS, vistas, bucket y consistencia básica de stock, kardex,
-- órdenes de compra y tareos.
-- ============================================================================

-- ================================================================
-- A. PREFLIGHT: DEPENDENCIAS
-- ================================================================
select 'Tabla projects' as requisito,
       case when to_regclass('public.projects') is not null then 'OK' else 'FALTA' end as estado
union all
select 'Tabla staff_profiles',
       case when to_regclass('public.staff_profiles') is not null then 'OK' else 'FALTA' end
union all
select 'Tabla aprobaciones',
       case when to_regclass('public.aprobaciones') is not null then 'OK' else 'FALTA: ejecutar roles_permisos_aprobacion.sql' end
union all
select 'Tabla insumos (Parte 5)',
       case when to_regclass('public.insumos') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla trabajadores (Parte 5)',
       case when to_regclass('public.trabajadores') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla requerimientos (Parte 5)',
       case when to_regclass('public.requerimientos') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla epp_entregas (Parte 5)',
       case when to_regclass('public.epp_entregas') is not null then 'OK' else 'FALTA: ejecutar obras_civiles.sql' end
union all
select 'Tabla proveedores (Parte 6)',
       case when to_regclass('public.proveedores') is not null then 'OK' else 'FALTA: ejecutar maquinaria_equipos.sql' end
union all
select 'Tabla costos_obra (Parte 6)',
       case when to_regclass('public.costos_obra') is not null then 'OK' else 'FALTA: ejecutar maquinaria_equipos.sql' end
union all
select 'Tabla ordenes_trabajo (Parte 6)',
       case when to_regclass('public.ordenes_trabajo') is not null then 'OK' else 'FALTA: ejecutar maquinaria_equipos.sql' end
union all
select 'Tabla parametros',
       case when to_regclass('public.parametros') is not null then 'OK' else 'FALTA: ejecutar configuracion_sync.sql' end
union all
select 'Función crear_aprobacion(text,text,text,bigint)',
       case when to_regprocedure('public.crear_aprobacion(text,text,text,bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función enviar_aprobacion(uuid)',
       case when to_regprocedure('public.enviar_aprobacion(uuid)') is not null then 'OK' else 'FALTA' end
union all
select 'Función touch_sync_row()',
       case when to_regprocedure('public.touch_sync_row()') is not null then 'OK' else 'FALTA: ejecutar configuracion_sync.sql' end
union all
select 'Función audit_trigger()',
       case when to_regprocedure('public.audit_trigger()') is not null then 'OK' else 'FALTA' end
union all
select 'Función puede_ver_obra(bigint)',
       case when to_regprocedure('public.puede_ver_obra(bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función puede_ejecutar_obra(bigint)',
       case when to_regprocedure('public.puede_ejecutar_obra(bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función puede_crear_requerimiento(bigint)',
       case when to_regprocedure('public.puede_crear_requerimiento(bigint)') is not null then 'OK' else 'FALTA' end
order by requisito;

-- ================================================================
-- B. TABLAS, COLUMNAS Y FUNCIONES DE LA PARTE 7
-- ================================================================
select 'Tabla ' || v.table_name as objeto,
       case when to_regclass('public.' || v.table_name) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('proveedor_contactos'), ('proveedor_cuentas'), ('trabajador_certificaciones'),
  ('requerimiento_items'), ('cotizaciones_proveedor'), ('cotizacion_proveedor_items'),
  ('ordenes_compra'), ('orden_compra_items'), ('almacenes'), ('almacen_stock'),
  ('movimientos_almacen'), ('kardex_movimientos'), ('herramientas'),
  ('herramienta_entregas'), ('tareos'), ('tareo_detalle')
) as v(table_name)
order by objeto;

select v.table_name, v.column_name,
       case when c.column_name is not null then 'OK' else 'FALTA' end as estado
from (values
  ('proveedores', 'rubro'),
  ('proveedores', 'es_buen_contribuyente'),
  ('proveedores', 'es_agente_retencion'),
  ('proveedores', 'calificacion_puntualidad'),
  ('proveedores', 'calificacion_calidad'),
  ('trabajadores', 'tipo'),
  ('trabajadores', 'categoria'),
  ('trabajadores', 'tarifa_diaria'),
  ('trabajadores', 'tarifa_horaria'),
  ('trabajadores', 'sctr_vencimiento'),
  ('insumos', 'stock_minimo'),
  ('insumos', 'punto_pedido'),
  ('insumos', 'categoria'),
  ('requerimientos', 'justificacion'),
  ('requerimientos', 'monto_estimado'),
  ('epp_entregas', 'firma_path'),
  ('epp_entregas', 'fecha_reposicion'),
  ('epp_entregas', 'insumo_id'),
  ('epp_entregas', 'costo'),
  ('costos_obra', 'partida_id'),
  ('parametros', 'factor_hora_extra'),
  ('parametros', 'min_cotizaciones'),
  ('parametros', 'limite_cotizaciones_monto'),
  ('orden_trabajo_repuestos', 'insumo_id'),
  ('orden_trabajo_repuestos', 'movimiento_id'),
  ('requerimiento_items', 'centro_costo_id'),
  ('cotizaciones_proveedor', 'centro_costo_id'),
  ('ordenes_compra', 'aprobacion_id'),
  ('ordenes_compra', 'aprobado_por'),
  ('ordenes_compra', 'aprobado_en'),
  ('ordenes_compra', 'centro_costo_id'),
  ('almacenes', 'centro_costo_id'),
  ('almacen_stock', 'costo_promedio'),
  ('almacen_stock', 'valor_total'),
  ('movimientos_almacen', 'centro_costo_id'),
  ('movimientos_almacen', 'orden_trabajo_id'),
  ('movimientos_almacen', 'orden_compra_id'),
  ('kardex_movimientos', 'saldo_cantidad'),
  ('kardex_movimientos', 'saldo_costo_promedio'),
  ('herramienta_entregas', 'centro_costo_id'),
  ('tareos', 'aprobacion_id'),
  ('tareos', 'aprobado_por'),
  ('tareos', 'aprobado_en'),
  ('tareos', 'costo_total'),
  ('tareos', 'centro_costo_id'),
  ('tareo_detalle', 'costo_hora'),
  ('tareo_detalle', 'costo_total'),
  ('tareo_detalle', 'centro_costo_id')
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
   'proveedor_contactos', 'proveedor_cuentas', 'trabajador_certificaciones',
   'requerimiento_items', 'cotizaciones_proveedor', 'cotizacion_proveedor_items',
   'ordenes_compra', 'orden_compra_items', 'almacenes', 'almacen_stock',
   'movimientos_almacen', 'kardex_movimientos', 'herramientas',
   'herramienta_entregas', 'tareos', 'tareo_detalle'
 )
group by v.column_name
order by objeto;

select v.signature,
       case when to_regprocedure(v.signature) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('public.preparar_requerimiento_item()'),
  ('public.preparar_cotizacion_proveedor()'),
  ('public.preparar_orden_compra()'),
  ('public.preparar_orden_compra_item()'),
  ('public.crear_almacen_obra()'),
  ('public.aplicar_entrega_herramienta()'),
  ('public.preparar_tareo()'),
  ('public.preparar_tareo_detalle()'),
  ('public.recalcular_tareo(uuid)'),
  ('public.recalcular_tareo_desde_detalle()'),
  ('public.aplicar_tareo_aprobado()'),
  ('public.preparar_movimiento_almacen()'),
  ('public.aplicar_movimiento_almacen()'),
  ('public.puede_gestionar_catalogo_obras()'),
  ('public.puede_ver_logistica()'),
  ('public.puede_gestionar_logistica()'),
  ('public.puede_editar_tareo(bigint)'),
  ('public.puede_gestionar_personal()'),
  ('public.enviar_requerimiento_aprobacion(uuid)'),
  ('public.enviar_orden_compra_aprobacion(uuid)'),
  ('public.enviar_tareo_aprobacion(uuid)'),
  ('public.crear_orden_compra(uuid,uuid,text,date,text)'),
  ('public.recibir_orden_compra(uuid,uuid,date)'),
  ('public.registrar_movimiento_almacen(text,uuid,uuid,uuid,numeric,numeric,date,uuid,bigint,uuid,text,text)'),
  ('public.logistica_personal_sync_aprobacion()')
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
  ('requerimiento_items', 'preparar_requerimiento_item'),
  ('cotizaciones_proveedor', 'preparar_cotizacion_proveedor'),
  ('ordenes_compra', 'preparar_orden_compra'),
  ('orden_compra_items', 'preparar_orden_compra_item'),
  ('projects', 'crear_almacen_obra'),
  ('herramienta_entregas', 'aplicar_entrega_herramienta'),
  ('tareos', 'preparar_tareo'),
  ('tareos', 'aplicar_tareo_aprobado'),
  ('tareo_detalle', 'preparar_tareo_detalle'),
  ('tareo_detalle', 'recalcular_tareo_detalle'),
  ('movimientos_almacen', 'preparar_movimiento_almacen'),
  ('movimientos_almacen', 'aplicar_movimiento_almacen'),
  ('aprobaciones', 'logistica_personal_sync_aprobacion')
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
    'proveedor_contactos', 'proveedor_cuentas', 'trabajador_certificaciones',
    'requerimiento_items', 'cotizaciones_proveedor', 'cotizacion_proveedor_items',
    'ordenes_compra', 'orden_compra_items', 'almacenes', 'almacen_stock',
    'movimientos_almacen', 'kardex_movimientos', 'herramientas',
    'herramienta_entregas', 'tareos', 'tareo_detalle'
  )
group by c.relname, c.relrowsecurity
order by c.relname;

select v.policyname,
       case when exists (
         select 1 from pg_policies p
         where p.schemaname = 'public' and p.policyname = v.policyname
       ) then 'OK' else 'FALTA' end as estado
from (values
  ('proveedores_select'), ('proveedores_write'),
  ('proveedor_contactos_select'), ('proveedor_contactos_write'),
  ('proveedor_cuentas_select'), ('proveedor_cuentas_write'),
  ('trabajador_certificaciones_select'), ('trabajador_certificaciones_write'),
  ('requerimiento_items_select'), ('requerimiento_items_write'),
  ('cotizaciones_proveedor_select'), ('cotizaciones_proveedor_write'),
  ('cotizacion_proveedor_items_select'), ('cotizacion_proveedor_items_write'),
  ('ordenes_compra_select'), ('ordenes_compra_write'),
  ('orden_compra_items_select'), ('orden_compra_items_write'),
  ('almacenes_select'), ('almacenes_write'),
  ('almacen_stock_select'),
  ('movimientos_almacen_select'), ('movimientos_almacen_write'),
  ('kardex_movimientos_select'),
  ('herramientas_select'), ('herramientas_write'),
  ('herramienta_entregas_select'), ('herramienta_entregas_write'),
  ('tareos_select'), ('tareos_insert'), ('tareos_update'), ('tareos_delete'),
  ('tareo_detalle_select'), ('tareo_detalle_write'),
  ('logistica_storage_select'), ('logistica_storage_insert'),
  ('logistica_storage_update'), ('logistica_storage_delete')
) as v(policyname)
order by v.policyname;

-- ================================================================
-- E. VISTAS, BUCKET Y DATOS BASE
-- ================================================================
select 'Vista ' || v.view_name as objeto,
       case when to_regclass('public.' || v.view_name) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('vw_requerimientos_resumen'), ('vw_cotizaciones_comparativo'),
  ('vw_ordenes_compra_resumen'), ('vw_almacen_stock'), ('vw_kardex'),
  ('vw_stock_minimo'), ('vw_personal_alertas'), ('vw_tareo_resumen'),
  ('vw_epp_alertas'), ('vw_herramientas_entregadas')
) as v(view_name)
order by objeto;

select 'Bucket logistica' as objeto,
       case when exists (select 1 from storage.buckets where id = 'logistica') then 'OK' else 'FALTA' end as estado
union all
select 'Almacén central',
       case when exists (select 1 from public.almacenes where codigo = 'ALM-CENTRAL') then 'OK' else 'FALTA' end
union all
select 'Almacén por obra',
       case when not exists (
         select 1
         from public.projects p
         where not exists (
           select 1 from public.almacenes a
           where a.obra_id = p.id and a.tipo = 'OBRA' and a.deleted_at is null
         )
       ) then 'OK' else 'FALTA: hay obras sin almacén' end
union all
select 'Parámetros de compras',
       case when exists (
         select 1 from public.parametros
         where id = 1
           and factor_hora_extra is not null
           and min_cotizaciones is not null
           and limite_cotizaciones_monto is not null
       ) then 'OK' else 'FALTA' end;

-- ================================================================
-- F. CONSISTENCIA BÁSICA
-- ================================================================
select 'Stock negativo' as control,
       count(*) as incidencias,
       case when count(*) = 0 then 'OK' else 'REVISAR' end as estado
from public.almacen_stock
where cantidad < 0 or costo_promedio < 0
union all
select 'Kardex descuadrado',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from (
  select k.almacen_id, k.insumo_id, sum(k.cantidad) as saldo
  from public.kardex_movimientos k
  group by k.almacen_id, k.insumo_id
) k
join public.almacen_stock s on s.almacen_id = k.almacen_id and s.insumo_id = k.insumo_id
where round(k.saldo, 4) <> round(s.cantidad, 4)
union all
select 'Movimientos sin centro de costo',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.movimientos_almacen
where centro_costo_id is null
union all
select 'Requerimientos con ítems sin centro de costo',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.requerimiento_items
where centro_costo_id is null and deleted_at is null
union all
select 'OC recibidas con saldo pendiente',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.ordenes_compra o
where o.estado = 'RECIBIDA'
  and exists (
    select 1 from public.orden_compra_items i
    where i.orden_id = o.id and i.deleted_at is null and i.cantidad_recibida < i.cantidad
  )
union all
select 'Tareos con total distinto al detalle',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.tareos t
where t.deleted_at is null
  and round(t.costo_total, 2) <> round(coalesce((
    select sum(d.costo_total) from public.tareo_detalle d
    where d.tareo_id = t.id and d.deleted_at is null
  ), 0), 2)
union all
select 'Tareos aprobados sin costo en obra',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.tareos t
where t.estado = 'APROBADO' and t.deleted_at is null
  and not exists (
    select 1 from public.costos_obra c
    where c.origen = 'TAREO' and c.origen_id = t.id::text
  )
union all
select 'Salidas de almacén sin costo en obra',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.movimientos_almacen m
where m.tipo = 'SALIDA'
  and m.deleted_at is null
  and m.centro_costo_id is not null
  and m.orden_trabajo_id is null
  and m.costo_total > 0
  and not exists (
    select 1 from public.costos_obra c
    where c.origen = 'ALMACEN' and c.origen_id = m.id::text
  );

-- ================================================================
-- G. APROBACIONES DE LA PARTE 7
-- ================================================================
select v.entidad,
       case when exists (
         select 1 from public.tipos_documento_config t where t.tipo = v.entidad
       ) then 'OK' else 'FALTA' end as configuracion
from (values ('requerimiento'), ('orden_compra'), ('tareo')) as v(entidad)
order by v.entidad;

select 'Requerimientos enviados sin aprobación' as control,
       count(*) as incidencias,
       case when count(*) = 0 then 'OK' else 'REVISAR' end as estado
from public.requerimientos
where estado = 'EN_REVISION' and aprobacion_id is null
union all
select 'OC con aprobación enlazada inexistente',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.ordenes_compra o
where o.aprobacion_id is not null
  and not exists (select 1 from public.aprobaciones a where a.id = o.aprobacion_id)
union all
select 'Tareos en revisión sin aprobación',
       count(*),
       case when count(*) = 0 then 'OK' else 'REVISAR' end
from public.tareos
where estado = 'EN_REVISION' and aprobacion_id is null;
