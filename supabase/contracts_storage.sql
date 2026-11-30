-- ================================================================
-- Contratos PDF: bucket privado + vínculo con la tabla documents.
-- Ejecutar en Supabase → SQL Editor antes de usar "Subir PDF".
-- ================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('contracts', 'contracts', false, 15728640, array['application/pdf'])
on conflict (id) do update
set public = false,
    file_size_limit = 15728640,
    allowed_mime_types = array['application/pdf'];

alter table public.documents
  add column if not exists contract_id uuid references public.contracts(id) on delete cascade;

create index if not exists idx_documents_contract on public.documents(contract_id);

drop policy if exists "Staff ve PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia suben PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia actualizan PDFs de contratos" on storage.objects;
drop policy if exists "Admin y gerencia eliminan PDFs de contratos" on storage.objects;

create policy "Staff ve PDFs de contratos"
on storage.objects for select to authenticated
using (
  bucket_id = 'contracts'
  and exists (select 1 from public.staff_profiles where staff_profiles.id = auth.uid())
);

create policy "Admin y gerencia suben PDFs de contratos"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

create policy "Admin y gerencia actualizan PDFs de contratos"
on storage.objects for update to authenticated
using (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
)
with check (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

create policy "Admin y gerencia eliminan PDFs de contratos"
on storage.objects for delete to authenticated
using (
  bucket_id = 'contracts'
  and exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);
