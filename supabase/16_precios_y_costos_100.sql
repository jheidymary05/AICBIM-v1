begin;

insert into public.servicios_catalogo
  (codigo, nombre, linea_negocio, unidad, precio_referencial,
   tipo_detraccion_id, descripcion_para_cotizacion, activo)
select
  v.codigo, v.nombre, v.linea_negocio, v.unidad, v.precio,
  d.id, v.descripcion, true
from (values
  ('BIM-MOD-001', 'Modelado BIM arquitectónico', 'BIM', 'm2', 25.00, 'DEMAS_SERVICIOS', 'Modelado arquitectónico LOD 300 con familias, plantas y elevaciones.'),
  ('BIM-MOD-002', 'Modelado BIM estructural', 'BIM', 'm2', 18.00, 'DEMAS_SERVICIOS', 'Modelado estructural LOD 300 coordinado con arquitectura.'),
  ('BIM-MOD-003', 'Modelado BIM MEP', 'BIM', 'm2', 12.00, 'DEMAS_SERVICIOS', 'Instalaciones eléctricas, sanitarias y mecánicas en BIM.'),
  ('BIM-COORD-001', 'Compatibilización y detección de interferencias', 'BIM', 'glb', 3500.00, 'DEMAS_SERVICIOS', 'Coordinación integral entre especialidades y matriz de interferencias.'),
  ('BIM-4D-001', 'Planificación de construcción 4D', 'BIM', 'glb', 4500.00, 'DEMAS_SERVICIOS', 'Vinculación del modelo al cronograma de obra.'),
  ('BIM-5D-001', 'Metrados y estimación de costos 5D', 'BIM', 'glb', 4000.00, 'DEMAS_SERVICIOS', 'Metrados automáticos y presupuesto desde el modelo.'),
  ('BIM-DOSSIER-001', 'Expediente técnico BIM LOD 300', 'BIM', 'entregable', 15000.00, 'DEMAS_SERVICIOS', 'Expediente técnico BIM coordinado con modelos IFC, planos y memoria.'),
  ('BIM-BEP-001', 'Plan de Ejecución BIM', 'BIM', 'glb', 48000.00, 'DEMAS_SERVICIOS', 'Plan de ejecución BIM, estándares y flujos de información.'),
  ('BIM-HORA-001', 'Consultoría y modelado BIM por hora', 'BIM', 'hora', 85.00, 'DEMAS_SERVICIOS', 'Consultoría y modelado BIM por hora.'),
  ('OBRA-EJEC-001', 'Ejecución de obra civil', 'OBRA', 'm2', 1600.00, 'CONSTRUCCION', 'Ejecución de partidas de obra civil según expediente.'),
  ('OBRA-SUP-001', 'Dirección técnica y supervisión de obra', 'OBRA', 'mes', 6500.00, 'DEMAS_SERVICIOS', 'Supervisión técnica, calidad y SSOMA en obra.'),
  ('OBRA-APU-001', 'Elaboración de APU y presupuesto de obra', 'OBRA', 'glb', 2500.00, 'CONSTRUCCION', 'Análisis de precios unitarios y presupuesto detallado.'),
  ('MAQ-ALQ-001', 'Alquiler de excavadora con operador', 'ALQUILER', 'hora', 275.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de excavadora con operador y combustible según cotización.'),
  ('MAQ-CARGADOR-001', 'Alquiler de cargador frontal con operador', 'ALQUILER', 'hora', 215.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de cargador frontal con operador.'),
  ('MAQ-RODILLO-001', 'Alquiler de rodillo compactador', 'ALQUILER', 'hora', 140.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de rodillo compactador con operador.'),
  ('MAQ-VOLQUETE-001', 'Alquiler de volquete con conductor', 'ALQUILER', 'hora', 130.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de volquete con conductor.'),
  ('MAQ-GRUA-001', 'Alquiler de grúa móvil', 'ALQUILER', 'hora', 320.00, 'ARRENDAMIENTO_BIENES', 'Alquiler de grúa móvil con operador.')
) as v(codigo, nombre, linea_negocio, unidad, precio, detraccion_codigo, descripcion)
left join public.detraccion_tipos d on d.codigo = v.detraccion_codigo
on conflict (codigo) do update
set nombre = excluded.nombre,
    linea_negocio = excluded.linea_negocio,
    unidad = excluded.unidad,
    precio_referencial = excluded.precio_referencial,
    tipo_detraccion_id = coalesce(excluded.tipo_detraccion_id, public.servicios_catalogo.tipo_detraccion_id),
    descripcion_para_cotizacion = excluded.descripcion_para_cotizacion,
    activo = true,
    deleted_at = null,
    updated_at = now();

update public.servicios_catalogo
set activo = false,
    updated_at = now()
where deleted_at is null
  and activo
  and codigo in (
    'BIM-MODELO-ARQ', 'BIM-MODELO-EST', 'BIM-MODELO-MEP', 'BIM-COORD',
    'BIM-4D', 'BIM-5D', 'BIM-EXPEDIENTE', 'BIM-PEB', 'BIM-HORA',
    'OBRA-CASCO-GRIS', 'OBRA-HABITABLE', 'OBRA-RESIDENCIAL', 'OBRA-ALTA',
    'OBRA-REMODELACION', 'OBRA-NAVE', 'OBRA-APU', 'OBRA-SUPERVISION',
    'MAQ-EXCAVADORA', 'MAQ-RETRO', 'MAQ-MOTONIVELADORA', 'MAQ-RODILLO',
    'MAQ-MINICARGADOR', 'MAQ-VOLQUETE', 'MAQ-CARGADOR', 'MAQ-GRUA',
    'MAQ-PLATAFORMA'
  );

update public.servicios_catalogo
set activo = false,
    updated_at = now()
where deleted_at is null
  and activo
  and coalesce(precio_referencial, 0) <= 0;

create or replace function public.calcular_precio_cotizacion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tasa numeric;
  v_moneda text;
begin
  if coalesce(new.total, 0) > 0 then
    return new;
  end if;
  if coalesce(new.servicio_precio_referencial, 0) <= 0
     or coalesce(new.estimated_area, 0) <= 0 then
    return new;
  end if;

  select igv_tasa, moneda_base into v_tasa, v_moneda
  from public.parametros where id = 1;

  new.moneda := coalesce(nullif(btrim(new.moneda::text), ''), v_moneda, 'PEN');
  new.subtotal := round(new.servicio_precio_referencial * new.estimated_area, 2);
  new.igv := round(new.subtotal * coalesce(v_tasa, 0.1800), 2);
  new.total := new.subtotal + new.igv;
  return new;
end;
$$;

drop trigger if exists trg_calcular_precio_cotizacion on public.quotations;
create trigger trg_calcular_precio_cotizacion
before insert or update of servicio_precio_referencial, estimated_area, subtotal, igv, total
on public.quotations
for each row execute function public.calcular_precio_cotizacion();

update public.quotations q
set servicio_precio_referencial = s.precio_referencial,
    servicio_codigo = s.codigo,
    servicio_nombre = s.nombre,
    servicio_unidad = s.unidad,
    updated_at = now()
from public.servicios_catalogo s
where q.servicio_id = s.id
  and coalesce(q.servicio_precio_referencial, 0) = 0
  and coalesce(s.precio_referencial, 0) > 0;

with v as (
  select coalesce((select igv_tasa from public.parametros where id = 1), 0.1800) as tasa,
         coalesce((select moneda_base from public.parametros where id = 1), 'PEN') as moneda
)
update public.quotations q
set subtotal = round(q.servicio_precio_referencial * q.estimated_area, 2),
    igv = round(round(q.servicio_precio_referencial * q.estimated_area, 2) * v.tasa, 2),
    total = round(q.servicio_precio_referencial * q.estimated_area, 2)
            + round(round(q.servicio_precio_referencial * q.estimated_area, 2) * v.tasa, 2),
    moneda = coalesce(nullif(btrim(q.moneda::text), ''), v.moneda),
    updated_at = now()
from v
where coalesce(q.total, 0) = 0
  and coalesce(q.servicio_precio_referencial, 0) > 0
  and coalesce(q.estimated_area, 0) > 0;

with v as (
  select coalesce((select igv_tasa from public.parametros where id = 1), 0.1800) as tasa,
         coalesce((select moneda_base from public.parametros where id = 1), 'PEN') as moneda
)
update public.quotations q
set servicio_precio_referencial = ss.precio_aprobado,
    subtotal = round(ss.precio_aprobado * ss.cantidad, 2),
    igv = round(round(ss.precio_aprobado * ss.cantidad, 2) * v.tasa, 2),
    total = round(ss.precio_aprobado * ss.cantidad, 2)
            + round(round(ss.precio_aprobado * ss.cantidad, 2) * v.tasa, 2),
    moneda = coalesce(nullif(btrim(q.moneda::text), ''), v.moneda),
    updated_at = now()
from public.solicitudes_servicio ss, v
where q.solicitud_id = ss.id
  and coalesce(q.total, 0) = 0
  and coalesce(ss.precio_aprobado, 0) > 0
  and coalesce(ss.cantidad, 0) > 0;

update public.contracts c
set total_amount = q.total,
    updated_at = now()
from public.quotations q
where q.contract_id = c.id
  and coalesce(c.total_amount, 0) = 0
  and coalesce(q.total, 0) > 0;

do $$
declare
  v_ingeniero uuid;
  v_cotizacion uuid := 'b2000000-0000-4000-8000-000000000002';
begin
  select id into v_ingeniero
  from public.staff_profiles
  where role in ('ING', 'coordinador', 'especialista_bim')
  order by full_name
  limit 1;

  insert into public.quotations (
    id, client_id, tipo, service_line, title, description, discipline,
    estimated_area, status, estado_comercial, moneda, subtotal, igv, total,
    servicio_codigo, servicio_nombre, servicio_unidad, servicio_precio_referencial,
    created_by, solicitud_id, created_at, updated_at
  )
  select
    v_cotizacion, ss.cliente_id, 'BIM', 'consultoria', ss.titulo, ss.descripcion,
    'Arquitectura', ss.cantidad, 'en_revision', 'ENVIADA', 'PEN',
    round(185.00 * ss.cantidad, 2),
    round(round(185.00 * ss.cantidad, 2) * 0.18, 2),
    round(185.00 * ss.cantidad, 2) + round(round(185.00 * ss.cantidad, 2) * 0.18, 2),
    'SOLICITUD-SERVICIO', ss.titulo, ss.unidad, 185.00,
    v_ingeniero, ss.id, now() - interval '2 days', now()
  from public.solicitudes_servicio ss
  where ss.id = 'b1000000-0000-4000-8000-000000000001'
  on conflict (id) do update
  set client_id = excluded.client_id,
      title = excluded.title,
      description = excluded.description,
      subtotal = excluded.subtotal,
      igv = excluded.igv,
      total = excluded.total,
      updated_at = now();

  update public.solicitudes_servicio
  set estado = 'COTIZADA',
      precio_ingeniero = coalesce(nullif(precio_ingeniero, 0), 185.00),
      precio_observacion = 'Precio negociado por Ingeniería; incluye modelado arquitectónico y coordinación BIM.',
      ingeniero_responsable_id = v_ingeniero,
      preciado_por = v_ingeniero,
      preciado_en = now() - interval '2 days',
      cotizacion_id = v_cotizacion,
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000001'
    and (coalesce(precio_ingeniero, 0) = 0 or cotizacion_id is null);

  update public.solicitudes_servicio
  set precio_ingeniero = 185.00,
      precio_observacion = 'Precio negociado por Ingeniería para el departamento tipo.',
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000002'
    and coalesce(precio_ingeniero, 0) = 0;

  update public.solicitudes_servicio
  set precio_ingeniero = 25800.00,
      precio_aprobado = 25800.00,
      precio_observacion = 'Precio aprobado por Gerencia y enviado a la app del cliente.',
      updated_at = now()
  where id = 'b1000000-0000-4000-8000-000000000003'
    and (coalesce(precio_ingeniero, 0) = 0 or coalesce(precio_aprobado, 0) = 0);
end $$;

commit;

notify pgrst, 'reload schema';
