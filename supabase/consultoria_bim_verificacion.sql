-- ============================================================================
-- PARTE 4 · VERIFICACIÓN EN SUPABASE
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
--
-- ORDEN DE APLICACIÓN
--   1. Si `public.aprobaciones` no existe, ejecutar primero:
--        supabase/roles_permisos_aprobacion.sql
--   2. Ejecutar:
--        supabase/consultoria_bim.sql
--   3. Ejecutar este archivo.
--
-- Este script NO modifica datos. Sirve para confirmar que el esquema quedó
-- completo y que no hay inconsistencias después de aplicar la Parte 4.
--
-- También se puede ejecutar por psql:
--   psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 \
--     -f supabase/roles_permisos_aprobacion.sql \
--     -f supabase/consultoria_bim.sql \
--     -f supabase/consultoria_bim_verificacion.sql
-- ============================================================================

-- ================================================================
-- A. PREFLIGHT: DEPENDENCIAS
-- ================================================================
select 'Parte 2: tabla aprobaciones' as requisito,
       case when to_regclass('public.aprobaciones') is not null then 'OK' else 'FALTA: ejecutar roles_permisos_aprobacion.sql' end as estado
union all
select 'Parte 2: tabla usuario_alcance',
       case when to_regclass('public.usuario_alcance') is not null then 'OK' else 'FALTA' end
union all
select 'Base: tabla projects',
       case when to_regclass('public.projects') is not null then 'OK' else 'FALTA' end
union all
select 'Base: tabla staff_profiles',
       case when to_regclass('public.staff_profiles') is not null then 'OK' else 'FALTA' end
union all
select 'Sincronización: función is_staff()',
       case when to_regprocedure('public.is_staff()') is not null then 'OK' else 'FALTA: ejecutar configuracion_sync.sql' end
union all
select 'Parte 2: función crear_aprobacion(text,text,text,bigint)',
       case when to_regprocedure('public.crear_aprobacion(text,text,text,bigint)') is not null then 'OK' else 'FALTA' end
union all
select 'Parte 2: función enviar_aprobacion(uuid)',
       case when to_regprocedure('public.enviar_aprobacion(uuid)') is not null then 'OK' else 'FALTA' end
order by requisito;

-- Si alguna fila dice FALTA, no continúes con la verificación: aplica primero
-- el script indicado.

-- ================================================================
-- B. TABLAS, COLUMNAS Y FUNCIONES DE LA PARTE 4
-- ================================================================
select 'Tabla ' || v.table_name as objeto,
       case when to_regclass('public.' || v.table_name) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('proyecto_miembros'),
  ('entregables'),
  ('entregable_revisiones'),
  ('tareas_entregable'),
  ('registros_horas'),
  ('consultas_rfi'),
  ('incidencias_bim')
) as v(table_name)
order by objeto;

select v.table_name, v.column_name,
       case when c.column_name is not null then 'OK' else 'FALTA' end as estado
from (values
  ('projects', 'tipo'),
  ('projects', 'ubicacion'),
  ('projects', 'ubigeo'),
  ('projects', 'latitud'),
  ('projects', 'longitud'),
  ('projects', 'responsable_id'),
  ('projects', 'fecha_inicio'),
  ('projects', 'fecha_fin'),
  ('projects', 'estado'),
  ('projects', 'centro_costo_id'),
  ('staff_profiles', 'tarifa_hora'),
  ('publicaciones', 'cliente_estado'),
  ('publicaciones', 'cliente_comentario'),
  ('publicaciones', 'cliente_respondido_en'),
  ('registros_horas', 'costo'),
  ('registros_horas', 'centro_costo_id')
) as v(table_name, column_name)
left join information_schema.columns c
  on c.table_schema = 'public'
 and c.table_name = v.table_name
 and c.column_name = v.column_name
order by v.table_name, v.column_name;

select v.signature,
       case when to_regprocedure(v.signature) is not null then 'OK' else 'FALTA' end as estado
