export const LIMA_TIME_ZONE = 'America/Lima';

function toDate(value: Date | string): Date {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) throw new Error(`Fecha no válida: ${String(value)}`);
  return date;
}

export function toUtcIso(value: Date | string): string {
  return toDate(value).toISOString();
}

export function nowUtcIso(): string {
  return new Date().toISOString();
}

export function addDaysUtc(value: Date | string, days: number): string {
  const date = toDate(value);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString();
}

export function limaDateKey(value: Date | string): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: LIMA_TIME_ZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit'
  }).format(toDate(value));
}

export function formatLima(value: Date | string, options: Intl.DateTimeFormatOptions = {}): string {
  return new Intl.DateTimeFormat('es-PE', {
    timeZone: LIMA_TIME_ZONE,
    dateStyle: 'medium',
    timeStyle: 'short',
    ...options
  }).format(toDate(value));
}

export function isUtcIso(value: string): boolean {
  return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(value);
}
