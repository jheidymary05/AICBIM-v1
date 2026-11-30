-- ============================================================================
-- AIC BIM · PRECIOS REFERENCIALES DEL MERCADO PERUANO 2026 (prueba)
-- Ejecutar DESPUÉS de 01_desde_logistica.sql. Idempotente.
-- Fuentes: SUNAT/MEF (UIT 2026 = S/ 5,500, D.S. 301-2025-EF), BIM Perú
-- Management (expediente BIM 8%-15% del presupuesto / S/ 15,000), PERCOM
-- (diseño arquitectónico BIM desde S/ 25/m²), Jehogran y Tremach (alquiler
-- de maquinaria 2026), rtc.pe / EximiaHaus (construcción por m² 2026).
-- Son PRECIOS DE REFERENCIA para cotizar, no tarifas cerradas.
-- ============================================================================

begin;

-- Parámetros tributarios vigentes 2026 ---------------------------------------
insert into public.parametros
  (id, igv_tasa, uit_valor, sencico_tasa, moneda_base, vigente_desde)
values
  (1, 0.1800, 5500.00, 0.0020, 'PEN', date '2026-01-01')
on conflict (id) do update
set igv_tasa      = excluded.igv_tasa,
    uit_valor     = excluded.uit_valor,
    sencico_tasa  = excluded.sencico_tasa,
    moneda_base   = excluded.moneda_base,
    vigente_desde = excluded.vigente_desde,
    updated_at    = now();

-- Catálogos de detracción ----------------------------------------------------
insert into public.detraccion_tipos (codigo, descripcion, porcentaje, monto_minimo, activo)
values
  ('CONSTRUCCION',        'Contratos de construcción',              0.0400, 700.00, true),
  ('ARRENDAMIENTO_BIENES','Arrendamiento de bienes',                0.1000, 700.00, true),
  ('DEMAS_SERVICIOS',     'Demás servicios gravados con IGV',       0.1200, 700.00, true)
on conflict (codigo) do update
set descripcion   = excluded.descripcion,
    porcentaje    = excluded.porcentaje,
    monto_minimo  = excluded.monto_minimo,
    activo        = true;

-- Catálogo de servicios con precios -----------------------------------------
insert into public.servicios_catalogo
  (codigo, nombre, linea_negocio, unidad, precio_referencial,
   tipo_detraccion_id, descripcion_para_cotizacion, activo)
