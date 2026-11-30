import { percentOfCents } from '../../../shared/src/money';

export interface CotizacionLine {
  cantidad: number;
  precioUnitarioCents: number;
}

export interface CotizacionInput {
  lines: readonly CotizacionLine[];
  descuentoCents?: number;
  igvPercent?: number;
  retencionPercent?: number;
}

export interface CotizacionTotals {
  subtotalCents: number;
  descuentoCents: number;
  baseCents: number;
  igvCents: number;
  totalCents: number;
  retencionCents: number;
  netoCents: number;
}

export function calculateCotizacion(input: CotizacionInput): CotizacionTotals {
  const subtotalCents = input.lines.reduce((sum, line) => {
    if (!Number.isFinite(line.cantidad) || line.cantidad < 0) throw new Error('Cantidad no válida.');
    if (!Number.isSafeInteger(line.precioUnitarioCents) || line.precioUnitarioCents < 0) {
      throw new Error('Precio unitario no válido.');
    }
    return sum + Math.round(line.cantidad * line.precioUnitarioCents);
  }, 0);

  const descuentoCents = Math.min(Math.max(input.descuentoCents ?? 0, 0), subtotalCents);
  const baseCents = subtotalCents - descuentoCents;
  const igvCents = percentOfCents(baseCents, input.igvPercent ?? 18);
  const totalCents = baseCents + igvCents;
  const retencionCents = percentOfCents(totalCents, input.retencionPercent ?? 0);

  return {
    subtotalCents,
    descuentoCents,
    baseCents,
    igvCents,
    totalCents,
    retencionCents,
    netoCents: totalCents - retencionCents
  };
}
