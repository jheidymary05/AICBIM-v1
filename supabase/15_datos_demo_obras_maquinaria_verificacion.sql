select jsonb_build_object(
  'proyectos_obra_demo', (
    select count(*) from public.projects where project_code like 'OBR-DEMO-%'
  ),
  'obras_demo', (
    select count(*) from public.obras where codigo like 'OBR-DEMO-%'
  ),
  'obras_demo_activas', (
    select count(*) from public.obras
    where codigo like 'OBR-DEMO-%' and estado = 'EN_EJECUCION'
  ),
  'centros_costo_obra_demo', (
    select count(*) from public.centros_costo
    where tipo = 'OBRA' and ref_id in (
      select id::text from public.obras where codigo like 'OBR-DEMO-%'
    )
  ),
  'presupuestos_obra_demo', (
    select count(*) from public.presupuestos p
    join public.obras o on o.id = p.obra_id
    where o.codigo like 'OBR-DEMO-%' and p.tipo = 'CONTRACTUAL'
  ),
  'presupuesto_total_demo', (
    select coalesce(sum(p.total), 0) from public.presupuestos p
    join public.obras o on o.id = p.obra_id
    where o.codigo like 'OBR-DEMO-%' and p.tipo = 'CONTRACTUAL'
  ),
  'monto_valorizado_demo', (
    select coalesce(sum(v.monto_periodo), 0)
    from public.valorizacion_partidas v
    join public.valorizaciones z on z.id = v.valorizacion_id
    join public.obras o on o.id = z.obra_id
    where o.codigo like 'OBR-DEMO-%' and z.estado = 'APROBADO'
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
  'costo_tareos_demo', (
    select coalesce(sum(t.costo_total), 0)
    from public.tareos t
    where t.observacion like 'TAR-DEMO-%' and t.deleted_at is null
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
  'partes_maquinaria_demo', (
    select count(*) from public.partes_maquinaria p
    join public.maquinaria m on m.id = p.equipo_id
    where m.codigo like 'MAQ-DEMO-%' and p.estado = 'APROBADO'
  ),
  'costos_maquinaria_demo', (
    select coalesce(sum(c.monto), 0) from public.costos_obra c
    where c.origen = 'DEMO_PARTE'
  ),
  'maquinaria_demo', (
    select count(*) from public.maquinaria where codigo like 'MAQ-DEMO-%'
  ),
  'maquinaria_demo_asignada', (
    select count(*) from public.maquinaria
    where codigo like 'MAQ-DEMO-%' and obra_actual_id is not null
  ),
  'maquinaria_demo_disponible', (
    select count(*) from public.maquinaria
    where codigo like 'MAQ-DEMO-%' and estado = 'DISPONIBLE'
  ),
  'maquinaria_demo_mantenimiento', (
    select count(*) from public.maquinaria
    where codigo like 'MAQ-DEMO-%' and estado = 'EN_MANTENIMIENTO'
  )
) as resultado;
