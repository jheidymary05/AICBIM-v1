do $$
declare
  v_faltan text[] := array[]::text[];
  v_objeto text;
begin
  foreach v_objeto in array array[
    'public.solicitudes_servicio',
    'public.cliente_solicitar_servicio',
    'public.preciar_solicitud_servicio',
    'public.aprobar_precio_solicitud_servicio',
    'public.rechazar_solicitud_servicio'
  ] loop
    if v_objeto like 'public.%_%' and strpos(v_objeto, '.') > 0 and v_objeto not like 'public.solicitudes_servicio' then
      if to_regprocedure(v_objeto || '(uuid, numeric, uuid, text)') is null
         and to_regprocedure(v_objeto || '(uuid, numeric)') is null
         and to_regprocedure(v_objeto || '(uuid, text)') is null
         and to_regprocedure(v_objeto || '(text, text, text, text, numeric, text, date, uuid)') is null then
        v_faltan := array_append(v_faltan, v_objeto);
      end if;
    elsif to_regclass(v_objeto) is null then
      v_faltan := array_append(v_faltan, v_objeto);
    end if;
  end loop;

  if coalesce(array_length(v_faltan, 1), 0) > 0 then
    raise exception 'Faltan objetos de solicitudes de servicio: %', array_to_string(v_faltan, ', ');
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'quotations' and column_name = 'solicitud_id'
  ) then
    raise exception 'Falta quotations.solicitud_id';
  end if;

  if not (
    select rowsecurity from pg_tables
    where schemaname = 'public' and tablename = 'solicitudes_servicio'
  ) then
    raise exception 'solicitudes_servicio no tiene RLS activo';
  end if;
end $$;

select jsonb_build_object(
  'tabla', 'solicitudes_servicio',
  'rls', (select rowsecurity from pg_tables where schemaname = 'public' and tablename = 'solicitudes_servicio'),
  'politicas', (select count(*) from pg_policies where schemaname = 'public' and tablename = 'solicitudes_servicio'),
  'permisos', (select count(*) from public.permisos where codigo like 'solicitud.%'),
  'funciones', (
    select count(*) from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'cliente_solicitar_servicio', 'preciar_solicitud_servicio',
      'aprobar_precio_solicitud_servicio', 'rechazar_solicitud_servicio'
    )
  ),
  'cotizaciones_vinculadas', (select count(*) from public.quotations where solicitud_id is not null)
) as resultado;
