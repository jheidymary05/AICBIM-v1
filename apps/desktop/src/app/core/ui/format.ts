/** Mensaje legible de cualquier error (incluye los `raise exception` de las funciones SQL). */
export function errorText(e: unknown, fallback = 'Ocurrió un error inesperado.'): string {
  if (typeof e === 'string') return e;
  if (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string') {
    return (e as { message: string }).message;
  }
  return fallback;
}

export function clampPercent(value: number | null | undefined, decimals = 0): number {
  const n = Number(value ?? 0);
  if (!Number.isFinite(n)) return 0;
  const pct = n > 1 ? n : n * 100;
  const factor = 10 ** decimals;
  return Math.min(100, Math.max(0, Math.round(pct * factor) / factor));
}

export function clampFraction(value: number | null | undefined): number {
  return clampPercent(value, 4) / 100;
}

export function initialsOf(name: string | null | undefined): string {
  const parts = (name ?? '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  const second = parts.length > 1 ? parts[1][0] : '';
  return (parts[0][0] + second).toUpperCase();
}

export function relativeDate(iso?: string | null): string {
  if (!iso) return '';
  const days = Math.floor((Date.now() - new Date(iso).getTime()) / 86_400_000);
  if (days <= 0) return 'hoy';
  if (days === 1) return 'ayer';
  if (days < 30) return `hace ${days} días`;
  const months = Math.floor(days / 30);
  if (months < 12) return months === 1 ? 'hace 1 mes' : `hace ${months} meses`;
  const years = Math.floor(months / 12);
  return years === 1 ? 'hace 1 año' : `hace ${years} años`;
}
