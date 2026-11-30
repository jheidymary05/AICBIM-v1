select jsonb_build_object(
  'politica_storage', exists (
    select 1
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'publicaciones_archivos_select_cliente'
  ),
  'buckets', (
    select array_agg(id order by id)
    from storage.buckets
    where id = any(array[
      'contracts', 'entregables', 'obras', 'maquinaria',
      'logistica', 'comprobantes', 'caja-chica'
    ])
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
