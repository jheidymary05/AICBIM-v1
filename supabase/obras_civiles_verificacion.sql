-- ============================================================================
-- PARTE 5 · VERIFICACIÓN EN SUPABASE
--
-- ORDEN DE APLICACIÓN
--   1. supabase/configuracion_sync.sql
--   2. supabase/roles_permisos_aprobacion.sql
--   3. supabase/consultoria_bim.sql
--   4. supabase/obras_civiles.sql
--   5. este archivo
--
-- Este script NO modifica datos. Confirma tablas, columnas, funciones,
-- triggers, RLS, vista y bucket de la Parte 5, y detecta inconsistencias
-- básicas de cálculo.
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
select 'Tabla contracts',
       case when to_regclass('public.contracts') is not null then 'OK' else 'FALTA' end
union all
select 'Tabla clients',
       case when to_regclass('public.clients') is not null then 'OK' else 'FALTA' end
union all
select 'Tabla aprobaciones',
       case when to_regclass('public.aprobaciones') is not null then 'OK' else 'FALTA: ejecutar roles_permisos_aprobacion.sql' end
union all
select 'Función crear_aprobacion(text,text,text,bigint)',
       case when to_regprocedure('public.crear_aprobacion(text,text,text,bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función enviar_aprobacion(uuid)',
       case when to_regprocedure('public.enviar_aprobacion(uuid)') is not null then 'OK' else 'FALTA' end
union all
select 'Función tiene_alcance(text,bigint)',
       case when to_regprocedure('public.tiene_alcance(text,bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Función touch_sync_row()',
       case when to_regprocedure('public.touch_sync_row()') is not null then 'OK' else 'FALTA: ejecutar configuracion_sync.sql' end
union all
select 'Función audit_trigger()',
       case when to_regprocedure('public.audit_trigger()') is not null then 'OK' else 'FALTA' end
order by requisito;

-- ================================================================
-- B. TABLAS, COLUMNAS Y FUNCIONES DE LA PARTE 5
-- ================================================================
select 'Tabla ' || v.table_name as objeto,
       case when to_regclass('public.' || v.table_name) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('presupuestos'), ('presupuesto_partidas'), ('insumos'), ('insumo_precios'),
  ('apu_partidas'), ('apu_recursos'), ('maquinaria'), ('trabajadores'),
  ('obra_personal'), ('cronogramas'), ('cronograma_actividades'),
  ('cronograma_dependencias'), ('cuaderno_obra'), ('cuaderno_obra_fotos'),
  ('partes_diarios'), ('parte_personal'), ('parte_equipos'), ('parte_partidas'),
  ('parte_fotos'), ('valorizaciones'), ('valorizacion_partidas'),
  ('protocolos_calidad'), ('ensayos_laboratorio'), ('no_conformidades'),
  ('charlas_ssoma'), ('charla_asistentes'), ('ats_iperc'),
  ('inspecciones_ssoma'), ('incidentes_ssoma'), ('epp_entregas'),
  ('requerimientos'), ('documentos_obra')
) as v(table_name)
order by objeto;

select v.table_name, v.column_name,
       case when c.column_name is not null then 'OK' else 'FALTA' end as estado
from (values
  ('projects', 'residente_id'),
  ('projects', 'supervisor_externo'),
  ('projects', 'plazo_dias'),
  ('projects', 'fecha_entrega_terreno'),
  ('projects', 'monto_contrato'),
  ('presupuestos', 'revision'),
  ('presupuestos', 'aprobacion_id'),
  ('presupuesto_partidas', 'centro_costo_id'),
  ('valorizaciones', 'numero'),
  ('valorizaciones', 'cliente_estado'),
  ('valorizaciones', 'cliente_comentario'),
  ('valorizaciones', 'cliente_respondido_en'),
  ('valorizaciones', 'aprobacion_id'),
  ('cuaderno_obra', 'estado'),
  ('cuaderno_obra', 'numero'),
  ('cuaderno_obra', 'aprobado_por'),
  ('partes_diarios', 'estado'),
  ('requerimientos', 'aprobacion_id'),
  ('requerimientos', 'centro_costo_id')
) as v(table_name, column_name)
left join information_schema.columns c
  on c.table_schema = 'public'
 and c.table_name = v.table_name
 and c.column_name = v.column_name
order by v.table_name, v.column_name;

select 'Columna sync ' || v.column_name as objeto,
       case when count(c.column_name) = 32 then 'OK' else 'FALTA en ' || (32 - count(c.column_name))::text || ' tablas' end as estado
from (values
  ('created_at'), ('created_by'), ('updated_at'), ('updated_by'),
  ('deleted_at'), ('device_id'), ('sync_status'), ('version')
) as v(column_name)
left join information_schema.columns c
  on c.table_schema = 'public'
 and c.column_name = v.column_name
 and c.table_name in (
   'presupuestos', 'presupuesto_partidas', 'insumos', 'insumo_precios',
   'apu_partidas', 'apu_recursos', 'maquinaria', 'trabajadores', 'obra_personal',
   'cronogramas', 'cronograma_actividades', 'cronograma_dependencias',
   'cuaderno_obra', 'cuaderno_obra_fotos', 'partes_diarios', 'parte_personal',
   'parte_equipos', 'parte_partidas', 'parte_fotos', 'valorizaciones',
   'valorizacion_partidas', 'protocolos_calidad', 'ensayos_laboratorio',
   'no_conformidades', 'charlas_ssoma', 'charla_asistentes', 'ats_iperc',
   'inspecciones_ssoma', 'incidentes_ssoma', 'epp_entregas',
   'requerimientos', 'documentos_obra'
 )
group by v.column_name
order by objeto;

select v.signature,
       case when to_regprocedure(v.signature) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('public.puede_ver_obra(bigint)'),
  ('public.puede_editar_presupuesto(bigint)'),
  ('public.puede_editar_cronograma(bigint)'),
  ('public.puede_ejecutar_obra(bigint)'),
  ('public.puede_valorizar_obra(bigint)'),
  ('public.puede_editar_cuaderno(bigint)'),
  ('public.puede_gestionar_calidad(bigint)'),
  ('public.puede_gestionar_ssoma(bigint)'),
  ('public.puede_gestionar_personal_obra(bigint)'),
  ('public.puede_crear_requerimiento(bigint)'),
  ('public.puede_gestionar_catalogo_obras()'),
  ('public.recalcular_presupuesto(uuid)'),
  ('public.recalcular_apu(uuid)'),
  ('public.cargar_partidas_presupuesto(uuid,jsonb)'),
  ('public.crear_presupuesto(bigint,text,jsonb,numeric,numeric,numeric,text)'),
  ('public.reemplazar_partidas_presupuesto(uuid,jsonb)'),
  ('public.actualizar_totales_presupuesto(uuid,numeric,numeric,numeric)'),
  ('public.enviar_presupuesto_aprobacion(uuid)'),
  ('public.enviar_valorizacion_aprobacion(bigint)'),
  ('public.aprobar_asiento_cuaderno(uuid)'),
  ('public.generar_valorizacion(bigint,date,date,numeric,numeric,numeric)'),
  ('public.cliente_responder_valorizacion(bigint,text,text)'),
  ('public.crear_obra_desde_contrato(uuid,text,date,integer,numeric)'),
  ('public.recalcular_avance_obra(bigint)'),
  ('public.obras_sync_aprobacion()')
) as v(signature)
order by v.signature;

