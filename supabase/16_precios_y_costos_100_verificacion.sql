begin;

update public.servicios_catalogo s
set precio_referencial = v.precio,
    activo = true,
    deleted_at = null,
    updated_at = now()
from (values
  ('BIM-MOD-001', 25.00),
  ('BIM-MOD-002', 18.00),
  ('BIM-MOD-003', 12.00),
  ('BIM-COORD-001', 3500.00),
  ('BIM-4D-001', 4500.00),
  ('BIM-5D-001', 4000.00),
  ('BIM-DOSSIER-001', 15000.00),
  ('BIM-BEP-001', 48000.00),
  ('BIM-HORA-001', 85.00),
  ('OBRA-EJEC-001', 1600.00),
  ('OBRA-SUP-001', 6500.00),
  ('OBRA-APU-001', 2500.00),
  ('MAQ-ALQ-001', 275.00),
  ('MAQ-CARGADOR-001', 215.00),
  ('MAQ-RODILLO-001', 140.00),
  ('MAQ-VOLQUETE-001', 130.00),
  ('MAQ-GRUA-001', 320.00)
) as v(codigo, precio)
where s.codigo = v.codigo;

update public.servicios_catalogo
set activo = false,
    updated_at = now()
where deleted_at is null
  and activo
  and coalesce(precio_referencial, 0) <= 0;

update public.solicitudes_servicio
set precio_ingeniero = coalesce(
      nullif(precio_ingeniero, 0),
      case id
        when 'b1000000-0000-4000-8000-000000000001' then 185.00
        when 'b1000000-0000-4000-8000-000000000002' then 185.00
        when 'b1000000-0000-4000-8000-000000000003' then 25800.00
      end
    ),
    precio_aprobado = coalesce(
      nullif(precio_aprobado, 0),
      case when id = 'b1000000-0000-4000-8000-000000000003' then 25800.00 else precio_aprobado end
    ),
    updated_at = now()
where id in (
  'b1000000-0000-4000-8000-000000000001',
  'b1000000-0000-4000-8000-000000000002',
  'b1000000-0000-4000-8000-000000000003'
)
  and (
    coalesce(precio_ingeniero, 0) <= 0
    or (estado in ('APROBADA', 'PUBLICADA', 'ACEPTADA') and coalesce(precio_aprobado, 0) <= 0)
  );

do $$
declare
  v_servicios_cero integer;
  v_solicitudes_sin_precio integer;
  v_cotizaciones_sin_total integer;
  v_obras_sin_presupuesto integer;
  v_obras_rentabilidad_real integer;
  v_trabajadores_demo integer;
  v_tareos_demo integer;
  v_tareos_demo_con_detalle integer;
  v_comprobantes_demo integer;
  v_cobros_demo integer;
  v_cuentas_por_pagar_demo integer;
  v_pagos_demo integer;
  v_aprobaciones_demo_obra_valida integer;
  v_aprobaciones_demo_titulo_inconsistente integer;
  v_publicaciones_demo_obra_valida integer;
  v_contratos_sin_procedencia integer;
  v_cotizaciones_aceptadas_sin_contrato integer;
  v_contrato_alquiler_demo_valido integer;
  v_maquinaria_sin_costo integer;
  v_maquinaria_sin_ingreso integer;
  v_asignaciones_sin_contrato integer;
