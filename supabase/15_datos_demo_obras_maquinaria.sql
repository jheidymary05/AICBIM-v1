begin;

do $$
declare
  v_item jsonb;
  v_proyecto_id bigint;
  v_cliente_id uuid;
  v_fecha_inicio date;
  v_fecha_fin date;
  v_residente uuid;
  v_presupuesto_id uuid;
  v_partida_id uuid;
  v_valorizacion_id bigint;
  v_total numeric(14,2);
  v_costo_directo numeric(14,2);
  v_gastos_generales numeric(14,2);
  v_utilidad numeric(14,2);
  v_subtotal numeric(14,2);
  v_igv numeric(14,2);
  v_monto_valorizado numeric(14,2);
  v_proveedor_id uuid;
begin
  perform set_config('aicbim.aprobacion_sync', 'on', true);

  insert into public.proveedores (
    id, ruc, razon_social, nombre_comercial, tipo, activo
  )
  values (
    'a9000000-0000-4000-8000-000000000001',
    '20999999999',
    'Proveedor DEMO · Flujo Finanzas',
    'DEMO FINANZAS',
    'SERVICIOS',
    true
  )
  on conflict (ruc) where ruc is not null and deleted_at is null do update
  set razon_social = excluded.razon_social,
      nombre_comercial = excluded.nombre_comercial,
      tipo = excluded.tipo,
      activo = true,
      deleted_at = null
  returning id into v_proveedor_id;

  if v_proveedor_id is null then
    select id into v_proveedor_id
    from public.proveedores
    where ruc = '20999999999' and deleted_at is null
    limit 1;
  end if;

  select id into v_residente
  from public.staff_profiles
  where upper(coalesce(role, '')) in ('RES', 'RESIDENTE')
     or lower(coalesce(role, '')) in ('residente', 'res')
  order by full_name
  limit 1;

  for v_item in
    select * from (values
      ('{"code":"OBR-DEMO-001","title":"Residencial Las Palmeras · Obra demo 01","offset":-12,"plazo":120,"monto":1850000,"estado":"EN_EJECUCION"}'::jsonb),
      ('{"code":"OBR-DEMO-002","title":"Edificio Aurora · Obra demo 02","offset":-5,"plazo":90,"monto":960000,"estado":"EN_EJECUCION"}'::jsonb),
      ('{"code":"OBR-DEMO-003","title":"Nave Industrial Sur · Obra demo 03","offset":20,"plazo":150,"monto":2450000,"estado":"PLANIFICADO"}'::jsonb),
      ('{"code":"OBR-DEMO-004","title":"Remodelación Oficina Central · Obra demo 04","offset":8,"plazo":60,"monto":430000,"estado":"PLANIFICADO"}'::jsonb),
      ('{"code":"OBR-DEMO-005","title":"Puente Peatonal Este · Obra demo 05","offset":-40,"plazo":180,"monto":3120000,"estado":"PAUSADO"}'::jsonb)
    ) as demo(item)
  loop
    v_fecha_inicio := current_date + (v_item ->> 'offset')::integer;
    v_fecha_fin := v_fecha_inicio + (v_item ->> 'plazo')::integer;

    insert into public.projects (
      project_code, title, discipline, status, progress,
      user_id, client_id, service_line, linea_negocio, tipo,
      contract_id, contract_number, estado,
      fecha_inicio, fecha_fin, plazo_dias, monto_contrato,
      residente_id, supervisor_externo, fecha_entrega_terreno
    )
    select
      v_item ->> 'code',
      v_item ->> 'title',
      'Obras Civiles',
      'En progreso',
      case v_item ->> 'estado'
        when 'CERRADO' then 1
        when 'EN_EJECUCION' then 0.35
        when 'PAUSADO' then 0.20
        else 0.05
      end,
      (select auth_user_id from public.clients order by created_at limit 1),
      (select id from public.clients order by created_at limit 1),
      'obra',
      'OBRA',
      'OBRA',
      null,
      null,
      v_item ->> 'estado',
      v_fecha_inicio,
      v_fecha_fin,
      (v_item ->> 'plazo')::integer,
      (v_item ->> 'monto')::numeric,
      v_residente,
      'Supervisor externo demo',
      v_fecha_inicio
    where not exists (
      select 1
      from public.projects p
      where p.project_code = v_item ->> 'code'
    )
    returning id into v_proyecto_id;

    if v_proyecto_id is null then
      select id into v_proyecto_id
      from public.projects
      where project_code = v_item ->> 'code'
      limit 1;
    end if;

    insert into public.obras (
      id, proyecto_id, codigo, nombre, residente_id, supervisor_externo,
      plazo_dias, fecha_inicio, fecha_fin, fecha_entrega_terreno,
      monto_contrato, estado, created_by
    )
    values (
      v_proyecto_id,
      v_proyecto_id,
      v_item ->> 'code',
      v_item ->> 'title',
      v_residente,
      'Supervisor externo demo',
      (v_item ->> 'plazo')::integer,
      v_fecha_inicio,
      v_fecha_fin,
      v_fecha_inicio,
      (v_item ->> 'monto')::numeric,
      v_item ->> 'estado',
      null
    )
    on conflict (proyecto_id) do update
    set codigo = excluded.codigo,
        nombre = excluded.nombre,
        residente_id = excluded.residente_id,
        supervisor_externo = excluded.supervisor_externo,
        plazo_dias = excluded.plazo_dias,
        fecha_inicio = excluded.fecha_inicio,
        fecha_fin = excluded.fecha_fin,
        fecha_entrega_terreno = excluded.fecha_entrega_terreno,
        monto_contrato = excluded.monto_contrato,
        estado = excluded.estado,
        updated_at = now();

    insert into public.centros_costo (tipo, ref_id, nombre)
    values ('OBRA', v_proyecto_id::text, v_item ->> 'title')
    on conflict (tipo, ref_id) do nothing;

    update public.projects
    set centro_costo_id = v_proyecto_id
    where id = v_proyecto_id
      and centro_costo_id is null;

    v_total := (v_item ->> 'monto')::numeric(14,2);
    v_costo_directo := round(v_total / 1.38, 2);
    v_gastos_generales := round(v_costo_directo * 0.10, 2);
    v_utilidad := round(v_costo_directo * 0.10, 2);
    v_subtotal := v_costo_directo + v_gastos_generales + v_utilidad;
    v_igv := round(v_subtotal * 0.18, 2);
    v_total := v_subtotal + v_igv;
    v_monto_valorizado := round(v_total * 0.20, 2);

    insert into public.presupuestos (
      id, obra_id, tipo, revision, estado, moneda, origen,
      gastos_generales_pct, utilidad_pct, igv_pct,
      costo_directo, gastos_generales, utilidad, subtotal, igv, total,
      aprobado_en, publicado_en
    )
    values (
      gen_random_uuid(), v_proyecto_id, 'CONTRACTUAL', 1, 'PUBLICADO', 'PEN', 'MANUAL',
      10, 10, 18,
      v_costo_directo, v_gastos_generales, v_utilidad, v_subtotal, v_igv, v_total,
      now(), now()
    )
    on conflict (obra_id, tipo, revision) do update
    set estado = excluded.estado,
        costo_directo = excluded.costo_directo,
        gastos_generales = excluded.gastos_generales,
        utilidad = excluded.utilidad,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        publicado_en = excluded.publicado_en
    returning id into v_presupuesto_id;

    insert into public.presupuesto_partidas (
      id, presupuesto_id, codigo, descripcion, unidad, metrado,
      precio_unitario, parcial, es_titulo, nivel, orden, centro_costo_id
    )
    values (
      gen_random_uuid(), v_presupuesto_id, '01', 'Partida única · demo', 'glb', 1,
      v_costo_directo, v_costo_directo, false, 1, 1, v_proyecto_id
    )
    on conflict (presupuesto_id, codigo) do update
    set descripcion = excluded.descripcion,
        unidad = excluded.unidad,
        metrado = excluded.metrado,
        precio_unitario = excluded.precio_unitario,
        parcial = excluded.parcial,
        centro_costo_id = excluded.centro_costo_id
    returning id into v_partida_id;

    insert into public.valorizaciones (
      obra_id, numero, periodo_inicio, periodo_fin, fecha, estado, moneda,
      metrado_valorizado, acumulado_actual, avance_pct, retencion_pct,
      subtotal, igv_pct, igv, total, cliente_estado, aprobado_en, publicado_en
    )
    values (
      v_proyecto_id, 1,
      date_trunc('month', current_date)::date,
      (date_trunc('month', current_date) + interval '1 month - 1 day')::date,
      current_date, 'APROBADO', 'PEN',
      1, v_monto_valorizado, 20, 5,
      v_monto_valorizado, 18, round(v_monto_valorizado * 0.18, 2),
      v_monto_valorizado + round(v_monto_valorizado * 0.18, 2),
      'CONFORME', now(), now()
    )
    on conflict (obra_id, numero) do update
    set estado = excluded.estado,
        fecha = excluded.fecha,
        metrado_valorizado = excluded.metrado_valorizado,
        acumulado_actual = excluded.acumulado_actual,
        avance_pct = excluded.avance_pct,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        cliente_estado = excluded.cliente_estado,
        publicado_en = excluded.publicado_en
    returning id into v_valorizacion_id;

    insert into public.valorizacion_partidas (
      id, valorizacion_id, partida_id, metrado_periodo, metrado_acumulado,
      precio_unitario, monto_periodo, monto_acumulado, avance_pct, centro_costo_id
    )
    values (
      gen_random_uuid(), v_valorizacion_id, v_partida_id, 0.20, 0.20,
      v_costo_directo, v_monto_valorizado, v_monto_valorizado, 20, v_proyecto_id
    )
    on conflict (valorizacion_id, partida_id) do update
    set metrado_periodo = excluded.metrado_periodo,
        metrado_acumulado = excluded.metrado_acumulado,
        precio_unitario = excluded.precio_unitario,
        monto_periodo = excluded.monto_periodo,
        monto_acumulado = excluded.monto_acumulado,
        avance_pct = excluded.avance_pct,
        centro_costo_id = excluded.centro_costo_id;

    update public.valorizaciones
    set facturada = true, facturada_en = now()
    where id = v_valorizacion_id
      and not coalesce(facturada, false);

    insert into public.comprobantes (
      tipo, origen, origen_id, cliente_id, obra_id, valorizacion_id,
      serie, numero, correlativo, fecha_emision, fecha_vencimiento, moneda,
      subtotal, igv, total, detraccion_codigo, detraccion_pct, detraccion_monto,
      retencion_pct, retencion_monto, neto_pagar, estado,
      proveedor_fe, emitido_en, aprobado_ger_en, origen_aprobado_en,
      conformidad_cliente, observacion
    )
    select
      'FACTURA', 'VALORIZACION', v_valorizacion_id::text, p.client_id,
      v_proyecto_id, v_valorizacion_id,
      coalesce((select serie_factura from public.configuracion_facturacion where id = 1), 'F001'),
      'DEMO-' || (v_item ->> 'code'), 1,
      current_date, current_date + 30, 'PEN',
      v_monto_valorizado, round(v_monto_valorizado * 0.18, 2), v_total,
      'CONSTRUCCION', 0.0400, round(v_monto_valorizado * 0.04, 2),
      0, 0, greatest(v_total - round(v_monto_valorizado * 0.04, 2), 0),
      'EMITIDA', 'DEMO-FE', now(), now(), now(), true,
      'Comprobante demo de la valorización N° 1 de ' || (v_item ->> 'code')
    from public.projects p
    where p.id = v_proyecto_id
      and p.client_id is not null
      and not exists (
        select 1 from public.comprobantes c
        where c.valorizacion_id = v_valorizacion_id
          and c.deleted_at is null
      );

    insert into public.comprobante_items (
      comprobante_id, orden, descripcion, unidad, cantidad, precio_unitario
    )
    select c.id, 1, 'Valorización N° 1 · demo', 'GLB', 1, c.subtotal
    from public.comprobantes c
    where c.valorizacion_id = v_valorizacion_id
      and c.deleted_at is null
      and not exists (
        select 1 from public.comprobante_items ci where ci.comprobante_id = c.id
      );

    insert into public.cobros_comprobante (
      comprobante_id, fecha, monto, medio_pago, referencia, observacion
    )
    select
      c.id,
      current_date,
      case
        when c.numero in ('DEMO-OBR-DEMO-001', 'DEMO-OBR-DEMO-003') then c.neto_pagar
        else round(c.neto_pagar * 0.60, 2)
      end,
      'TRANSFERENCIA',
      'DEMO-COBRO-' || (v_item ->> 'code'),
      'Cobro demo · flujo GER → emisión → cobranza'
    from public.comprobantes c
    where c.valorizacion_id = v_valorizacion_id
      and c.deleted_at is null
      and not exists (
        select 1 from public.cobros_comprobante cob
        where cob.comprobante_id = c.id
          and cob.referencia = 'DEMO-COBRO-' || (v_item ->> 'code')
          and cob.deleted_at is null
      );

    insert into public.cuentas_por_pagar (
      proveedor_id, obra_id, origen, origen_id, fecha_emision, fecha_vencimiento,
      moneda, subtotal, igv, total, detraccion, neto_pagar, estado, observacion
    )
    values (
      v_proveedor_id,
      v_proyecto_id,
      'DEMO_FINANZAS',
      (v_item ->> 'code') || ':CXP',
      current_date,
      current_date + 15,
      'PEN',
      round(v_monto_valorizado * 0.30, 2),
      round(v_monto_valorizado * 0.30 * 0.18, 2),
      round(v_monto_valorizado * 0.30 * 1.18, 2),
      0,
      round(v_monto_valorizado * 0.30 * 1.18, 2),
      case when (v_item ->> 'code') in ('OBR-DEMO-001', 'OBR-DEMO-003') then 'PAGADA' else 'PENDIENTE' end,
      'Cuenta demo · flujo GER → emisión → pago'
    )
    on conflict (origen, origen_id) do update
    set proveedor_id = excluded.proveedor_id,
        obra_id = excluded.obra_id,
        fecha_emision = excluded.fecha_emision,
        fecha_vencimiento = excluded.fecha_vencimiento,
        subtotal = excluded.subtotal,
        igv = excluded.igv,
        total = excluded.total,
        detraccion = excluded.detraccion,
        neto_pagar = excluded.neto_pagar,
        estado = excluded.estado,
        observacion = excluded.observacion,
        deleted_at = null,
        updated_at = now();

    insert into public.pagos_cuenta_pagar (
      cuenta_por_pagar_id, fecha_pago, monto, medio_pago, referencia, estado, observacion
    )
    select
      cp.id,
      current_date,
      cp.neto_pagar,
      'TRANSFERENCIA',
      'DEMO-PAGO-' || (v_item ->> 'code'),
      'PAGADO',
      'Pago demo · flujo GER → emisión → pago'
    from public.cuentas_por_pagar cp
    where cp.origen = 'DEMO_FINANZAS'
      and cp.origen_id = (v_item ->> 'code') || ':CXP'
      and cp.estado = 'PAGADA'
      and cp.deleted_at is null
      and not exists (
        select 1 from public.pagos_cuenta_pagar pg
        where pg.cuenta_por_pagar_id = cp.id
          and pg.referencia = 'DEMO-PAGO-' || (v_item ->> 'code')
          and pg.deleted_at is null
      );

    insert into public.costos_obra (
      id, obra_id, centro_costo_id, origen, origen_id, fecha,
      categoria, descripcion, monto, moneda
    )
    values
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MATERIAL', current_date,
        'MATERIAL', 'Costo demo · materiales', round(v_monto_valorizado * 0.40, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MANO_OBRA', current_date,
        'MANO_OBRA', 'Costo demo · mano de obra', round(v_monto_valorizado * 0.20, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':MAQUINARIA', current_date,
        'MAQUINARIA', 'Costo demo · maquinaria', round(v_monto_valorizado * 0.08, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':SUBCONTRATOS', current_date,
        'SUBCONTRATOS', 'Costo demo · subcontratos', round(v_monto_valorizado * 0.06, 2), 'PEN'
      ),
      (
        gen_random_uuid(), v_proyecto_id,
        public.centro_costo_id('OBRA', v_proyecto_id::text),
        'DEMO_RENTABILIDAD', (v_item ->> 'code') || ':GG', current_date,
        'GASTOS_GENERALES', 'Costo demo · gastos generales', round(v_monto_valorizado * 0.06, 2), 'PEN'
      )
    on conflict (origen, origen_id) do update
    set obra_id = excluded.obra_id,
        centro_costo_id = excluded.centro_costo_id,
        fecha = excluded.fecha,
        categoria = excluded.categoria,
        descripcion = excluded.descripcion,
        monto = excluded.monto,
        moneda = excluded.moneda,
        deleted_at = null;
  end loop;

  select p.id, p.client_id into v_proyecto_id, v_cliente_id
  from public.projects p
  where p.project_code = 'OBR-DEMO-001' and p.service_line = 'obra'
  limit 1;

  if v_proyecto_id is not null then
    update public.aprobaciones a
    set obra_id = v_proyecto_id,
        titulo = case a.id::text
          when 'a1000000-0000-4000-8000-000000000001' then 'Cronograma · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000002' then 'Presupuesto · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000003' then 'Informe de avance · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000004' then 'Modelo BIM RVT LOD 300 · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000005' then 'Valorización · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000006' then 'Avance de modelo BIM · OBR-DEMO-001 · Residencial Las Palmeras'
          when 'a1000000-0000-4000-8000-000000000007' then 'Modelo BIM IFC coordinado · OBR-DEMO-001 · Residencial Las Palmeras'
        end
    where a.id::text like 'a1000000-%';

    if exists (
      select 1 from pg_trigger
      where tgrelid = 'public.publicaciones'::regclass
        and tgname = 'trg_proteger_publicacion_snapshot'
        and not tgisinternal
    ) then
      alter table public.publicaciones disable trigger trg_proteger_publicacion_snapshot;
    end if;

    update public.publicaciones pu
    set cliente_id = v_cliente_id,
        obra_id = v_proyecto_id,
        titulo = a.titulo,
        snapshot_json = jsonb_set(
          jsonb_set(coalesce(pu.snapshot_json, '{}'::jsonb), '{proyecto_id}', to_jsonb(v_proyecto_id), true),
          '{cliente_id}', to_jsonb(v_cliente_id), true
        ),
        archivos_json = case
          when pu.entidad = 'avance' then jsonb_build_array(jsonb_build_object(
            'nombre', 'modelo-bim-demo.rvt',
            'ruta_storage', v_proyecto_id::text || '/demo/modelo-bim-demo.rvt',
            'bucket', 'entregables',
            'tipo_mime', 'application/octet-stream',
            'tamano', 1048576
          ))
          when pu.entidad = 'entregable' then jsonb_build_array(jsonb_build_object(
            'nombre', 'modelo-bim-demo.ifc',
            'ruta_storage', v_proyecto_id::text || '/demo/modelo-bim-demo.ifc',
            'bucket', 'entregables',
            'tipo_mime', 'application/octet-stream',
            'tamano', 2097152
          ))
          else pu.archivos_json
        end
    from public.aprobaciones a
    where pu.aprobacion_id = a.id
      and a.id::text like 'a1000000-%'
      and (pu.obra_id is distinct from v_proyecto_id
        or pu.cliente_id is distinct from v_cliente_id
        or pu.titulo is distinct from a.titulo);

    if exists (
      select 1 from pg_trigger
      where tgrelid = 'public.publicaciones'::regclass
        and tgname = 'trg_proteger_publicacion_snapshot'
        and not tgisinternal
    ) then
      alter table public.publicaciones enable trigger trg_proteger_publicacion_snapshot;
    end if;
  end if;

  perform set_config('aicbim.aprobacion_sync', 'off', true);
end $$;

insert into public.maquinaria (
  id, codigo, codigo_interno, nombre, tipo, clase, marca, modelo, anio,
  serie_chasis, placa, costo_hora, estado, activo, propiedad,
  valor_adquisicion, vida_util, tipo_medidor, lectura_actual,
  ubicacion_actual, obra_actual_id,
  tarifa_interna_hora, tarifa_comercial_hora, tarifa_comercial_dia,
  costo_operador_hora, costo_combustible_hora, costo_mantenimiento_hora,
  costo_depreciacion_hora
)
values
  (
    'd1000000-0000-4000-8000-000000000001',
    'MAQ-DEMO-001', 'MAQ-DEMO-001', 'Excavadora hidráulica 30 t',
    'EXCAVADORA', 'Pesada', 'Caterpillar', '320D2', 2021,
    'CAT320D2-DEMO001', 'A1-001', 380,
    'ASIGNADO', true, 'PROPIO',
    980000, 10, 'HOROMETRO', 3420,
    'Obra demo 01', (select id from public.obras where codigo = 'OBR-DEMO-001' limit 1),
    380, 520, 4160,
    65, 95, 28, 82
  ),
  (
    'd1000000-0000-4000-8000-000000000002',
    'MAQ-DEMO-002', 'MAQ-DEMO-002', 'Cargador frontal 3 yd3',
    'CARGADOR_FRONTAL', 'Pesada', 'Komatsu', 'WA320', 2020,
    'KOMWA320-DEMO002', 'A1-002', 320,
    'ASIGNADO', true, 'PROPIO',
    760000, 10, 'HOROMETRO', 5110,
    'Obra demo 02', (select id from public.obras where codigo = 'OBR-DEMO-002' limit 1),
    320, 450, 3600,
    58, 84, 24, 64
  ),
  (
    'd1000000-0000-4000-8000-000000000003',
    'MAQ-DEMO-003', 'MAQ-DEMO-003', 'Rodillo compactador 12 t',
    'RODILLO_COMPACTADOR', 'Pesada', 'Volvo', 'SD125', 2022,
    'VOLSD125-DEMO003', 'A1-003', 210,
    'ASIGNADO', true, 'ALQUILADO_DE_TERCERO',
    540000, 8, 'HOROMETRO', 1980,
    'Obra demo 03', (select id from public.obras where codigo = 'OBR-DEMO-003' limit 1),
    210, 310, 2480,
    42, 56, 19, 0
  ),
  (
    'd1000000-0000-4000-8000-000000000004',
    'MAQ-DEMO-004', 'MAQ-DEMO-004', 'Grua torre 8 t',
    'GRUA', 'Izamiento', 'Liebherr', 'EC-B 8', 2019,
    'LIEBECB8-DEMO004', null, 460,
    'DISPONIBLE', true, 'PROPIO',
    1450000, 15, 'HOROMETRO', 7240,
    'Almacén central', null,
    460, 640, 5120,
    85, 0, 38, 96
  ),
  (
    'd1000000-0000-4000-8000-000000000005',
    'MAQ-DEMO-005', 'MAQ-DEMO-005', 'Camión volquete 6x4',
    'VOLQUETE', 'Transporte', 'Mercedes Benz', 'Actros 3341', 2020,
    'MBACTROS-DEMO005', 'A1-005', 240,
    'EN_MANTENIMIENTO', true, 'PROPIO',
    690000, 9, 'KILOMETRAJE', 86200,
    'Taller de mantenimiento', null,
    240, 340, 2720,
    48, 78, 31, 55
  )
on conflict (codigo) do update
set codigo_interno = excluded.codigo_interno,
    nombre = excluded.nombre,
    tipo = excluded.tipo,
    clase = excluded.clase,
    marca = excluded.marca,
    modelo = excluded.modelo,
    anio = excluded.anio,
    serie_chasis = excluded.serie_chasis,
    placa = excluded.placa,
    costo_hora = excluded.costo_hora,
    estado = excluded.estado,
    activo = excluded.activo,
    propiedad = excluded.propiedad,
    valor_adquisicion = excluded.valor_adquisicion,
    vida_util = excluded.vida_util,
    tipo_medidor = excluded.tipo_medidor,
    lectura_actual = excluded.lectura_actual,
    ubicacion_actual = excluded.ubicacion_actual,
    obra_actual_id = excluded.obra_actual_id,
    tarifa_interna_hora = excluded.tarifa_interna_hora,
    tarifa_comercial_hora = excluded.tarifa_comercial_hora,
    tarifa_comercial_dia = excluded.tarifa_comercial_dia,
    costo_operador_hora = excluded.costo_operador_hora,
    costo_combustible_hora = excluded.costo_combustible_hora,
    costo_mantenimiento_hora = excluded.costo_mantenimiento_hora,
    costo_depreciacion_hora = excluded.costo_depreciacion_hora;

do $$
declare
  v_cliente uuid;
  v_gerente uuid;
  v_solicitud_alquiler uuid := 'b1000000-0000-4000-8000-000000000004';
  v_cotizacion_alquiler uuid := 'b2000000-0000-4000-8000-000000000003';
  v_contrato_alquiler uuid := 'e1000000-0000-4000-8000-000000000001';
  v_equipo record;
  v_asignacion_id uuid;
  v_costo_hora numeric(14,4);
  v_tarifa_hora numeric(14,4);
  v_parte_id uuid;
  v_asignable boolean;
begin
  perform set_config('aicbim.parte_sync', 'on', true);

  select id into v_cliente
  from public.clients
  order by created_at
  limit 1;

  if v_cliente is null then
    raise exception 'No hay clientes para las asignaciones de maquinaria demo.';
  end if;

  select id into v_gerente
  from public.staff_profiles
  where role in ('GER', 'gerencia', 'admin')
  order by case when role = 'GER' then 1 else 2 end, full_name
  limit 1;

  insert into public.solicitudes_servicio (
    id, cliente_id, titulo, descripcion, tipo, unidad, cantidad,
    estado, moneda, precio_ingeniero, precio_aprobado, origen, creado_por
  )
  values (
    v_solicitud_alquiler, v_cliente, 'Alquiler de maquinaria para obra demo',
    'Alquiler mensual de maquinaria para ejecución de obras demostrativas.',
    'ALQUILER', 'hora', 2160, 'ACEPTADA', 'PEN', 120.00, 120.00, 'INTERNO', v_gerente
  )
  on conflict (id) do update
  set cliente_id = excluded.cliente_id,
      titulo = excluded.titulo,
      descripcion = excluded.descripcion,
      estado = excluded.estado,
      precio_aprobado = excluded.precio_aprobado,
      updated_at = now();

  insert into public.quotations (
    id, client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  )
  values (
    v_cotizacion_alquiler, v_cliente, 'ALQUILER', 'alquiler',
    'Alquiler de maquinaria para obra demo',
    'Alquiler mensual de maquinaria para ejecución de obras demostrativas.',
    'General', 1, 'pendiente_contrato', 'ACEPTADA_CLIENTE', 'PEN',
    219661.02, 39538.98, 259200.00,
    'ALQUILER-MAQUINARIA', 'Alquiler de maquinaria para obra demo', 'hora', 120.00,
    v_gerente, v_solicitud_alquiler, now(), now()
  )
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      description = excluded.description,
      status = excluded.status,
      estado_comercial = excluded.estado_comercial,
      subtotal = excluded.subtotal,
      igv = excluded.igv,
      total = excluded.total,
      solicitud_id = excluded.solicitud_id,
      updated_at = now();

  update public.solicitudes_servicio
  set cotizacion_id = v_cotizacion_alquiler,
      cliente_acepta = true,
      cliente_respuesta_en = coalesce(cliente_respuesta_en, now()),
      contrato_id = v_contrato_alquiler
  where id = v_solicitud_alquiler;

  insert into public.contracts (
    id, client_id, contract_number, service_line, linea_negocio, modalidad,
    title, total_amount, status, origen, cotizacion_id, solicitud_id
  )
  values (
    v_contrato_alquiler, v_cliente, 'CT-ALQ-DEMO-001', 'alquiler', 'ALQUILER',
    'ALQUILER', 'Alquiler de maquinaria · demo', 259200.00, 'activo',
    'SOLICITUD', v_cotizacion_alquiler, v_solicitud_alquiler
  )
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      total_amount = excluded.total_amount,
      status = excluded.status,
      origen = excluded.origen,
      cotizacion_id = excluded.cotizacion_id,
      solicitud_id = excluded.solicitud_id,
      updated_at = now();

  update public.quotations
  set contract_id = v_contrato_alquiler,
      status = 'aprobada',
      estado_comercial = 'ACEPTADA',
      updated_at = now()
  where id = v_cotizacion_alquiler;

  for v_equipo in
    select
      e.id,
      e.codigo,
      e.estado,
      e.ubicacion_actual,
      e.obra_actual_id,
      e.costo_hora,
      coalesce(nullif(e.tarifa_comercial_hora, 0), e.tarifa_interna_hora, e.costo_hora) as tarifa_hora,
      (
        select a.id
        from public.asignacion_equipo a
        where a.equipo_id = e.id
          and a.estado = 'ACTIVA'
          and a.fecha_inicio <= current_date
          and coalesce(a.fecha_fin_real, a.fecha_fin_prevista) >= current_date
        order by a.fecha_inicio desc
        limit 1
      ) as asignacion_id
    from public.maquinaria e
    where e.codigo like 'MAQ-DEMO-%'
  loop
    v_costo_hora := coalesce(v_equipo.costo_hora, 0);
    v_tarifa_hora := coalesce(v_equipo.tarifa_hora, 0);
    v_asignacion_id := v_equipo.asignacion_id;
    v_parte_id := null;
    v_asignable := v_equipo.estado not in ('EN_MANTENIMIENTO', 'AVERIADO', 'FUERA_SERVICIO', 'DE_BAJA');

    if not v_asignable then
      update public.asignacion_equipo
      set estado = 'CANCELADA',
          contrato_id = coalesce(contrato_id, v_contrato_alquiler),
          fecha_fin_real = coalesce(fecha_fin_real, current_date)
      where equipo_id = v_equipo.id
        and estado = 'ACTIVA';
      v_asignacion_id := null;
    elsif v_asignacion_id is null then
      insert into public.asignacion_equipo (
        equipo_id, cliente_id, contrato_id, modalidad, fecha_inicio, fecha_fin_prevista,
        tarifa_unidad, estado
      )
      values (
        v_equipo.id, v_cliente, v_contrato_alquiler, 'ALQUILER_TERCERO',
        current_date, current_date + 30,
        v_tarifa_hora, 'ACTIVA'
      )
      returning id into v_asignacion_id;
    else
      update public.asignacion_equipo
      set modalidad = 'ALQUILER_TERCERO',
          cliente_id = v_cliente,
          contrato_id = v_contrato_alquiler,
          obra_id = null,
          proveedor_id = null,
          tarifa_unidad = v_tarifa_hora,
          estado = 'ACTIVA'
      where id = v_asignacion_id;
    end if;

    update public.maquinaria
    set estado = v_equipo.estado,
        ubicacion_actual = v_equipo.ubicacion_actual,
        obra_actual_id = v_equipo.obra_actual_id
    where id = v_equipo.id;

    if v_asignable then
      insert into public.partes_maquinaria (
        id, numero, equipo_id, asignacion_id, cliente_id,
        frente_trabajo, fecha,
        horometro_inicial, horometro_final, horas_trabajadas,
        horas_espera, horas_paradas_falla, combustible_galones,
        actividades, estado, aprobado_en, modalidad,
        tarifa_aplicada, tarifa_facturable, es_facturable, costo_hora
      )
      values (
        gen_random_uuid(), 1, v_equipo.id, v_asignacion_id, v_cliente,
        'Frente demo', current_date,
        1000, 1008, 8,
        0, 0, 2,
        'Parte de maquinaria · demo', 'APROBADO', now(), 'ALQUILER_TERCERO',
        v_tarifa_hora, v_tarifa_hora, true, v_costo_hora
      )
      on conflict (equipo_id, fecha) do update
      set asignacion_id = excluded.asignacion_id,
          cliente_id = excluded.cliente_id,
          frente_trabajo = excluded.frente_trabajo,
          horas_trabajadas = excluded.horas_trabajadas,
          actividades = excluded.actividades,
          estado = excluded.estado,
          aprobado_en = excluded.aprobado_en,
          modalidad = excluded.modalidad,
          tarifa_aplicada = excluded.tarifa_aplicada,
          tarifa_facturable = excluded.tarifa_facturable,
          es_facturable = excluded.es_facturable,
          costo_hora = excluded.costo_hora
      returning id into v_parte_id;
    end if;

    insert into public.costos_obra (
      id, obra_id, equipo_id, parte_id, origen, origen_id, fecha,
      categoria, descripcion, monto, moneda
    )
    values (
      gen_random_uuid(), null, v_equipo.id, v_parte_id,
      'DEMO_PARTE', v_equipo.codigo, current_date,
      'MAQUINARIA', case when v_asignable then 'Costo de maquinaria · demo' else 'Costo de mantenimiento · demo' end,
      round(8 * v_costo_hora, 2), 'PEN'
    )
    on conflict (origen, origen_id) do update
    set obra_id = excluded.obra_id,
        parte_id = excluded.parte_id,
        fecha = excluded.fecha,
        descripcion = excluded.descripcion,
        monto = excluded.monto;
  end loop;
end $$;

do $$
declare
  v_creado_por uuid := coalesce(
    (select ur.usuario_id from public.usuario_rol ur where ur.rol_codigo = 'RES' and ur.activo order by ur.asignado_en limit 1),
    (select sp.id from public.staff_profiles sp where upper(coalesce(sp.role, '')) in ('RES', 'RESIDENTE') or lower(coalesce(sp.role, '')) in ('residente', 'res') order by sp.full_name limit 1),
    (select sp.id from public.staff_profiles sp where upper(coalesce(sp.role, '')) in ('ADMIN', 'GERENCIA') or lower(coalesce(sp.role, '')) in ('admin', 'gerencia') order by sp.full_name limit 1),
    (select sp.id from public.staff_profiles sp order by sp.created_at limit 1)
  );
  v_demo jsonb := jsonb_build_array(
    jsonb_build_object('n', 1, 'worker_id', 'f1000000-0000-4000-8000-000000000001', 'link_id', 'f4000000-0000-4000-8000-000000000001', 'tareo_id', 'f2000000-0000-4000-8000-000000000001', 'detalle_id', 'f3000000-0000-4000-8000-000000000001', 'obra_code', 'OBR-DEMO-001', 'documento', 'PER-DEMO-001', 'nombre', 'Ana Rojas · DEMO', 'cargo', 'Capataz', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'OFICIAL', 'tarifa_diaria', 220, 'tarifa_horaria', 32, 'sctr_dias', 45, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 2, 'worker_id', 'f1000000-0000-4000-8000-000000000002', 'link_id', 'f4000000-0000-4000-8000-000000000002', 'tareo_id', 'f2000000-0000-4000-8000-000000000002', 'detalle_id', 'f3000000-0000-4000-8000-000000000002', 'obra_code', 'OBR-DEMO-002', 'documento', 'PER-DEMO-002', 'nombre', 'Bruno Quispe · DEMO', 'cargo', 'Operador de maquinaria', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'OPERADOR_MAQUINARIA', 'tarifa_diaria', 260, 'tarifa_horaria', 38, 'sctr_dias', 20, 'es_operador', true, 'licencia', 'B2-DEMO-002', 'licencia_categoria', 'C', 'licencia_dias', 75),
    jsonb_build_object('n', 3, 'worker_id', 'f1000000-0000-4000-8000-000000000003', 'link_id', 'f4000000-0000-4000-8000-000000000003', 'tareo_id', 'f2000000-0000-4000-8000-000000000003', 'detalle_id', 'f3000000-0000-4000-8000-000000000003', 'obra_code', 'OBR-DEMO-003', 'documento', 'PER-DEMO-003', 'nombre', 'Carla Mendoza · DEMO', 'cargo', 'Maestra de obra', 'tipo', 'PLANILLA', 'categoria', 'TECNICO', 'tarifa_diaria', 300, 'tarifa_horaria', 45, 'sctr_dias', -10, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 4, 'worker_id', 'f1000000-0000-4000-8000-000000000004', 'link_id', 'f4000000-0000-4000-8000-000000000004', 'tareo_id', 'f2000000-0000-4000-8000-000000000004', 'detalle_id', 'f3000000-0000-4000-8000-000000000004', 'obra_code', 'OBR-DEMO-004', 'documento', 'PER-DEMO-004', 'nombre', 'Diego Salazar · DEMO', 'cargo', 'Peón', 'tipo', 'CONSTRUCCION_CIVIL', 'categoria', 'PEON', 'tarifa_diaria', 150, 'tarifa_horaria', 22, 'sctr_dias', 90, 'es_operador', false, 'licencia', null::text, 'licencia_categoria', null::text, 'licencia_dias', null::integer),
    jsonb_build_object('n', 5, 'worker_id', 'f1000000-0000-4000-8000-000000000005', 'link_id', 'f4000000-0000-4000-8000-000000000005', 'tareo_id', 'f2000000-0000-4000-8000-000000000005', 'detalle_id', 'f3000000-0000-4000-8000-000000000005', 'obra_code', 'OBR-DEMO-005', 'documento', 'PER-DEMO-005', 'nombre', 'Elena Torres · DEMO', 'cargo', 'Chofer', 'tipo', 'RECIBO_HONORARIOS', 'categoria', 'CHOFER', 'tarifa_diaria', 190, 'tarifa_horaria', 28, 'sctr_dias', 10, 'es_operador', true, 'licencia', 'B1-DEMO-005', 'licencia_categoria', 'B', 'licencia_dias', -5)
  );
  v_item jsonb;
  v_obra_id bigint;
  v_tareo_id uuid;
  v_detalle_id uuid;
  v_partida_id uuid;
  v_fecha date;
  v_costo_hora numeric(14,4);
  v_total numeric(14,2);
begin
  for v_item in select value from jsonb_array_elements(v_demo)
  loop
    select p.id into v_obra_id
    from public.projects p
    where p.project_code = v_item ->> 'obra_code'
    limit 1;

    if v_obra_id is null then
      continue;
    end if;

    v_costo_hora := (v_item ->> 'tarifa_horaria')::numeric(14,4);
    v_total := round(9.25 * v_costo_hora, 2);

    insert into public.trabajadores as tr (
      id, documento, nombre, cargo, costo_hora, estado, activo,
      tipo, categoria, tarifa_diaria, tarifa_horaria, sctr_vencimiento,
      es_operador, licencia_conducir, licencia_categoria, licencia_vigente_hasta,
      created_at, created_by, updated_at, updated_by
    )
    values (
      (v_item ->> 'worker_id')::uuid,
      v_item ->> 'documento',
      v_item ->> 'nombre',
      v_item ->> 'cargo',
      v_costo_hora,
      'ACTIVO',
      true,
      v_item ->> 'tipo',
      v_item ->> 'categoria',
      (v_item ->> 'tarifa_diaria')::numeric(14,4),
      v_costo_hora,
      current_date + (v_item ->> 'sctr_dias')::integer,
      (v_item ->> 'es_operador')::boolean,
      v_item ->> 'licencia',
      v_item ->> 'licencia_categoria',
      case
        when (v_item ->> 'licencia_dias') is null then null::date
        else current_date + (v_item ->> 'licencia_dias')::integer
      end,
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      documento = excluded.documento,
      nombre = excluded.nombre,
      cargo = excluded.cargo,
      costo_hora = excluded.costo_hora,
      estado = excluded.estado,
      activo = excluded.activo,
      tipo = excluded.tipo,
      categoria = excluded.categoria,
      tarifa_diaria = excluded.tarifa_diaria,
      tarifa_horaria = excluded.tarifa_horaria,
      sctr_vencimiento = excluded.sctr_vencimiento,
      es_operador = excluded.es_operador,
      licencia_conducir = excluded.licencia_conducir,
      licencia_categoria = excluded.licencia_categoria,
      licencia_vigente_hasta = excluded.licencia_vigente_hasta,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = tr.version + 1;

    insert into public.obra_personal as op (
      id, obra_id, trabajador_id, rol, fecha_ingreso, activo,
      created_at, created_by, updated_at, updated_by
    )
    values (
      (v_item ->> 'link_id')::uuid,
      v_obra_id,
      (v_item ->> 'worker_id')::uuid,
      'OBRERO',
      current_date - 30,
      true,
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (obra_id, trabajador_id) do update set
      rol = excluded.rol,
      fecha_ingreso = excluded.fecha_ingreso,
      fecha_salida = null,
      activo = true,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = op.version + 1;

    select pp.id into v_partida_id
    from public.presupuesto_partidas pp
    join public.presupuestos p on p.id = pp.presupuesto_id
    where p.obra_id = v_obra_id
      and p.estado in ('CONGELADO', 'PUBLICADO')
      and pp.es_titulo = false
    order by p.revision desc, pp.orden asc
    limit 1;

    v_tareo_id := (v_item ->> 'tareo_id')::uuid;
    v_detalle_id := (v_item ->> 'detalle_id')::uuid;
    v_fecha := current_date - (v_item ->> 'n')::integer;

    while exists (
      select 1
      from public.tareos t
      where t.obra_id = v_obra_id
        and t.fecha = v_fecha
        and t.id <> v_tareo_id
    ) loop
      v_fecha := v_fecha - 1;
    end loop;

    insert into public.tareos as ta (
      id, numero, obra_id, fecha, estado, costo_total, observacion,
      created_at, created_by, updated_at, updated_by
    )
    values (
      v_tareo_id,
      null,
      v_obra_id,
      v_fecha,
      'BORRADOR',
      v_total,
      'TAR-DEMO-' || lpad(v_item ->> 'n', 3, '0') || ' · ' || (v_item ->> 'nombre'),
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      numero = ta.numero,
      obra_id = excluded.obra_id,
      fecha = excluded.fecha,
      costo_total = excluded.costo_total,
      observacion = excluded.observacion,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = ta.version + 1;

    delete from public.tareo_detalle de0
    where de0.tareo_id = v_tareo_id
      and de0.trabajador_id = (v_item ->> 'worker_id')::uuid
      and de0.partida_id is not distinct from v_partida_id
      and de0.id <> v_detalle_id;

    insert into public.tareo_detalle as de (
      id, tareo_id, trabajador_id, partida_id,
      horas_normales, horas_extra, costo_hora, costo_total,
      centro_costo_id, observacion,
      created_at, created_by, updated_at, updated_by
    )
    values (
      v_detalle_id,
      v_tareo_id,
      (v_item ->> 'worker_id')::uuid,
      v_partida_id,
      8,
      1,
      v_costo_hora,
      v_total,
      v_obra_id,
      'TAR-DEMO-' || lpad(v_item ->> 'n', 3, '0') || ' · detalle',
      now(),
      v_creado_por,
      now(),
      v_creado_por
    )
    on conflict (id) do update set
      tareo_id = excluded.tareo_id,
      trabajador_id = excluded.trabajador_id,
      partida_id = excluded.partida_id,
      horas_normales = excluded.horas_normales,
      horas_extra = excluded.horas_extra,
      costo_hora = excluded.costo_hora,
      costo_total = excluded.costo_total,
      centro_costo_id = excluded.centro_costo_id,
      observacion = excluded.observacion,
      deleted_at = null,
      sync_status = 'SINCRONIZADO',
      updated_at = now(),
      updated_by = excluded.created_by,
      version = de.version + 1;

    perform public.recalcular_tareo(v_tareo_id);
  end loop;

  with roles_demo as (
    select distinct on (r.usuario_id) r.usuario_id, r.rol_codigo
    from (
      select ur.usuario_id, ur.rol_codigo
      from public.usuario_rol ur
      where ur.activo and ur.rol_codigo in ('GER', 'ING', 'RES')
      union
      select sp.id,
        case
          when lower(coalesce(sp.role, '')) in ('admin', 'gerencia') then 'GER'
          when lower(coalesce(sp.role, '')) in ('coordinador', 'especialista_bim') then 'ING'
          when lower(coalesce(sp.role, '')) in ('residente_obra', 'supervisor', 'residente', 'res') then 'RES'
          else null
        end
      from public.staff_profiles sp
    ) r
    where r.rol_codigo is not null
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  )
  insert into public.proyecto_miembros (
    proyecto_id, usuario_id, rol_proyecto, created_at, created_by
  )
  select
    p.id,
    r.usuario_id,
    case r.rol_codigo when 'GER' then 'RESPONSABLE' when 'ING' then 'INGENIERO' else 'RESPONSABLE' end,
    now(),
    v_creado_por
  from public.projects p
  cross join roles_demo r
  where p.project_code like 'OBR-DEMO-%'
  on conflict (proyecto_id, usuario_id) do nothing;

  with roles_demo as (
    select distinct on (r.usuario_id) r.usuario_id, r.rol_codigo
    from (
      select ur.usuario_id, ur.rol_codigo
      from public.usuario_rol ur
      where ur.activo and ur.rol_codigo in ('GER', 'ING', 'RES')
      union
      select sp.id,
        case
          when lower(coalesce(sp.role, '')) in ('admin', 'gerencia') then 'GER'
          when lower(coalesce(sp.role, '')) in ('coordinador', 'especialista_bim') then 'ING'
          when lower(coalesce(sp.role, '')) in ('residente_obra', 'supervisor', 'residente', 'res') then 'RES'
          else null
        end
      from public.staff_profiles sp
    ) r
    where r.rol_codigo is not null
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  ), vinculos as (
    select distinct on (r.usuario_id)
      r.usuario_id,
      case r.rol_codigo
        when 'GER' then 'f1000000-0000-4000-8000-000000000001'::uuid
        when 'ING' then 'f1000000-0000-4000-8000-000000000002'::uuid
        else 'f1000000-0000-4000-8000-000000000003'::uuid
      end as trabajador_id
    from roles_demo r
    order by r.usuario_id, case r.rol_codigo when 'GER' then 1 when 'RES' then 2 else 3 end
  )
  update public.staff_profiles sp
  set trabajador_id = v.trabajador_id
  from vinculos v
  where sp.id = v.usuario_id
    and sp.trabajador_id is null;
end $$;

notify pgrst, 'reload schema';

commit;
