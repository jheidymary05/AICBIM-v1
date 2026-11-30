-- ============================================================================
-- VERIFICACIÓN · PARTE 8 FINANZAS Y REPORTES
-- Ejecutar después de supabase/finanzas_reportes.sql
-- ============================================================================

begin;

do $$
declare
  t text;
  tablas text[] := array[
    'configuracion_facturacion', 'comprobantes', 'comprobante_items',
    'cobros_comprobante', 'constancias_detraccion', 'pagos_cuenta_pagar',
    'cajas_chicas', 'caja_chica_movimientos', 'caja_chica_rendiciones'
  ];
  vistas text[] := array[
    'vw_cuentas_por_cobrar', 'vw_cuentas_por_pagar', 'vw_caja_chica_resumen',
    'vw_igv_mensual', 'vw_sencico_mensual', 'vw_rentabilidad_obra',
    'vw_dashboard_finanzas'
  ];
begin
  foreach t in array tablas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la tabla public.%', t;
    end if;
    if not exists (
      select 1 from pg_class c
      where c.oid = to_regclass('public.' || t) and c.relrowsecurity
    ) then
      raise exception 'La tabla public.% no tiene RLS activo', t;
    end if;
  end loop;

  foreach t in array vistas loop
    if to_regclass('public.' || t) is null then
      raise exception 'Falta la vista public.%', t;
    end if;
  end loop;
end $$;

do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'clients' and column_name = 'agente_retencion'
  ) then raise exception 'Falta clients.agente_retencion'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'clients' and column_name = 'retencion_pct'
  ) then raise exception 'Falta clients.retencion_pct'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'cuentas_por_pagar' and column_name = 'fecha_programada_pago'
  ) then raise exception 'Falta cuentas_por_pagar.fecha_programada_pago'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'cuentas_por_pagar' and column_name = 'orden_compra_id'
  ) then raise exception 'Falta cuentas_por_pagar.orden_compra_id'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'cuentas_por_pagar' and column_name = 'detraccion_tipo_id'
  ) then raise exception 'Falta cuentas_por_pagar.detraccion_tipo_id'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'comprobantes' and column_name = 'valorizacion_id'
  ) then raise exception 'Falta comprobantes.valorizacion_id'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'comprobantes' and column_name = 'valorizacion_alquiler_id'
  ) then raise exception 'Falta comprobantes.valorizacion_alquiler_id'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'comprobantes' and column_name = 'detraccion_codigo'
  ) then raise exception 'Falta comprobantes.detraccion_codigo'; end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'comprobantes' and column_name = 'neto_pagar'
  ) then raise exception 'Falta comprobantes.neto_pagar'; end if;
end $$;

do $$
declare
  f text;
  funciones text[] := array[
    'public.puede_ver_finanzas()',
    'public.puede_gestionar_finanzas()',
    'public.puede_aprobar_finanzas()',
    'public.crear_comprobante_desde_valorizacion(bigint,text,text)',
    'public.crear_comprobante_desde_alquiler(bigint,text,text)',
    'public.anular_comprobante(uuid,text)',
    'public.crear_nota_credito(uuid,text,text)',
    'public.registrar_cobro_comprobante(uuid,numeric,date,text,text)',
    'public.registrar_pago_cuenta_pagar(uuid,numeric,date,text,text)',
    'public.aprobar_gasto_caja_chica(uuid,text)',
    'public.crear_rendicion_caja_chica(uuid,date,date,numeric)',
    'public.aprobar_rendicion_caja_chica(uuid,text)'
  ];
begin
  foreach f in array funciones loop
    if to_regprocedure(f) is null then
      raise exception 'Falta la función %', f;
    end if;
  end loop;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_trigger
    where tgname = 'caja_chica_costos'
      and tgrelid = 'public.caja_chica_movimientos'::regclass
  ) then raise exception 'Falta el trigger caja_chica_costos'; end if;

  if not exists (
    select 1 from pg_trigger
    where tgname = 'caja_chica_costos_delete'
      and tgrelid = 'public.caja_chica_movimientos'::regclass
  ) then raise exception 'Falta el trigger caja_chica_costos_delete'; end if;
end $$;

do $$
begin
  if not exists (select 1 from storage.buckets where id = 'comprobantes' and not public) then
    raise exception 'Falta el bucket privado comprobantes';
  end if;
  if not exists (select 1 from storage.buckets where id = 'caja-chica' and not public) then
    raise exception 'Falta el bucket privado caja-chica';
  end if;
end $$;

do $$
declare
  v_count integer;
begin
  select count(*) into v_count
  from public.detraccion_tipos
  where codigo in ('CONSTRUCCION', 'ARRENDAMIENTO_BIENES', 'DEMAS_SERVICIOS')
    and activo and deleted_at is null;
  if v_count < 3 then
    raise exception 'Faltan tipos de detracción activos (encontrados: %)', v_count;
  end if;

  select count(*) into v_count
  from public.series_comprobantes
  where tipo in ('factura', 'boleta', 'nota_credito', 'nota_debito')
    and activo and deleted_at is null;
  if v_count < 4 then
    raise exception 'Faltan series de comprobantes activas (encontradas: %)', v_count;
  end if;

  select count(*) into v_count
  from public.configuracion_facturacion
  where id = 1 and deleted_at is null;
  if v_count <> 1 then
    raise exception 'Falta la fila única de configuración de facturación';
  end if;
end $$;

do $$
declare
  v_count integer;
begin
  select count(*) into v_count
  from pg_policies
  where schemaname = 'public'
    and tablename in (
      'configuracion_facturacion', 'comprobantes', 'comprobante_items',
      'cobros_comprobante', 'constancias_detraccion', 'pagos_cuenta_pagar',
      'cajas_chicas', 'caja_chica_movimientos', 'caja_chica_rendiciones'
    );
  if v_count < 15 then
    raise exception 'Faltan políticas RLS de finanzas (encontradas: %)', v_count;
  end if;

  select count(*) into v_count
  from pg_policies
  where schemaname = 'storage'
    and tablename = 'objects'
    and policyname in (
      'comprobantes_storage_select', 'comprobantes_storage_insert',
      'comprobantes_storage_update', 'comprobantes_storage_delete',
      'caja_chica_storage_select', 'caja_chica_storage_insert',
      'caja_chica_storage_update', 'caja_chica_storage_delete'
    );
  if v_count < 8 then
    raise exception 'Faltan políticas de Storage de finanzas (encontradas: %)', v_count;
  end if;
end $$;

commit;
