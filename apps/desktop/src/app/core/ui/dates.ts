/**
 * La columna `projects.delivery_date` es texto y ya contiene varios formatos
 * ('24 Oct 2026', '2026-11-30', 'Por definir'). Estas funciones los leen todos
 * y devuelven siempre una fecha real, o null si no hay una fecha válida.
 */
const MONTH_INDEX: Record<string, number> = {
  ene: 0, feb: 1, mar: 2, abr: 3, may: 4, jun: 5, jul: 6, ago: 7,
  sep: 8, set: 8, sept: 8, oct: 9, nov: 10, dic: 11
};
const MONTH_LABEL = ['Ene', 'Feb', 'Mar', 'Abr', 'May', 'Jun', 'Jul', 'Ago', 'Sep', 'Oct', 'Nov', 'Dic'];

function build(year: number, month: number, day: number): Date | null {
  const d = new Date(year, month, day);
  const valid = d.getFullYear() === year && d.getMonth() === month && d.getDate() === day;
  return valid ? d : null;
}

export function parseDeliveryDate(text: string | null | undefined): Date | null {
  if (!text) return null;
  const s = text.trim().toLowerCase().replace(/\./g, '');

  let m = s.match(/^(\d{4})-(\d{2})-(\d{2})/); // 2026-11-30
  if (m) return build(+m[1], +m[2] - 1, +m[3]);

  m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/); // 30/11/2026
  if (m) return build(+m[3], +m[2] - 1, +m[1]);

  m = s.match(/^(\d{1,2})\s+([a-záéíóú]+)\s+(\d{4})$/); // 30 nov 2026
  if (m) {
    const month = MONTH_INDEX[m[2]] ?? MONTH_INDEX[m[2].slice(0, 3)];
    if (month !== undefined) return build(+m[3], month, +m[1]);
  }
  return null;
}

/** Formato que usa toda la base y la app: '30 Nov 2026'. */
export function toDbDate(d: Date): string {
  return `${String(d.getDate()).padStart(2, '0')} ${MONTH_LABEL[d.getMonth()]} ${d.getFullYear()}`;
}

/** Valor para un <input type="date">: '2026-11-30'. */
export function toInputValue(d: Date): string {
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
}

/** Días que faltan desde hoy (negativo si ya pasó). */
export function daysUntil(d: Date): number {
  const start = (x: Date) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  return Math.round((start(d) - start(new Date())) / 86_400_000);
}

export function describeDays(n: number): string {
  if (n < 0) return n === -1 ? 'Venció ayer' : `Venció hace ${-n} días`;
  if (n === 0) return 'Vence hoy';
  if (n === 1) return 'Vence mañana';
  return `En ${n} días`;
}