values
  -- BIM (CIIU 7110) ---------------------------------------------------------
  ('BIM-MODELO-ARQ', 'Modelado BIM arquitectónico (Revit/Archicad)', 'BIM', 'm2', 25.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Referencia Perú 2026: desde S/ 25 por m² techado. Cotizar según LOD y alcance.', true),
  ('BIM-MODELO-EST', 'Modelado BIM estructural', 'BIM', 'm2', 18.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Modelo estructural coordinado; referencia de mercado 2026.', true),
  ('BIM-MODELO-MEP', 'Modelado BIM de instalaciones (MEP)', 'BIM', 'm2', 12.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Instalaciones eléctricas, sanitarias y mecánicas.', true),
  ('BIM-COORD', 'Compatibilización y detección de interferencias', 'BIM', 'glb', 3500.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Coordinación integral 3D entre especialidades.', true),
  ('BIM-4D', 'Planificación de construcción 4D', 'BIM', 'glb', 4500.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Vinculación del modelo al cronograma de obra.', true),
  ('BIM-5D', 'Metrados y estimación de costos 5D', 'BIM', 'glb', 4000.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Metrados automáticos y presupuesto desde el modelo.', true),
  ('BIM-EXPEDIENTE', 'Expediente técnico BIM LOD 300', 'BIM', 'glb', 15000.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Referencia de mercado 2026: S/ 15,000 por expediente BIM coordinado; rango usual 8%-15% del presupuesto de obra.', true),
  ('BIM-PEB', 'Plan de Ejecución BIM e implementación', 'BIM', 'glb', 48000.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Consultoría de implementación BIM (referencia MTC S/ 48,000).', true),
  ('BIM-HORA', 'Consultoría y modelado BIM por hora', 'BIM', 'hora', 85.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Tarifa profesional referencial; el mercado freelance va de S/ 33 a S/ 110 por hora.', true),

  -- Obras civiles (CIIU 4290) ------------------------------------------------
  ('OBRA-CASCO-GRIS', 'Construcción casco gris', 'OBRA', 'm2', 1600.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia Lima 2026: S/ 1,400 - S/ 1,800 por m². Estructura, muros y techos.', true),
  ('OBRA-HABITABLE', 'Vivienda con acabados estándar', 'OBRA', 'm2', 2150.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia Lima 2026: S/ 1,900 - S/ 2,400 por m².', true),
  ('OBRA-RESIDENCIAL', 'Vivienda residencial', 'OBRA', 'm2', 3100.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia 2026: S/ 2,400 - S/ 3,800 por m².', true),
  ('OBRA-ALTA', 'Construcción de alta especificación', 'OBRA', 'm2', 4500.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia 2026: desde S/ 3,800 por m².', true),
  ('OBRA-REMODELACION', 'Remodelación y rehabilitación', 'OBRA', 'm2', 1200.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia 2026: S/ 600 - S/ 2,000 por m² según alcance.', true),
  ('OBRA-NAVE', 'Nave / bodega industrial', 'OBRA', 'm2', 1700.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Referencia 2026: S/ 1,200 - S/ 2,200 por m².', true),
  ('OBRA-APU', 'Elaboración de APU y presupuesto de obra', 'OBRA', 'glb', 2500.00,
   (select id from public.detraccion_tipos where codigo = 'CONSTRUCCION'),
   'Análisis de precios unitarios y presupuesto detallado.', true),
  ('OBRA-SUPERVISION', 'Dirección técnica y supervisión de obra', 'OBRA', 'mes', 6500.00,
   (select id from public.detraccion_tipos where codigo = 'DEMAS_SERVICIOS'),
   'Honorarios referenciales mensuales; ajustar por tamaño de obra.', true),

  -- Maquinaria y equipos -----------------------------------------------------
  ('MAQ-EXCAVADORA', 'Excavadora con operador', 'ALQUILER', 'hora', 275.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 200 - S/ 350 por hora.', true),
  ('MAQ-RETRO', 'Retroexcavadora con operador', 'ALQUILER', 'hora', 160.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 150 - S/ 170 por hora.', true),
  ('MAQ-MOTONIVELADORA', 'Motoniveladora', 'ALQUILER', 'hora', 190.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 140 - S/ 200 por hora.', true),
  ('MAQ-RODILLO', 'Rodillo compactador', 'ALQUILER', 'hora', 140.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 110 - S/ 160 por hora.', true),
  ('MAQ-MINICARGADOR', 'Minicargador', 'ALQUILER', 'hora', 125.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 110 - S/ 140 por hora.', true),
  ('MAQ-VOLQUETE', 'Volquete con conductor', 'ALQUILER', 'hora', 130.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 120 - S/ 140 por hora.', true),
  ('MAQ-CARGADOR', 'Cargador frontal', 'ALQUILER', 'hora', 215.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 180 - S/ 250 por hora.', true),
  ('MAQ-GRUA', 'Grúa móvil', 'ALQUILER', 'hora', 320.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 250 - S/ 400 por hora.', true),
  ('MAQ-PLATAFORMA', 'Plataforma elevadora', 'ALQUILER', 'dia', 200.00,
   (select id from public.detraccion_tipos where codigo = 'ARRENDAMIENTO_BIENES'),
   'Mercado peruano 2026: S/ 150 - S/ 250 por día.', true)
on conflict (codigo) do update
set nombre                      = excluded.nombre,
    linea_negocio               = excluded.linea_negocio,
    unidad                      = excluded.unidad,
    precio_referencial          = excluded.precio_referencial,
    tipo_detraccion_id          = excluded.tipo_detraccion_id,
    descripcion_para_cotizacion = excluded.descripcion_para_cotizacion,
    activo                      = false,
    deleted_at                  = null,
    updated_at                  = now();

commit;

notify pgrst, 'reload schema';

-- Verificación ---------------------------------------------------------------
select linea_negocio,
       count(*) as servicios,
       min(precio_referencial) as precio_min,
       max(precio_referencial) as precio_max
from public.servicios_catalogo
where deleted_at is null and activo
group by linea_negocio
order by linea_negocio;

select id, igv_tasa, uit_valor, sencico_tasa, moneda_base, vigente_desde
from public.parametros where id = 1;
