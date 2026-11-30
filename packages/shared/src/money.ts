export type Currency = 'PEN' | 'USD';

export interface Money {
  readonly cents: number;
  readonly currency: Currency;
}

const DECIMAL_PATTERN = /^(-)?(\d+)(?:\.(\d+))?$/;

export function toCents(value: number | string): number {
  if (typeof value === 'number') {
    if (!Number.isFinite(value)) throw new Error('Importe no válido.');
    const text = String(value);
    return toCents(/[eE]/.test(text) ? value.toFixed(2) : text);
  }

  const text = value.trim();
  const match = DECIMAL_PATTERN.exec(text);
  if (!match) throw new Error(`Importe no válido: ${value}`);

  const sign = match[1] === '-' ? -1 : 1;
  const whole = match[2];
  const fraction = (match[3] ?? '').padEnd(3, '0');
  let cents = Number(whole) * 100 + Number(fraction.slice(0, 2));
  if (Number(fraction[2] ?? 0) >= 5) cents += 1;
  cents *= sign;

  if (!Number.isSafeInteger(cents)) throw new Error(`Importe fuera de rango: ${value}`);
  return cents;
}

export function fromCents(cents: number): number {
  assertCents(cents);
  return cents / 100;
}

export function assertCents(cents: number): void {
  if (!Number.isSafeInteger(cents)) throw new Error('El monto debe estar en céntimos enteros.');
}

export function money(cents: number, currency: Currency = 'PEN'): Money {
  assertCents(cents);
  return { cents, currency };
}

export function addMoney(a: Money, b: Money): Money {
  assertSameCurrency(a, b);
  return money(a.cents + b.cents, a.currency);
}

export function subtractMoney(a: Money, b: Money): Money {
  assertSameCurrency(a, b);
  return money(a.cents - b.cents, a.currency);
}

export function sumMoney(items: readonly Money[], currency: Currency = 'PEN'): Money {
  return money(items.reduce((sum, item) => {
    if (item.currency !== currency) throw new Error('No se pueden sumar monedas distintas.');
    return sum + item.cents;
  }, 0), currency);
}

export function percentOfCents(cents: number, percent: number): number {
  assertCents(cents);
  if (!Number.isFinite(percent)) throw new Error('Porcentaje no válido.');
  return Math.round((cents * percent) / 100);
}

export function splitIgvCents(totalCents: number, igvPercent = 18): { subtotalCents: number; igvCents: number } {
  assertCents(totalCents);
  if (!Number.isFinite(igvPercent) || igvPercent < 0) throw new Error('Tasa de IGV no válida.');
  const subtotalCents = Math.round((totalCents * 100) / (100 + igvPercent));
  return { subtotalCents, igvCents: totalCents - subtotalCents };
}

export function addIgvCents(subtotalCents: number, igvPercent = 18): { igvCents: number; totalCents: number } {
  assertCents(subtotalCents);
  const igvCents = percentOfCents(subtotalCents, igvPercent);
  return { igvCents, totalCents: subtotalCents + igvCents };
}

export function formatCents(cents: number, currency: Currency = 'PEN', locale = 'es-PE'): string {
  return new Intl.NumberFormat(locale, {
    style: 'currency',
    currency,
    minimumFractionDigits: 2,
    maximumFractionDigits: 2
  }).format(fromCents(cents));
}

export function formatMoney(value: Money, locale = 'es-PE'): string {
  return formatCents(value.cents, value.currency, locale);
}

export function assertSameCurrency(a: Money, b: Money): void {
  if (a.currency !== b.currency) throw new Error('No se pueden operar monedas distintas.');
}
