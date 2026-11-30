import { z } from 'zod';
import { toCents } from './money';

export const currencySchema = z.enum(['PEN', 'USD']);

export const centsSchema = z.number().int().safe().nonnegative();

export const moneySchema = z.object({
  cents: centsSchema,
  currency: currencySchema
});

export const moneyInputSchema = z.union([z.string(), z.number()]).transform(value => toCents(value));

export const utcIsoSchema = z.string().datetime({ offset: false });

export const rucSchema = z.string().regex(/^(10|15|17|20)\d{9}$/, 'RUC inválido');

export const dniSchema = z.string().regex(/^\d{8}$/, 'DNI inválido');

export const emailSchema = z.string().email();

export const igvPercentSchema = z.number().min(0).max(100);

export const detraccionSchema = z.object({
  codigo: z.string().min(1),
  porcentaje: z.number().min(0).max(100),
  monto_minimo_cents: centsSchema
});
