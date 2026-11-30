import { percentOfCents } from '../../../shared/src/money';

export interface ValorizacionInput {
  valorizadoCents: number;
  amortizacionAdelantoCents?: number;
  igvPercent?: number;
  retencionPercent?: number;
  detraccionPercent?: number;
  detraccionMinCents?: number;
}

export interface ValorizacionTotals {
  valorizadoCents: number;
  amortizacionCents: number;
  baseCents: number;
  igvCents: number;
  totalCents: number;
  retencionCents: number;
  detraccionCents: number;
  netoCents: number;
}

export function calculateValorizacion(input: ValorizacionInput): ValorizacionTotals {
  if (!Number.isSafeInteger(input.valorizadoCents) || input.valorizadoCents < 0) {
    throw new Error('Valorización no válida.');
  }
  const amortizacionCents = Math.min(Math.max(input.amortizacionAdelantoCents ?? 0, 0), input.valorizadoCents);
  const baseCents = input.valorizadoCents - amortizacionCents;
  const igvCents = percentOfCents(baseCents, input.igvPercent ?? 18);
  const totalCents = baseCents + igvCents;
  const retencionCents = percentOfCents(totalCents, input.retencionPercent ?? 0);
  const detraccionMinCents = input.detraccionMinCents ?? 70000;
  const detraccionCents = totalCents >= detraccionMinCents
    ? percentOfCents(totalCents, input.detraccionPercent ?? 0)
    : 0;

  return {
    valorizadoCents: input.valorizadoCents,
    amortizacionCents,
    baseCents,
    igvCents,
    totalCents,
    retencionCents,
    detraccionCents,
    netoCents: totalCents - retencionCents - detraccionCents
  };
}
