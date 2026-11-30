-- ============================================================================
-- Seguridad de la tabla projects
-- Reemplaza las políticas duplicadas por un conjunto mínimo y agrega un candado
-- por columna: un cliente solo puede cambiar SUS consultas, no el estado, el
-- avance, la fecha, el contrato ni el coordinador de su proyecto.
-- ============================================================================

begin;

-- 1. Quitar TODAS las políticas actuales de projects (sin depender de sus nombres)
do $$
declare
  p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'projects'
  loop
    execute format('drop policy %I on public.projects', p.policyname);
  end loop;
end
$$;

alter table public.projects enable row level security;

-- 2. Leer: el cliente ve lo suyo; el personal ve todo
create policy projects_select_cliente on public.projects
  for select to authenticated
  using (
    auth.uid() = user_id
    or exists (select 1 from public.clients c where c.id = projects.client_id and c.auth_user_id = auth.uid())
  );

create policy projects_select_staff on public.projects
  for select to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 3. Crear: el cliente solo puede crear una solicitud "En revisión" a su nombre.
--    (Temporal: se elimina cuando la app guarde las cotizaciones en "quotations".)
create policy projects_insert_cliente on public.projects
  for insert to authenticated
  with check (auth.uid() = user_id and status = 'En revisión');

create policy projects_insert_staff on public.projects
  for insert to authenticated
  with check (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 4. Editar: el cliente sobre lo suyo (el candado de columnas está en el paso 6); el personal, todo
create policy projects_update_cliente on public.projects
  for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy projects_update_staff on public.projects
  for update to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid()))
  with check (exists (select 1 from public.staff_profiles s where s.id = auth.uid()));

-- 5. Borrar: solo un administrador (los clientes ya no pueden borrar proyectos)
create policy projects_delete_admin on public.projects
  for delete to authenticated
  using (exists (select 1 from public.staff_profiles s where s.id = auth.uid() and s.role = 'admin'));

-- 6. Candado por columna: un cliente solo puede modificar los campos de su consulta
create or replace function public.protect_project_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_editable text[] := array['client_feedback', 'feedback_type', 'feedback_location', 'feedback_priority'];
begin
  -- Sin sesión de usuario (editor SQL o servidor de confianza): no se restringe
  if auth.uid() is null then
    return new;
  end if;

  -- El personal interno puede cambiar cualquier dato
  if exists (select 1 from public.staff_profiles where id = auth.uid()) then
    return new;
  end if;

  -- El cliente solo puede cambiar los campos de su consulta
  if (to_jsonb(new) - v_editable) is distinct from (to_jsonb(old) - v_editable) then
    raise exception 'Solo el personal de AIC BIM puede modificar el estado, el avance o los datos del proyecto.';
  end if;

  return new;
end;
$$;

drop trigger if exists protect_project_columns on public.projects;
create trigger protect_project_columns
  before update on public.projects
  for each row execute function public.protect_project_columns();

-- 7. Las funciones de aprobar y rechazar solo las puede llamar quien inició sesión
revoke execute on function public.approve_quotation(uuid, text, text, text) from public, anon;
revoke execute on function public.reject_quotation(uuid, text) from public, anon;
grant execute on function public.approve_quotation(uuid, text, text, text) to authenticated;
grant execute on function public.reject_quotation(uuid, text) to authenticated;

commit;