from (values
  ('public.tiene_alcance(text,bigint)'),
  ('public.es_miembro_proyecto(bigint)'),
  ('public.puede_gestionar_proyecto(bigint)'),
  ('public.sync_alcance_a_miembro()'),
  ('public.bim_version_label(integer)'),
  ('public.preparar_revision_entregable()'),
  ('public.numerar_revision_entregable()'),
  ('public.enviar_revision_entregable()'),
  ('public.preparar_tarea_entregable()'),
  ('public.preparar_registro_horas()'),
  ('public.numerar_consulta_rfi()'),
  ('public.numerar_incidencia_bim()'),
  ('public.actualizar_tarifa_staff(uuid,numeric)'),
  ('public.cliente_responder_entregable(uuid,boolean,text)'),
  ('public.cliente_crear_consulta_rfi(bigint,text,text,date)'),
  ('public.publicar_consulta_rfi(uuid)')
) as v(signature)
order by v.signature;

select 'Vista v_costos_entregable' as objeto,
       case when to_regclass('public.v_costos_entregable') is not null then 'OK' else 'FALTA' end as estado
union all
select 'Vista v_costos_persona',
       case when to_regclass('public.v_costos_persona') is not null then 'OK' else 'FALTA' end
union all
select 'Bucket entregables',
       case when exists (select 1 from storage.buckets where id = 'entregables') then 'OK' else 'FALTA' end
union all
select 'Configuración tipo entregable',
       case when exists (select 1 from public.tipos_documento_config where tipo = 'entregable') then 'OK' else 'FALTA' end;

-- ================================================================
-- C. TRIGGERS ESPERADOS
-- ================================================================
select v.trigger_name,
       case when exists (
         select 1
         from pg_trigger t
         join pg_class c on c.oid = t.tgrelid
         join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'public'
           and c.relname = v.table_name
           and t.tgname = v.trigger_name
       ) then 'OK' else 'FALTA' end as estado
from (values
  ('projects', 'sync_proyecto_estado'),
  ('projects', 'registrar_miembros_proyecto'),
  ('proyecto_miembros', 'sync_miembro_alcance'),
  ('usuario_alcance', 'sync_alcance_a_miembro'),
  ('entregable_revisiones', 'preparar_revision_entregable'),
  ('entregable_revisiones', 'enviar_revision_entregable'),
  ('entregable_revisiones', 'numerar_revision_entregable'),
  ('tareas_entregable', 'preparar_tarea_entregable'),
  ('registros_horas', 'preparar_registro_horas'),
  ('consultas_rfi', 'numerar_consulta_rfi'),
  ('incidencias_bim', 'numerar_incidencia_bim'),
  ('publicaciones', 'reemplazar_publicacion_entregable')
) as v(table_name, trigger_name)
order by v.table_name, v.trigger_name;

-- ================================================================
-- D. RLS ACTIVO
-- ================================================================
select c.relname as tabla, c.relrowsecurity as rls_activo
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'proyecto_miembros',
    'entregables',
    'entregable_revisiones',
    'tareas_entregable',
    'registros_horas',
    'consultas_rfi',
    'incidencias_bim'
  )
order by c.relname;

-- ================================================================
-- E. POLÍTICAS ESPERADAS
-- ================================================================
select tablename, policyname, cmd
from pg_policies
where schemaname = 'public'
  and tablename in (
    'proyecto_miembros',
    'entregables',
    'entregable_revisiones',
    'tareas_entregable',
    'registros_horas',
    'consultas_rfi',
    'incidencias_bim'
  )
order by tablename, policyname;

-- ================================================================
-- F. INTEGRIDAD: TODAS ESTAS CONSULTAS DEBEN DAR 0
-- ================================================================
select 'projects con tipo nulo' as revision, count(*) as filas
from public.projects where tipo is null
union all
select 'projects con estado nulo', count(*)
from public.projects where estado is null
union all
select 'projects con centro de costo nulo', count(*)
from public.projects where centro_costo_id is null
union all
select 'alcances PROYECTO sin membresía', count(*)
from public.usuario_alcance ua
where ua.tipo = 'PROYECTO'
  and not exists (
    select 1 from public.proyecto_miembros pm
    where pm.proyecto_id = ua.referencia_id
      and pm.usuario_id = ua.usuario_id
  )