begin
  select count(*) into v_servicios_cero
  from public.servicios_catalogo
  where deleted_at is null and activo and coalesce(precio_referencial, 0) <= 0;

  select count(*) into v_solicitudes_sin_precio
  from public.solicitudes_servicio
  where id::text like 'b1000000-%'
    and (coalesce(precio_ingeniero, 0) <= 0
      or (estado in ('APROBADA', 'PUBLICADA', 'ACEPTADA') and coalesce(precio_aprobado, 0) <= 0));

  select count(*) into v_cotizaciones_sin_total
  from public.quotations
  where coalesce(servicio_precio_referencial, 0) > 0
    and coalesce(estimated_area, 0) > 0
    and coalesce(total, 0) <= 0;

  select count(*) into v_obras_sin_presupuesto
  from public.vw_obras_resumen
  where id in (select id from public.obras where codigo like 'OBR-DEMO-%')
    and (coalesce(presupuesto_total, 0) <= 0 or coalesce(monto_valorizado, 0) <= 0);

  select count(*) into v_obras_rentabilidad_real
  from public.vw_rentabilidad_obra
  where project_code like 'OBR-DEMO-%'
    and coalesce(facturado, 0) > 0
    and coalesce(total_costos, 0) > 0
    and coalesce(margen_real, 0) > 0;

  select count(*) into v_trabajadores_demo
  from public.trabajadores
  where documento like 'PER-DEMO-%' and deleted_at is null;

  select count(*) into v_tareos_demo
  from public.tareos
  where observacion like 'TAR-DEMO-%' and deleted_at is null;

  select count(*) into v_tareos_demo_con_detalle
  from public.tareos t
  where t.observacion like 'TAR-DEMO-%'
    and t.deleted_at is null
    and exists (
      select 1 from public.tareo_detalle d
      where d.tareo_id = t.id and d.deleted_at is null
    );

  select count(*) into v_comprobantes_demo
  from public.comprobantes
  where numero like 'DEMO-OBR-DEMO-%'
    and estado = 'EMITIDA'
    and deleted_at is null;

  select count(*) into v_cobros_demo
  from public.cobros_comprobante
  where referencia like 'DEMO-COBRO-%' and deleted_at is null;

  select count(*) into v_cuentas_por_pagar_demo
  from public.cuentas_por_pagar
  where origen = 'DEMO_FINANZAS' and deleted_at is null;

  select count(*) into v_pagos_demo
  from public.pagos_cuenta_pagar
  where referencia like 'DEMO-PAGO-%'
    and estado = 'PAGADO'
    and deleted_at is null;

  select count(*) into v_aprobaciones_demo_obra_valida
  from public.aprobaciones a
  join public.projects p on p.id = a.obra_id
  where a.id::text like 'a1000000-%' and p.service_line = 'obra';

  select count(*) into v_aprobaciones_demo_titulo_inconsistente
  from public.aprobaciones a
  where a.id::text like 'a1000000-%'
    and coalesce(a.titulo, '') not like '%OBR-DEMO-001%';

  select count(*) into v_publicaciones_demo_obra_valida
  from public.publicaciones pu
  join public.aprobaciones a on a.id = pu.aprobacion_id
  join public.projects p on p.id = pu.obra_id
  where a.id::text like 'a1000000-%'
    and p.project_code = 'OBR-DEMO-001'
    and p.service_line = 'obra';

  select count(*) into v_maquinaria_sin_costo
  from public.vw_flota_resumen
  where codigo like 'MAQ-DEMO-%'
    and coalesce(costo_mes, 0) <= 0;

  select count(*) into v_maquinaria_sin_ingreso
  from public.vw_flota_resumen
  where codigo like 'MAQ-DEMO-%'
    and estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA')
    and coalesce(ingreso_mes, 0) <= 0;

  select count(*) into v_asignaciones_sin_contrato
  from public.asignacion_equipo
  where modalidad = 'ALQUILER_TERCERO'
    and estado <> 'CANCELADA'
    and cliente_id is not null
    and contrato_id is null;

  select count(*) into v_contratos_sin_procedencia
  from public.contracts
  where origen is null
     or cotizacion_id is null
     or (origen = 'SOLICITUD' and solicitud_id is null);

  select count(*) into v_cotizaciones_aceptadas_sin_contrato
  from public.quotations
  where estado_comercial = 'ACEPTADA_CLIENTE'
    and contract_id is null;

  select count(*) into v_contrato_alquiler_demo_valido
  from public.contracts
  where id = 'e1000000-0000-4000-8000-000000000001'
    and origen = 'SOLICITUD'
    and solicitud_id = 'b1000000-0000-4000-8000-000000000004'
    and cotizacion_id = 'b2000000-0000-4000-8000-000000000003';

  if v_servicios_cero > 0 then
    raise exception 'FALLO: % servicios activos siguen sin precio.', v_servicios_cero;
  end if;
  if v_solicitudes_sin_precio > 0 then
    raise exception 'FALLO: % solicitudes siguen sin precio.', v_solicitudes_sin_precio;
  end if;
  if v_cotizaciones_sin_total > 0 then
    raise exception 'FALLO: % cotizaciones tienen precio y metrado pero total en cero.', v_cotizaciones_sin_total;
  end if;
  if v_obras_sin_presupuesto > 0 then
    raise exception 'FALLO: % obras tienen presupuesto o valorización en cero.', v_obras_sin_presupuesto;
  end if;
  if v_obras_rentabilidad_real < 5 then
    raise exception 'FALLO: solo % de 5 obras demo tienen facturado, costo y margen reales.', v_obras_rentabilidad_real;
  end if;
  if v_trabajadores_demo < 5 then
    raise exception 'FALLO: solo % de 5 trabajadores demo están activos.', v_trabajadores_demo;
  end if;
  if v_tareos_demo < 5 then
    raise exception 'FALLO: solo % de 5 tareas demo están activas.', v_tareos_demo;
  end if;
  if v_tareos_demo_con_detalle < 5 then
    raise exception 'FALLO: solo % de 5 tareas demo tienen detalle de cuadrilla.', v_tareos_demo_con_detalle;
  end if;
  if v_comprobantes_demo < 5 then
    raise exception 'FALLO: solo % de 5 comprobantes demo están emitidos.', v_comprobantes_demo;
  end if;
  if v_cobros_demo < 5 then
    raise exception 'FALLO: solo % de 5 cobros demo están registrados.', v_cobros_demo;
  end if;
  if v_cuentas_por_pagar_demo < 5 then
    raise exception 'FALLO: solo % de 5 cuentas por pagar demo están registradas.', v_cuentas_por_pagar_demo;
  end if;
  if v_pagos_demo < 2 then
    raise exception 'FALLO: solo % de 2 pagos demo están registrados.', v_pagos_demo;
  end if;
  if v_aprobaciones_demo_obra_valida < 7 then
    raise exception 'FALLO: solo % de 7 aprobaciones demo apuntan a una obra civil.', v_aprobaciones_demo_obra_valida;
  end if;
  if v_aprobaciones_demo_titulo_inconsistente > 0 then
    raise exception 'FALLO: % aprobaciones demo tienen un título que no concuerda con OBR-DEMO-001.', v_aprobaciones_demo_titulo_inconsistente;
  end if;
  if v_publicaciones_demo_obra_valida < 2 then
    raise exception 'FALLO: solo % de 2 publicaciones demo apuntan a OBR-DEMO-001.', v_publicaciones_demo_obra_valida;
  end if;
  if v_maquinaria_sin_costo > 0 then
    raise exception 'FALLO: % maquinarias tienen costo mensual en cero.', v_maquinaria_sin_costo;
  end if;
  if v_maquinaria_sin_ingreso > 0 then
    raise exception 'FALLO: % maquinarias tienen ingreso mensual en cero.', v_maquinaria_sin_ingreso;
  end if;
  if v_asignaciones_sin_contrato > 0 then
    raise exception 'FALLO: % asignaciones de alquiler a terceros no tienen contrato.', v_asignaciones_sin_contrato;
  end if;
  if v_contratos_sin_procedencia > 0 then
    raise exception 'FALLO: % contratos no nacen de una solicitud/cotización.', v_contratos_sin_procedencia;
  end if;
  if v_cotizaciones_aceptadas_sin_contrato > 0 then
    raise exception 'FALLO: % cotizaciones aceptadas por el cliente no tienen contrato.', v_cotizaciones_aceptadas_sin_contrato;
  end if;
  if v_contrato_alquiler_demo_valido <> 1 then
    raise exception 'FALLO: el contrato demo de alquiler no nace de su solicitud/cotización.';
  end if;