select 'Vista vw_obras_resumen' as objeto,
       case when to_regclass('public.vw_obras_resumen') is not null then 'OK' else 'FALTA' end as estado
union all
select 'Bucket obras',
       case when exists (select 1 from storage.buckets where id = 'obras') then 'OK' else 'FALTA' end
union all
select 'Secuencia valorizaciones_id_seq',
       case when to_regclass('public.valorizaciones_id_seq') is not null then 'OK' else 'FALTA' end;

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
  ('registros_horas', 'forzar_tarifa_registro_horas'),
  ('aprobaciones', 'obras_sync_aprobacion'),
  ('presupuesto_partidas', 'preparar_partida_presupuesto'),
  ('cuaderno_obra', 'numerar_asiento_cuaderno'),
  ('cuaderno_obra', 'proteger_asiento_cuaderno'),
  ('valorizaciones', 'numerar_valorizacion'),
  ('valorizaciones', 'proteger_valorizacion'),
  ('valorizaciones', 'validar_valorizacion_periodo'),
  ('parte_personal', 'preparar_parte_personal'),
  ('parte_equipos', 'preparar_parte_equipos'),
  ('parte_partidas', 'preparar_parte_partidas'),
  ('valorizacion_partidas', 'preparar_valorizacion_partida'),
  ('cronograma_actividades', 'preparar_actividad_cronograma'),
  ('presupuestos', 'proteger_presupuesto'),
  ('requerimientos', 'numerar_requerimiento')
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
    'presupuestos', 'presupuesto_partidas', 'insumos', 'insumo_precios',
    'apu_partidas', 'apu_recursos', 'maquinaria', 'trabajadores', 'obra_personal',
    'cronogramas', 'cronograma_actividades', 'cronograma_dependencias',
    'cuaderno_obra', 'cuaderno_obra_fotos', 'partes_diarios', 'parte_personal',
    'parte_equipos', 'parte_partidas', 'parte_fotos', 'valorizaciones',
    'valorizacion_partidas', 'protocolos_calidad', 'ensayos_laboratorio',
    'no_conformidades', 'charlas_ssoma', 'charla_asistentes', 'ats_iperc',
    'inspecciones_ssoma', 'incidentes_ssoma', 'epp_entregas',
    'requerimientos', 'documentos_obra'
  )
