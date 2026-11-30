begin;

insert into storage.buckets (id, name, public)
values
  ('contracts', 'contracts', false),
  ('entregables', 'entregables', false),
  ('obras', 'obras', false),
  ('maquinaria', 'maquinaria', false),
  ('logistica', 'logistica', false),
  ('comprobantes', 'comprobantes', false),
  ('caja-chica', 'caja-chica', false)
on conflict (id) do nothing;

drop policy if exists publicaciones_archivos_select_cliente on storage.objects;
create policy publicaciones_archivos_select_cliente
on storage.objects for select to authenticated
using (
  storage.objects.bucket_id in (
    'contracts', 'entregables', 'obras', 'maquinaria', 'logistica',
    'comprobantes', 'caja-chica'
  )
  and exists (
    select 1
    from public.publicaciones p
    join public.clients c on c.id = p.cliente_id
    where p.anulado_en is null
      and c.auth_user_id = auth.uid()
      and (
        coalesce(p.archivos_json, '[]'::jsonb) @> jsonb_build_array(
          jsonb_build_object(
            'ruta_storage', storage.objects.name,
            'bucket', storage.objects.bucket_id
          )
        )
        or coalesce(p.snapshot_json -> 'archivos', '[]'::jsonb) @> jsonb_build_array(
          jsonb_build_object(
            'ruta_storage', storage.objects.name,
            'bucket', storage.objects.bucket_id
          )
        )
      )
  )
);

commit;

notify pgrst, 'reload schema';