end $$;

select jsonb_build_object(
  'servicios_activos', (
    select count(*) from public.servicios_catalogo
    where deleted_at is null and activo
  ),
  'servicios_precio_min', (
    select min(precio_referencial) from public.servicios_catalogo
    where deleted_at is null and activo
  ),
  'servicios_precio_max', (
    select max(precio_referencial) from public.servicios_catalogo
    where deleted_at is null and activo
  ),
  'solicitudes_sin_precio', (
    select count(*) from public.solicitudes_servicio
    where id::text like 'b1000000-%' and coalesce(precio_ingeniero, 0) <= 0
  ),
  'asignaciones_alquiler_sin_contrato', (
    select count(*) from public.asignacion_equipo
    where modalidad = 'ALQUILER_TERCERO'
      and estado <> 'CANCELADA'
      and cliente_id is not null
      and contrato_id is null
  ),
  'contratos_sin_procedencia', (
    select count(*) from public.contracts
    where origen is null
       or cotizacion_id is null
       or (origen = 'SOLICITUD' and solicitud_id is null)
  ),
  'cotizaciones_aceptadas_sin_contrato', (
    select count(*) from public.quotations
    where estado_comercial = 'ACEPTADA_CLIENTE'
      and contract_id is null
  ),
  'contrato_alquiler_demo_valido', (
    select count(*) from public.contracts
    where id = 'e1000000-0000-4000-8000-000000000001'
      and origen = 'SOLICITUD'
      and solicitud_id = 'b1000000-0000-4000-8000-000000000004'
      and cotizacion_id = 'b2000000-0000-4000-8000-000000000003'
  ),
  'cotizaciones_sin_total', (
    select count(*) from public.quotations
    where coalesce(servicio_precio_referencial, 0) > 0
      and coalesce(estimated_area, 0) > 0
      and coalesce(total, 0) <= 0
  ),
  'presupuesto_total_demo', (
    select coalesce(sum(presupuesto_total), 0) from public.vw_obras_resumen
    where id in (select id from public.obras where codigo like 'OBR-DEMO-%')
  ),
  'monto_valorizado_demo', (
    select coalesce(sum(monto_valorizado), 0) from public.vw_obras_resumen
    where id in (select id from public.obras where codigo like 'OBR-DEMO-%')
  ),
  'obras_demo_rentabilidad_real', (
    select count(*) from public.vw_rentabilidad_obra
    where project_code like 'OBR-DEMO-%'
      and coalesce(facturado, 0) > 0
      and coalesce(total_costos, 0) > 0
      and coalesce(margen_real, 0) > 0
  ),
  'trabajadores_demo', (
    select count(*) from public.trabajadores
    where documento like 'PER-DEMO-%' and deleted_at is null
  ),
  'tareos_demo', (
    select count(*) from public.tareos
    where observacion like 'TAR-DEMO-%' and deleted_at is null
  ),
  'tareos_demo_con_detalle', (
    select count(*) from public.tareos t
    where t.observacion like 'TAR-DEMO-%'
      and t.deleted_at is null
      and exists (
        select 1 from public.tareo_detalle d
        where d.tareo_id = t.id and d.deleted_at is null
      )
  ),
  'comprobantes_demo_emitidos', (
    select count(*) from public.comprobantes
    where numero like 'DEMO-OBR-DEMO-%'
      and estado = 'EMITIDA'
      and deleted_at is null
  ),
  'cobros_demo', (
    select count(*) from public.cobros_comprobante
    where referencia like 'DEMO-COBRO-%' and deleted_at is null
  ),
  'cobrado_demo', (
    select coalesce(sum(monto), 0) from public.cobros_comprobante
    where referencia like 'DEMO-COBRO-%' and deleted_at is null
  ),
  'cuentas_por_pagar_demo', (
    select count(*) from public.cuentas_por_pagar
    where origen = 'DEMO_FINANZAS' and deleted_at is null
  ),
  'pagos_demo', (
    select count(*) from public.pagos_cuenta_pagar
    where referencia like 'DEMO-PAGO-%'
      and estado = 'PAGADO'
      and deleted_at is null
  ),
  'pagado_demo', (
    select coalesce(sum(monto), 0) from public.pagos_cuenta_pagar
    where referencia like 'DEMO-PAGO-%'
      and estado = 'PAGADO'
      and deleted_at is null
  ),
  'aprobaciones_demo_obra_valida', (
    select count(*) from public.aprobaciones a
    join public.projects p on p.id = a.obra_id
    where a.id::text like 'a1000000-%' and p.service_line = 'obra'
  ),
  'aprobaciones_demo_titulo_inconsistente', (
    select count(*) from public.aprobaciones a
    where a.id::text like 'a1000000-%'
      and coalesce(a.titulo, '') not like '%OBR-DEMO-001%'
  ),
  'publicaciones_demo_obra_valida', (
    select count(*) from public.publicaciones pu
    join public.aprobaciones a on a.id = pu.aprobacion_id
    join public.projects p on p.id = pu.obra_id
    where a.id::text like 'a1000000-%'
      and p.project_code = 'OBR-DEMO-001'
      and p.service_line = 'obra'
  ),
  'costo_maquinaria_demo', (
    select coalesce(sum(costo_mes), 0) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%'
  ),
  'ingreso_maquinaria_demo', (
    select coalesce(sum(ingreso_mes), 0) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%'
  ),
  'maquinaria_sin_costo', (
    select count(*) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%' and coalesce(costo_mes, 0) <= 0
  ),
  'maquinaria_sin_ingreso', (
    select count(*) from public.vw_flota_resumen
    where codigo like 'MAQ-DEMO-%'
      and estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA')
      and coalesce(ingreso_mes, 0) <= 0
  )
) as resultado;

commit;
