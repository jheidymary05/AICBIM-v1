-- ============================================================================
-- Control total de Cotizaciones para Administración y Gerencia
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
--
-- Aplicar en Supabase → SQL Editor. Es idempotente.
--
-- Antes de ejecutarlo, confirma que la cuenta de la gerente existe en
-- staff_profiles con role = 'gerencia' (o 'admin' si también debe administrar
-- el resto del sistema).
-- ============================================================================

begin;

alter table public.quotations enable row level security;

-- 1. Todo el staff puede consultar, pero solo admin/gerencia puede crear,
--    editar, aprobar, rechazar o eliminar.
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

-- 2. El proyecto guarda también el número del contrato para mostrarlo en el panel.
alter table public.projects add column if not exists contract_number text;

update public.projects p
set contract_number = c.contract_number
from public.contracts c
where p.contract_id = c.id
  and (p.contract_number is null or btrim(p.contract_number) = '');

-- 3. Aprobación: solo admin/gerencia, con validación del número de contrato.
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

-- 4. Rechazo: solo admin/gerencia.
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

commit;
