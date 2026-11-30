export type ChipTone = 'neutral' | 'navy' | 'teal' | 'warn' | 'ok' | 'bad';

export const CHIP_CLASS: Record<ChipTone, string> = {
  neutral: 'chip-neutral',
  navy: 'chip-navy',
  teal: 'chip-teal',
  warn: 'chip-warn',
  ok: 'chip-ok',
  bad: 'chip-bad'
};

/** Estado de un proyecto (texto libre en la base de datos). */
export function projectStatus(status: string | null | undefined): { tone: ChipTone; label: string } {
  const label = status || 'Sin estado';
  switch ((status || '').toLowerCase()) {
    case 'en progreso': return { tone: 'teal', label };
    case 'completado':
    case 'aprobado': return { tone: 'ok', label };
    case 'en revisión': return { tone: 'warn', label };
    case 'rechazado': return { tone: 'bad', label };
    default: return { tone: 'neutral', label };
  }
}

/** Estado de una cotización (minúsculas con guion bajo en la base de datos). */
export function quotationStatus(status: string | null | undefined): { tone: ChipTone; label: string } {
  switch (status) {
    case 'en_revision': return { tone: 'warn', label: 'En revisión' };
    case 'pendiente_contrato': return { tone: 'navy', label: 'Aceptada · pendiente de contrato' };
    case 'aprobada': return { tone: 'ok', label: 'Aprobada' };
    case 'rechazada': return { tone: 'bad', label: 'Rechazada' };
    default: return { tone: 'neutral', label: status || 'Sin estado' };
  }
}

/** Estado comercial de la cotización publicado al cliente. */
export function quotationCommercialStatus(status: string | null | undefined): { tone: ChipTone; label: string } {
  switch (status) {
    case 'EN_REVISION': return { tone: 'warn', label: 'En revisión' };
    case 'ENVIADA': return { tone: 'navy', label: 'Enviada' };
    case 'OBSERVADA_POR_CLIENTE': return { tone: 'warn', label: 'Observada por cliente' };
    case 'ACEPTADA': return { tone: 'ok', label: 'Aceptada' };
    case 'ACEPTADA_CLIENTE': return { tone: 'ok', label: 'Aceptada por cliente' };
    case 'RECHAZADA': return { tone: 'bad', label: 'Rechazada' };
    case 'RECHAZADA_CLIENTE': return { tone: 'bad', label: 'Rechazada por cliente' };
    case 'VENCIDA': return { tone: 'neutral', label: 'Vencida' };
    default: return { tone: 'neutral', label: 'Sin estado comercial' };
  }
}

/** Modalidad contractual. */
export function contractModalidad(value: string | null | undefined): { tone: ChipTone; label: string } {
  switch (value) {
    case 'SUMA_ALZADA': return { tone: 'navy', label: 'Suma alzada' };
    case 'PRECIOS_UNITARIOS': return { tone: 'teal', label: 'Precios unitarios' };
    case 'POR_HORAS': return { tone: 'warn', label: 'Por horas' };
    case 'ALQUILER': return { tone: 'warn', label: 'Alquiler' };
    default: return { tone: 'neutral', label: value || 'Sin modalidad' };
  }
}

/** Estado de un contrato (minúsculas en la base de datos). */
export function contractStatus(status: string | null | undefined): { tone: ChipTone; label: string } {
  switch (status) {
    case 'activo': return { tone: 'teal', label: 'Activo' };
    case 'finalizado': return { tone: 'neutral', label: 'Finalizado' };
    case 'suspendido': return { tone: 'warn', label: 'Suspendido' };
    default: return { tone: 'neutral', label: status || 'Sin estado' };
  }
}

/** Línea de negocio. Acepta valores nuevos y columnas legadas. */
export function serviceLine(line: string | null | undefined): { tone: ChipTone; label: string } {
  switch ((line ?? '').toLowerCase()) {
    case 'obra': return { tone: 'teal', label: 'Obra civil' };
    case 'alquiler':
    case 'maquinaria': return { tone: 'warn', label: 'Alquiler' };
    case 'mixto': return { tone: 'navy', label: 'Mixto' };
    case 'bim':
    case 'consultoria': return { tone: 'navy', label: 'Consultoría BIM' };
    default: return { tone: 'neutral', label: 'Sin línea' };
  }
}
