-- ============================================================================
-- AIC BIM · PUBLICAR ARCHIVO DE AVANCE PARA LA VISTA DEL CLIENTE (prueba)
-- Ejecutar DESPUÉS de 03_precios_mercado_peru.sql. Idempotente.
--
-- El portal del cliente (Fase 5) consume public.publicaciones filtrando por
-- cliente_id/auth_user_id. Este bloque crea una publicación de prueba ya
-- aprobada, apunta al archivo docs/portal-cliente/avance-ejemplo.html y lo
-- registra en public.archivos y en el bucket Storage "entregables".
--
-- Paso previo en Supabase: Storage > entregables > subir el archivo
--   docs/portal-cliente/avance-ejemplo.html
--   a la ruta: <proyecto_id>/portal/avance-ejemplo.html
-- (el ID del proyecto se muestra en el SELECT de verificación de abajo).
-- NO ejecutar portal_solo_publicaciones.sql todavía.
-- ============================================================================

begin;

-- IDs disponibles (copia el proyecto que quieras publicar) ------------------
select p.id as proyecto_id,
       p.title as obra,
       p.client_id,
       coalesce(c.company_name, c.full_name) as cliente,
       c.auth_user_id
from public.projects p
join public.clients c on c.id = p.client_id
order by p.id;

do $$
declare
  v_proyecto_id bigint;
  v_cliente_id  uuid;
  v_usuario_id  uuid;
  v_titulo      text;
  v_ruta        text;
  v_aprobacion  uuid;
  v_archivo     jsonb;
begin
  -- Por defecto se usa el primer proyecto con cliente. Para elegir otro,
  -- cambia "order by p.id" por "where p.id = TU_ID".
  select p.id, p.client_id, c.auth_user_id, p.title
  into v_proyecto_id, v_cliente_id, v_usuario_id, v_titulo
  from public.projects p
  join public.clients c on c.id = p.client_id
  order by p.id
  limit 1;

  if v_proyecto_id is null then
    raise exception 'No hay proyectos con cliente asignado. Crea un cliente y un proyecto antes de ejecutar este bloque.';
  end if;

  v_ruta := v_proyecto_id::text || '/portal/avance-ejemplo.html';
  v_usuario_id := coalesce(v_usuario_id, gen_random_uuid());
  v_titulo := coalesce(v_titulo, 'Obra ' || v_proyecto_id::text);
  v_archivo := jsonb_build_object(
    'nombre', 'avance-ejemplo.html',
    'ruta_storage', v_ruta,
    'bucket', 'entregables',
    'tipo_mime', 'text/html'
  );

  insert into public.archivos
    (nombre, tipo_mime, tamano, ruta_storage, entidad, entidad_id,
     version, etiquetas, subido_por, deleted_at, sync_status)
  values
    ('avance-ejemplo.html', 'text/html', 0, v_ruta, 'avance', v_proyecto_id::text,
     1, array['portal', 'avance', 'cliente'], v_usuario_id, null, 'SINCRONIZADO')
  on conflict (ruta_storage) do update
  set nombre      = excluded.nombre,
      entidad     = excluded.entidad,
      entidad_id  = excluded.entidad_id,
      etiquetas   = excluded.etiquetas,
      deleted_at  = null,
      updated_at  = now();

  select id into v_aprobacion
  from public.aprobaciones
  where entidad = 'avance'
    and entidad_id = v_proyecto_id::text
    and version = 1;

  if v_aprobacion is null then
    insert into public.aprobaciones
      (entidad, entidad_id, version, estado, titulo, obra_id,
       solicitado_por, solicitado_en, resuelto_por, resuelto_en)
    values
      ('avance', v_proyecto_id::text, 1, 'APROBADO',
       'Avance de obra y diseño · ' || v_titulo, v_proyecto_id,
       v_usuario_id, now(), v_usuario_id, now())
    returning id into v_aprobacion;
  end if;

  insert into public.publicaciones
    (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo,
     snapshot_json, archivos_json, publicado_por, publicado_en)
  values
    (v_aprobacion, 'avance', v_proyecto_id::text, 1, v_cliente_id, v_proyecto_id,
     'Avance de obra y diseño · ' || v_titulo,
     jsonb_build_object(
       'tipo', 'avance',
       'proyecto_id', v_proyecto_id,
       'titulo', v_titulo,
       'cliente_id', v_cliente_id,
       'avance_fisico_pct', 42,
       'avance_diseno_pct', 78,
       'presupuesto_aprobado', 1250000.00,
       'presupuesto_ejecutado', 525000.00,
       'moneda', 'PEN',
       'hitos', jsonb_build_array(
         jsonb_build_object('nombre', 'Modelado BIM LOD 300', 'estado', 'COMPLETADO', 'avance_pct', 100),
         jsonb_build_object('nombre', 'Compatibilización de especialidades', 'estado', 'COMPLETADO', 'avance_pct', 100),
         jsonb_build_object('nombre', 'Expediente técnico y metrados 5D', 'estado', 'EN_CURSO', 'avance_pct', 65),
         jsonb_build_object('nombre', 'Estructura - casco gris', 'estado', 'EN_CURSO', 'avance_pct', 30),
         jsonb_build_object('nombre', 'Instalaciones y acabados', 'estado', 'PENDIENTE', 'avance_pct', 0)
       ),
       'archivos', jsonb_build_array(v_archivo),
       'nota', 'Publicación de prueba para la vista del cliente'
     ),
     jsonb_build_array(v_archivo),
     v_usuario_id, now())
  on conflict (aprobacion_id) do update
  set anulado_en       = null,
      motivo_anulacion = null;

  update public.aprobaciones
  set estado = 'PUBLICADO', resuelto_en = now()
  where id = v_aprobacion and estado <> 'PUBLICADO';
end $$;

commit;

notify pgrst, 'reload schema';

-- Verificación: la publicación que el portal debe mostrar --------------------
select id,
       entidad,
       entidad_id,
       cliente_id,
       obra_id,
       titulo,
       publicado_en,
       archivos_json ->> 0 as archivo
from public.publicaciones
where entidad = 'avance'
  and anulado_en is null
order by publicado_en desc
limit 5;
