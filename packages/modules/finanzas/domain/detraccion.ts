import { percentOfCents } from '../../../shared/src/money';

export const DETRACCION_CODES = ['CONSTRUCCION', 'ARRENDAMIENTO_BIENES', 'DEMAS_SERVICIOS'] as const;

export type DetraccionCode = (typeof DETRACCION_CODES)[number];

export const DETRACCION_RATES: Record<DetraccionCode, number> = {
  CONSTRUCCION: 4,
  ARRENDAMIENTO_BIENES: 10,
  DEMAS_SERVICIOS: 12
};

export const DETRACCION_MIN_CENTS = 70000;

export interface DetraccionInput {
  baseCents: number;
  codigo: DetraccionCode;
  porcentaje?: number;
  montoMinimoCents?: number;
}

export interface DetraccionResult {
  aplica: boolean;
  codigo: DetraccionCode;
  porcentaje: number;
  montoCents: number;
  netoCents: number;
}

export function calculateDetraccion(input: DetraccionInput): DetraccionResult {
  if (!Number.isSafeInteger(input.baseCents) || input.baseCents < 0) {
    throw new Error('Base de detracción no válida.');
  }
  const porcentaje = input.porcentaje ?? DETRACCION_RATES[input.codigo];
  const montoMinimoCents = input.montoMinimoCents ?? DETRACCION_MIN_CENTS;
  const aplica = input.baseCents >= montoMinimoCents;
  const montoCents = aplica ? percentOfCents(input.baseCents, porcentaje) : 0;
  return {
    aplica,
    codigo: input.codigo,
    porcentaje,
    montoCents,
    netoCents: input.baseCents - montoCents
  };
}
