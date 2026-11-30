-- ============================================================================
-- AIC BIM · PRECIOS FINALES Y CORRECCIÓN DE CONTRATOS SIN MONTO
-- Ejecutar DESPUÉS de 03_precios_mercado_peru.sql y de correcciones_documento.sql.
-- Idempotente. Cubre cotizaciones creadas online y desde la cola offline.
-- ============================================================================

begin;

-- 1. Unificar línea de negocio (el valor canónico es ALQUILER) ---------------
update public.servicios_catalogo
set linea_negocio = 'ALQUILER', updated_at = now()
where linea_negocio = 'MAQUINARIA' and deleted_at is null;

-- 2. Corregir precios de las filas históricas que nacieron en cero -----------
update public.servicios_catalogo
set precio_referencial = case codigo
      when 'BIM-MOD-001' then 25.00
      when 'BIM-MOD-002' then 18.00
      when 'BIM-MOD-003' then 12.00
      when 'BIM-COORD-001' then 3500.00
      when 'BIM-DOSSIER-001' then 15000.00
      when 'BIM-HORA-001' then 85.00
      when 'OBRA-EJEC-001' then 1600.00
      when 'OBRA-SUP-001' then 6500.00
      when 'MAQ-ALQ-001' then 275.00
    end,
    descripcion_para_cotizacion = case codigo
      when 'OBRA-EJEC-001' then 'Ejecución de partidas de obra civil. Precio referencial mercado Perú 2026: S/ 1,600 por m².'
      when 'OBRA-SUP-001' then 'Supervisión técnica, calidad y SSOMA. Precio referencial 2026: S/ 6,500 por mes.'
      when 'MAQ-ALQ-001' then 'Alquiler de equipo con operador. Precio referencial 2026: S/ 275 por hora.'
      else descripcion_para_cotizacion
    end,
    activo = true,
    updated_at = now()
where codigo in (
  'BIM-MOD-001', 'BIM-MOD-002', 'BIM-MOD-003', 'BIM-COORD-001',
  'BIM-DOSSIER-001', 'BIM-HORA-001', 'OBRA-EJEC-001', 'OBRA-SUP-001', 'MAQ-ALQ-001'
);

-- 3. Regla de oro: toda cotización con precio y metrado debe tener total -----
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

-- 4. Backfill de cotizaciones que quedaron en cero --------------------------
update public.quotations q
set subtotal = round(q.servicio_precio_referencial * q.estimated_area, 2),
    igv = round(round(q.servicio_precio_referencial * q.estimated_area, 2)
                * coalesce((select igv_tasa from public.parametros where id = 1), 0.1800), 2),
    total = round(q.servicio_precio_referencial * q.estimated_area, 2)
            + round(round(q.servicio_precio_referencial * q.estimated_area, 2)
                    * coalesce((select igv_tasa from public.parametros where id = 1), 0.1800), 2),
    moneda = coalesce(
      nullif(btrim(q.moneda::text), ''),
      (select moneda_base from public.parametros where id = 1),
      'PEN'
    ),
    updated_at = now()
where coalesce(q.total, 0) = 0
  and coalesce(q.servicio_precio_referencial, 0) > 0
  and coalesce(q.estimated_area, 0) > 0;

-- 5. Backfill de contratos creados sin monto --------------------------------
update public.contracts c
set total_amount = q.total
from public.quotations q
where q.contract_id = c.id
  and coalesce(c.total_amount, 0) = 0
  and coalesce(q.total, 0) > 0;

commit;

notify pgrst, 'reload schema';

-- Verificación ---------------------------------------------------------------
select codigo, nombre, linea_negocio, unidad, precio_referencial
from public.servicios_catalogo
where deleted_at is null
order by linea_negocio, codigo
limit 40;

select id, title, moneda, subtotal, igv, total
from public.quotations
order by created_at desc
limit 10;

select contract_number, total_amount
from public.contracts
order by created_at desc
limit 10;
