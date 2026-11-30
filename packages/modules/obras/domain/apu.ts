import { percentOfCents } from '../../../shared/src/money';

export interface ApuResource {
  cantidad: number;
  precioUnitarioCents: number;
  desperdicioPercent?: number;
}

export interface ApuInput {
  materiales: readonly ApuResource[];
  manoObra: readonly ApuResource[];
  equipo: readonly ApuResource[];
  herramientasPercent?: number;
  indirectosPercent?: number;
}

export interface ApuTotals {
  materialesCents: number;
  manoObraCents: number;
  equipoCents: number;
  costoDirectoCents: number;
  herramientasCents: number;
  indirectosCents: number;
  totalCents: number;
}

function resourceTotal(resource: ApuResource): number {
  if (!Number.isFinite(resource.cantidad) || resource.cantidad < 0) throw new Error('Cantidad APU no válida.');
  if (!Number.isSafeInteger(resource.precioUnitarioCents) || resource.precioUnitarioCents < 0) {
    throw new Error('Precio APU no válido.');
  }
  const base = Math.round(resource.cantidad * resource.precioUnitarioCents);
  return base + percentOfCents(base, resource.desperdicioPercent ?? 0);
}

function sumResources(resources: readonly ApuResource[]): number {
  return resources.reduce((sum, resource) => sum + resourceTotal(resource), 0);
}

export function calculateApu(input: ApuInput): ApuTotals {
  const materialesCents = sumResources(input.materiales);
  const manoObraCents = sumResources(input.manoObra);
  const equipoCents = sumResources(input.equipo);
  const costoDirectoCents = materialesCents + manoObraCents + equipoCents;
  const herramientasCents = percentOfCents(costoDirectoCents, input.herramientasPercent ?? 0);
  const indirectosCents = percentOfCents(costoDirectoCents + herramientasCents, input.indirectosPercent ?? 0);

  return {
    materialesCents,
    manoObraCents,
    equipoCents,
    costoDirectoCents,
    herramientasCents,
    indirectosCents,
    totalCents: costoDirectoCents + herramientasCents + indirectosCents
  };
}
