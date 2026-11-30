-- ================================================================
-- Módulo Contratos: lectura para todo el staff, gestión para
-- Administración y Gerencia. Ejecutar en Supabase → SQL Editor.
-- ================================================================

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

-- La política de clientes para ver sus propios contratos se mantiene.
-- approve_quotation() es security definer, por lo que sigue creando
-- contratos aunque el usuario que aprueba no sea admin/gerencia.
