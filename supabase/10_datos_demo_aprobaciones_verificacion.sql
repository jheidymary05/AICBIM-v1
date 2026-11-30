select jsonb_build_object(
  'por_aprobar', (
    select count(*)
    from public.aprobaciones
    where estado in ('REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO')
  ),
  'aprobados', (
    select count(*)
    from public.aprobaciones
    where estado = 'APROBADO'
  ),
  'publicados', (
    select count(*)
    from public.aprobaciones
    where estado = 'PUBLICADO'
  ),
  'publicaciones_vigentes', (
    select count(*)
    from public.publicaciones
    where anulado_en is null
  ),
  'publicaciones_con_archivos', (
    select count(*)
    from public.publicaciones
    where anulado_en is null
      and jsonb_typeof(archivos_json) = 'array'
      and jsonb_array_length(archivos_json) > 0
  ),
  'archivos_publicados', (
    select coalesce(sum(jsonb_array_length(archivos_json)), 0)
    from public.publicaciones
    where anulado_en is null
      and jsonb_typeof(archivos_json) = 'array'
  )
) as resultado;