union all
select 'revisiones con proyecto distinto al entregable', count(*)
from public.entregable_revisiones r
join public.entregables e on e.id = r.entregable_id
where r.proyecto_id <> e.proyecto_id
union all
select 'tareas con proyecto distinto al entregable', count(*)
from public.tareas_entregable t
join public.entregables e on e.id = t.entregable_id
where t.proyecto_id <> e.proyecto_id
union all
select 'registros de horas con costo incorrecto', count(*)
from public.registros_horas
where costo <> round(horas * tarifa_hora, 2)
   or centro_costo_id <> proyecto_id
union all
select 'publicaciones activas de revisión no publicada', count(*)
from public.publicaciones p
join public.entregable_revisiones r on r.id::text = p.entidad_id
where p.entidad = 'entregable'
  and p.anulado_en is null
  and r.publicada_en is null;

select snapshot_json ->> 'entregable_id' as entregable_id,
       count(*) as publicaciones_activas
from public.publicaciones
where entidad = 'entregable'
  and anulado_en is null
group by snapshot_json ->> 'entregable_id'
having count(*) > 1;

-- ================================================================
-- G. RESUMEN DE DATOS
-- ================================================================
select 'projects' as tabla, count(*) as filas from public.projects
union all
select 'proyecto_miembros', count(*) from public.proyecto_miembros
union all
select 'entregables', count(*) from public.entregables
union all
select 'entregable_revisiones', count(*) from public.entregable_revisiones
union all
select 'aprobaciones entregable', count(*) from public.aprobaciones where entidad = 'entregable'
union all
select 'publicaciones entregable', count(*) from public.publicaciones where entidad = 'entregable'
union all
select 'tareas_entregable', count(*) from public.tareas_entregable
union all
select 'registros_horas', count(*) from public.registros_horas
union all
select 'consultas_rfi', count(*) from public.consultas_rfi
union all
select 'incidencias_bim', count(*) from public.incidencias_bim;

-- ================================================================
-- H. CONSULTAS PARA REVISAR EL FLUJO DESPUÉS DE PROBAR EN PANTALLA
-- ================================================================
-- Aprobaciones de entregables (debe verse Rev A observada y Rev B publicada).
select a.id, a.entidad_id, a.version, a.estado, a.titulo,
       a.solicitado_por, a.solicitado_en, a.resuelto_por, a.resuelto_en
from public.aprobaciones a
where a.entidad = 'entregable'
order by a.created_at desc
limit 20;

-- Publicaciones: solo una activa por entregable.
select p.id, p.entidad_id, p.version, p.titulo, p.publicado_en,
       p.anulado_en, p.motivo_anulacion,
       p.cliente_estado, p.cliente_comentario, p.cliente_respondido_en
from public.publicaciones p
where p.entidad = 'entregable'
order by p.publicado_en desc
limit 20;

-- Tarea generada por una observación del cliente.
select t.id, t.proyecto_id, t.titulo, t.origen, t.estado,
       t.responsable_id, t.fecha_limite, t.created_at
from public.tareas_entregable t
where t.origen = 'CLIENTE'
order by t.created_at desc
limit 20;

-- Costos por entregable y por persona.
select * from public.v_costos_entregable order by costo_real desc;
select * from public.v_costos_persona order by costo desc;

-- ================================================================
-- I. PRUEBA MANUAL SUGERIDA (CON USUARIOS REALES)
-- ================================================================
-- 1. Entrar como ING miembro del proyecto y abrir /proyectos/:id.
-- 2. Crear un entregable y subir la Revisión A.
-- 3. Entrar como Gerencia, observar la Revisión A.
-- 4. Como ING, subir la Revisión B.
-- 5. Como Gerencia, aprobar y publicar la Revisión B.
-- 6. Confirmar que la publicación de la Revisión A quedó anulada.
-- 7. Responder como cliente con una observación y verificar que se crea una
--    tarea con origen CLIENTE para el responsable.
-- 8. Registrar horas y confirmar que aparecen en la pestaña Costos.
-- 9. Entrar con un ING que no sea miembro y confirmar que no ve el proyecto.
