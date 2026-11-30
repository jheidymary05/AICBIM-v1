-- ================================================================
-- Funciones SQL exportadas desde el SQL Editor de Supabase
-- Proyecto: jvygjhlkompzylxtaynf.supabase.co
-- Exportación: select pg_get_functiondef(oid) from pg_proc
--              where pronamespace = 'public'::regnamespace;
-- Fecha: 2026-10-08
--
-- Pendiente de exportar al repo:
--   - DDL de tablas e índices (create table / create index)
--   - Políticas RLS (create policy / alter table ... enable row level security)
-- ================================================================

CREATE OR REPLACE FUNCTION public.approve_quotation(
  p_quotation_id uuid,
  p_contract_number text,
  p_coordinator_name text DEFAULT NULL::text,
  p_coordinator_phone text DEFAULT NULL::text
)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_quotation record;
  v_contract_id uuid;
  v_project_code text;
begin
  -- Seguridad: solo Administración y Gerencia (security definer salta RLS)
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

  update quotations set status = 'aprobada', contract_id = v_contract_id where id = p_quotation_id;

  return v_contract_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_client_id uuid;
begin
  -- Flujo B: el staff ya había cargado a este cliente con el mismo correo
  update public.clients
  set auth_user_id = new.id
  where lower(email) = lower(new.email)
    and auth_user_id is null
  returning id into v_client_id;

  if v_client_id is not null then
    -- La app actual filtra proyectos por user_id, así que se enlazan también
    update public.projects
    set user_id = new.id
    where client_id = v_client_id and user_id is null;
    return new;
  end if;

  -- Flujo A: cliente nuevo que se registra desde la app
  insert into public.clients (auth_user_id, client_type, full_name, company_name, document_type, document_number, phone, email)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'client_type', 'empresa'),
    coalesce(nullif(new.raw_user_meta_data->>'full_name', ''), 'Sin nombre'),
    nullif(new.raw_user_meta_data->>'company', ''),
    case when coalesce(new.raw_user_meta_data->>'client_type', 'empresa') = 'natural' then 'DNI' else 'RUC' end,
    coalesce(nullif(new.raw_user_meta_data->>'document_number', ''), '00000000'),
    nullif(new.raw_user_meta_data->>'phone', ''),
    new.email
  )
  on conflict do nothing;

  return new;
exception when others then
  -- Si algo falla aquí, el registro del usuario NO debe bloquearse
  raise warning 'handle_new_user falló para %: %', new.id, sqlerrm;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reject_quotation(
  p_quotation_id uuid,
  p_reason text DEFAULT NULL::text
)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