group by c.relname, c.relrowsecurity
order by c.relname;

select v.policyname,
       case when exists (
         select 1 from pg_policies p
         where p.schemaname = 'public'
           and p.tablename = v.table_name
           and p.policyname = v.policyname
       ) then 'OK' else 'FALTA' end as estado
from (values
  ('projects', 'projects_select_staff'),
  ('projects', 'projects_update_staff'),
  ('presupuestos', 'presupuestos_select'),
  ('presupuestos', 'presupuestos_write'),
  ('valorizaciones', 'valorizaciones_select_cliente'),
  ('valorizacion_partidas', 'valorizacion_partidas_select_cliente'),
  ('requerimientos', 'requerimientos_insert'),
  ('requerimientos', 'requerimientos_update'),
  ('requerimientos', 'requerimientos_delete')
) as v(table_name, policyname)
order by v.table_name, v.policyname;

-- ================================================================
-- E. INCONSISTENCIAS DE CÁLCULO
-- ================================================================
select 'Presupuestos con total desactualizado' as control,
       count(*) as filas
from public.presupuestos
where total <> subtotal + igv;

select 'Partidas con parcial desactualizado' as control,
       count(*) as filas
from public.presupuesto_partidas
where not es_titulo
  and parcial <> round(coalesce(metrado, 0) * coalesce(precio_unitario, 0), 2);

select 'Partes con centro de costo distinto a su obra' as control,
       count(*) as filas
from public.partes_diarios
where centro_costo_id is distinct from obra_id;

select 'Valorizaciones con total desactualizado' as control,
       count(*) as filas
from public.valorizaciones
where total <> subtotal + igv;

select 'Valorizaciones aprobadas sin aprobación vigente' as control,
       count(*) as filas
from public.valorizaciones v
left join public.aprobaciones a on a.id = v.aprobacion_id
where v.estado in ('APROBADO', 'PUBLICADO')
  and (a.id is null or a.estado not in ('APROBADO', 'PUBLICADO'));

select 'Presupuestos congelados sin aprobación vigente' as control,
       count(*) as filas
from public.presupuestos p
left join public.aprobaciones a on a.id = p.aprobacion_id
where p.estado = 'CONGELADO'
  and (a.id is null or a.estado not in ('APROBADO', 'PUBLICADO'));

select 'Asientos aprobados sin aprobador' as control,
       count(*) as filas
from public.cuaderno_obra
where estado = 'APROBADO'
  and (aprobado_por is null or aprobado_en is null);
