begin;

do $$
declare
  v_usuario uuid;
  v_gerente uuid;
  v_proyecto bigint;
  v_cliente uuid;
  v_rvt text;
  v_ifc text;
  v_pdf text;
  v_archivo_rvt jsonb;
  v_archivo_ifc jsonb;
  v_archivo_pdf jsonb;
begin
  select id into v_usuario
  from public.staff_profiles
  where role in ('ING', 'RES', 'ADM', 'GER')
  order by case role when 'ING' then 1 when 'RES' then 2 when 'ADM' then 3 else 4 end
  limit 1;

  if v_usuario is null then
    select id into v_usuario from auth.users order by created_at limit 1;
  end if;

  select id into v_gerente
  from public.staff_profiles
  where role = 'GER'
  order by full_name
  limit 1;

  v_gerente := coalesce(v_gerente, v_usuario);

  if v_usuario is null then
    raise exception 'No hay usuarios para crear las aprobaciones demo.';
  end if;

  select p.id, p.client_id into v_proyecto, v_cliente
  from public.projects p
  where p.project_code = 'OBR-DEMO-001' and p.service_line = 'obra'
  limit 1;

  if v_proyecto is null then
    select id, client_id into v_proyecto, v_cliente
    from public.projects
    order by id
    limit 1;
  end if;

  if v_proyecto is null then
    v_rvt := 'demo/modelo-bim-demo.rvt';
    v_ifc := 'demo/modelo-bim-demo.ifc';
    v_pdf := 'demo/avance-demo.pdf';
  else
    v_rvt := v_proyecto::text || '/demo/modelo-bim-demo.rvt';
    v_ifc := v_proyecto::text || '/demo/modelo-bim-demo.ifc';
    v_pdf := v_proyecto::text || '/demo/avance-demo.pdf';
  end if;

  v_archivo_rvt := jsonb_build_array(jsonb_build_object(
    'nombre', 'modelo-bim-demo.rvt',
    'ruta_storage', v_rvt,
    'bucket', 'entregables',
    'tipo_mime', 'application/octet-stream',
    'tamano', 1048576
  ));
  v_archivo_ifc := jsonb_build_array(jsonb_build_object(
    'nombre', 'modelo-bim-demo.ifc',
    'ruta_storage', v_ifc,
    'bucket', 'entregables',
    'tipo_mime', 'application/octet-stream',
    'tamano', 2097152
  ));
  v_archivo_pdf := jsonb_build_array(jsonb_build_object(
    'nombre', 'avance-demo.pdf',
    'ruta_storage', v_pdf,
    'bucket', 'entregables',
    'tipo_mime', 'application/pdf',
    'tamano', 524288
  ));

  insert into public.aprobaciones
    (id, entidad, entidad_id, version, estado, titulo, obra_id, solicitado_por, solicitado_en, comentario)
  values
    ('a1000000-0000-4000-8000-000000000001', 'cronograma', 'DEMO-CRONOGRAMA-01', 1, 'EN_REVISION', 'Cronograma · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '4 hours', 'Revisar programación de hitos BIM'),
    ('a1000000-0000-4000-8000-000000000002', 'presupuesto', 'DEMO-PRESUPUESTO-01', 1, 'EN_REVISION', 'Presupuesto · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '3 hours', 'Validar metrados y costos 2026'),
    ('a1000000-0000-4000-8000-000000000003', 'informe_avance', 'DEMO-INFORME-01', 1, 'EN_REVISION', 'Informe de avance · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '2 hours', 'Revisar avance fisico y fotografias'),
    ('a1000000-0000-4000-8000-000000000004', 'entregable', 'DEMO-ENTREGABLE-RVT-01', 1, 'APROBADO', 'Modelo BIM RVT LOD 300 · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '6 hours', 'Aprobado por Gerencia; pendiente de publicación'),
    ('a1000000-0000-4000-8000-000000000005', 'valorizacion', 'DEMO-VALORIZACION-01', 1, 'APROBADO', 'Valorización · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '5 hours', 'Aprobado por Gerencia; pendiente de publicación'),
    ('a1000000-0000-4000-8000-000000000006', 'avance', 'DEMO-AVANCE-01', 1, 'PUBLICADO', 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '8 hours', 'Publicado para el cliente'),
    ('a1000000-0000-4000-8000-000000000007', 'entregable', 'DEMO-ENTREGABLE-IFC-01', 1, 'PUBLICADO', 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras', v_proyecto, v_usuario, now() - interval '7 hours', 'Publicado para el cliente')
  on conflict (id) do update set
    entidad = excluded.entidad,
    entidad_id = excluded.entidad_id,
    version = excluded.version,
    estado = excluded.estado,
    titulo = excluded.titulo,
    solicitado_por = excluded.solicitado_por,
    solicitado_en = excluded.solicitado_en,
    comentario = excluded.comentario,
    resuelto_por = case when excluded.estado in ('APROBADO', 'PUBLICADO') then v_gerente else null end,
    resuelto_en = case when excluded.estado in ('APROBADO', 'PUBLICADO') then now() else null end,
    updated_at = now();

  if exists (
    select 1 from pg_trigger
    where tgrelid = 'public.publicaciones'::regclass
      and tgname = 'trg_proteger_publicacion_snapshot'
      and not tgisinternal
  ) then
    alter table public.publicaciones disable trigger trg_proteger_publicacion_snapshot;
  end if;

  insert into public.publicaciones
    (aprobacion_id, entidad, entidad_id, version, cliente_id, obra_id, titulo, snapshot_json, archivos_json, publicado_por, publicado_en)
  values
    (
      'a1000000-0000-4000-8000-000000000006',
      'avance', 'DEMO-AVANCE-01', 1, v_cliente, v_proyecto,
      'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras',
      jsonb_build_object(
        'tipo', 'avance',
        'titulo', 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras',
        'proyecto_id', v_proyecto,
        'cliente_id', v_cliente,
        'avance_diseno_pct', 86,
        'avance_modelado_pct', 74,
        'archivos', v_archivo_rvt,
        'nota', 'Publicación demo con modelo RVT'
      ),
      v_archivo_rvt, v_gerente, now() - interval '8 hours'
    ),
    (
      'a1000000-0000-4000-8000-000000000007',
      'entregable', 'DEMO-ENTREGABLE-IFC-01', 1, v_cliente, v_proyecto,
      'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras',
      jsonb_build_object(
        'tipo', 'entregable',
        'titulo', 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras',
        'proyecto_id', v_proyecto,
        'cliente_id', v_cliente,
        'entregable_codigo', 'DEMO-IFC-01',
        'version_label', 'v1.0',
        'archivo_path', v_ifc,
        'archivo_nombre', 'modelo-bim-demo.ifc',
        'archivos', v_archivo_ifc,
        'nota', 'Publicación demo con modelo IFC'
      ),
      v_archivo_ifc, v_gerente, now() - interval '7 hours'
    )
  on conflict (aprobacion_id) do update set
    cliente_id = excluded.cliente_id,
    obra_id = excluded.obra_id,
    titulo = excluded.titulo,
    snapshot_json = excluded.snapshot_json,
    archivos_json = excluded.archivos_json,
    anulado_en = null,
    motivo_anulacion = null;

  if exists (
    select 1 from pg_trigger
    where tgrelid = 'public.publicaciones'::regclass
      and tgname = 'trg_proteger_publicacion_snapshot'
      and not tgisinternal
  ) then
    alter table public.publicaciones enable trigger trg_proteger_publicacion_snapshot;
  end if;
end $$;

commit;

notify pgrst, 'reload schema';
