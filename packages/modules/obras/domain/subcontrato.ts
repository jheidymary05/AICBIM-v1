import { addIgvCents, percentOfCents } from '../../../shared/src/money';

export interface SubcontratoValorizacionInput {
  subtotalCents: number;
  igvPercent?: number;
  retencionPercent?: number;
  adelantoPendienteCents?: number;
}

export interface SubcontratoValorizacionTotals {
  subtotalCents: number;
  igvCents: number;
  totalCents: number;
  retencionCents: number;
  amortizacionAdelantoCents: number;
  netoCents: number;
}

export function calcularValorizacionSubcontrato(input: SubcontratoValorizacionInput): SubcontratoValorizacionTotals {
  if (!Number.isSafeInteger(input.subtotalCents) || input.subtotalCents < 0) {
    throw new Error('Subtotal de subcontrato no válido.');
  }

  const { igvCents, totalCents } = addIgvCents(input.subtotalCents, input.igvPercent ?? 18);
  const retencionCents = percentOfCents(input.subtotalCents, input.retencionPercent ?? 0);
  const adelantoPendienteCents = Math.max(input.adelantoPendienteCents ?? 0, 0);
  const disponible = Math.max(totalCents - retencionCents, 0);
  const amortizacionAdelantoCents = Math.min(adelantoPendienteCents, disponible);

  return {
    subtotalCents: input.subtotalCents,
    igvCents,
    totalCents,
    retencionCents,
    amortizacionAdelantoCents,
    netoCents: totalCents - retencionCents - amortizacionAdelantoCents
  };
}
