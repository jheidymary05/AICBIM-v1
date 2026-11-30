-- ============================================================================
-- AIC BIM · Aplicar TODO lo pendiente en Supabase → SQL Editor
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
--
-- Este archivo reúne, en orden y de forma idempotente:
--   1. RLS y RPC de Cotizaciones
--   2. Backfill de projects.contract_number
--   3. RLS de Contratos
--   4. Bucket privado contracts y documents.contract_id
--   5. Verificación final
--
-- Se puede ejecutar varias veces sin duplicar políticas ni columnas.
-- ============================================================================

begin;

-- 1. COTIZACIONES -------------------------------------------------------------
alter table public.quotations enable row level security;

do $$
declare
  p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public'
      and tablename = 'quotations'
      and policyname ilike '%staff%'
  loop
    execute format('drop policy %I on public.quotations', p.policyname);
  end loop;
end
$$;

drop policy if exists quotations_manage_admin_gerencia on public.quotations;
drop policy if exists quotations_select_staff on public.quotations;

create policy quotations_select_staff on public.quotations
  for select to authenticated
  using (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
    )
  );

create policy quotations_manage_admin_gerencia on public.quotations
  for all to authenticated
  using (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
        and s.role in ('admin', 'gerencia')
    )
  )
  with check (
    exists (
      select 1 from public.staff_profiles s
      where s.id = auth.uid()
        and s.role in ('admin', 'gerencia')
    )
  );

-- 2. PROYECTOS: NÚMERO DE CONTRATO -------------------------------------------
alter table public.projects add column if not exists contract_number text;

update public.projects p
set contract_number = c.contract_number
from public.contracts c
where p.contract_id = c.id
  and (p.contract_number is null or btrim(p.contract_number) = '');

-- 3. RPC DE COTIZACIONES ------------------------------------------------------
create or replace function public.approve_quotation(
  p_quotation_id uuid,
  p_contract_number text,
  p_coordinator_name text default null::text,
  p_coordinator_phone text default null::text
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_quotation record;
  v_contract_id uuid;
  v_project_code text;
begin
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden aprobar cotizaciones';
  end if;

  if p_contract_number is null
     or p_contract_number !~ '^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$' then
    raise exception 'El N° de contrato no es válido';
  end if;

  select * into v_quotation from quotations where id = p_quotation_id;
  if not found then
    raise exception 'Cotización % no encontrada', p_quotation_id;
  end if;
  if v_quotation.status <> 'en_revision' then
    raise exception 'La cotización ya fue % anteriormente', v_quotation.status;
  end if;

  insert into contracts (client_id, contract_number, service_line, title, status)
  values (v_quotation.client_id, p_contract_number, v_quotation.service_line, v_quotation.title, 'activo')
  returning id into v_contract_id;

  v_project_code := upper(left(v_quotation.service_line, 3)) || '-' || to_char(now(), 'YYYYMMDD') || '-' || floor(random() * 900 + 100)::int;

  insert into projects (project_code, title, discipline, status, progress, user_id, client_id, service_line, contract_id, contract_number, coordinator_name, coordinator_phone)
  values (
    v_project_code,
    v_quotation.title,
    coalesce(v_quotation.discipline, 'General'),
    'En progreso',
    0.05,
    (select auth_user_id from clients where id = v_quotation.client_id),
    v_quotation.client_id,
    v_quotation.service_line,
    v_contract_id,
    p_contract_number,
    p_coordinator_name,
    p_coordinator_phone
  );

  update quotations
  set status = 'aprobada', contract_id = v_contract_id
  where id = p_quotation_id;

  return v_contract_id;
end;
$function$;

create or replace function public.reject_quotation(
  p_quotation_id uuid,
  p_reason text default null::text
)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if not exists (
    select 1 from staff_profiles
    where id = auth.uid() and role in ('admin', 'gerencia')
  ) then
    raise exception 'No autorizado: solo Administración y Gerencia pueden rechazar cotizaciones';
  end if;

  update quotations
  set status = 'rechazada', rejection_reason = p_reason
  where id = p_quotation_id and status = 'en_revision';

  if not found then
    raise exception 'Cotización no encontrada o ya procesada';
  end if;
end;
$function$;

revoke execute on function public.approve_quotation(uuid, text, text, text) from public, anon;
revoke execute on function public.reject_quotation(uuid, text) from public, anon;
grant execute on function public.approve_quotation(uuid, text, text, text) to authenticated;
grant execute on function public.reject_quotation(uuid, text) to authenticated;

-- 4. CONTRATOS ---------------------------------------------------------------
alter table public.contracts enable row level security;

drop policy if exists "Staff gestiona todos los contratos" on public.contracts;
drop policy if exists "Staff ve todos los contratos" on public.contracts;
drop policy if exists "Admin y gerencia gestionan contratos" on public.contracts;

create policy "Staff ve todos los contratos"
on public.contracts for select
using (
  exists (select 1 from public.staff_profiles where staff_profiles.id = auth.uid())
);

create policy "Admin y gerencia gestionan contratos"
on public.contracts for all
using (
  exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
)
with check (
  exists (
    select 1 from public.staff_profiles
    where staff_profiles.id = auth.uid()
      and staff_profiles.role in ('admin', 'gerencia')
  )
);

-- 5. PDF DE CONTRATOS --------------------------------------------------------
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

commit;

notify pgrst, 'reload schema';

-- 6. VERIFICACIÓN ------------------------------------------------------------
select
  (select count(*) from information_schema.columns
    where table_schema = 'public' and table_name = 'documents' and column_name = 'contract_id') as documents_contract_id,
  (select count(*) from storage.buckets where id = 'contracts') as contracts_bucket,
  (select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'contracts'
      and policyname in ('Staff ve todos los contratos', 'Admin y gerencia gestionan contratos')) as contracts_policies,
  (select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'quotations'
      and policyname in ('quotations_select_staff', 'quotations_manage_admin_gerencia')) as quotations_policies;
