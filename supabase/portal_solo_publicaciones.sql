-- ================================================================
-- AIC BIM · Bloqueo estricto del portal de clientes
--
-- OBJETIVO
-- Que la app de clientes no pueda leer nada que no esté en `publicaciones`.
-- Ejecutar SOLO cuando la app móvil ya lea snapshots publicados (Parte 5).
-- Si se ejecuta antes, la app actual dejará de ver proyectos, contratos,
-- cotizaciones, documentos e hitos de pago.
--
-- Idempotente. Ejecutar en Supabase → SQL Editor.
-- ================================================================

begin;

do $$
declare
  p record;
  t text;
begin
  foreach t in array array['projects', 'contracts', 'quotations', 'documents', 'payment_milestones'] loop
    for p in
      select policyname
      from pg_policies
      where schemaname = 'public'
        and tablename = t
        and (
          policyname ilike '%cliente%'
          or policyname ilike '%usuario%'
          or policyname ilike '%user%'
        )
        and policyname not ilike '%staff%'
        and policyname not ilike '%admin%'
        and policyname not ilike '%gerencia%'
        and policyname not ilike '%perm%'
    loop
      execute format('drop policy %I on public.%I', p.policyname, t);
    end loop;
  end loop;
end $$;

-- Políticas conocidas con nombres que no siguen los patrones anteriores.
drop policy if exists "Cliente ve sus propios contratos" on public.contracts;
drop policy if exists "Cliente ve documentos de sus proyectos" on public.documents;
drop policy if exists "Cliente ve hitos de pago de sus contratos" on public.payment_milestones;
drop policy if exists "Cliente ve sus propias cotizaciones" on public.quotations;
drop policy if exists "Cliente crea sus propias cotizaciones" on public.quotations;
drop policy if exists projects_select_cliente on public.projects;
drop policy if exists projects_insert_cliente on public.projects;
drop policy if exists projects_update_cliente on public.projects;

-- El cliente conserva la lectura de su propia ficha y de las publicaciones.
-- Cualquier otra lectura queda denegada por RLS.

commit;
