import { limaDateKey } from '../../../shared/src/dates';

export type NivelAlertaGarantia = 'VENCIDO' | 'CRITICO' | 'ALTO' | 'MEDIO' | 'VIGENTE';
export type EstadoGarantia = 'VIGENTE' | 'RENOVADA' | 'DEVUELTA' | 'EJECUTADA';

export interface GarantiaResumen {
  id: string;
  tipo: string;
  numero: string;
  montoCents: number;
  fechaVencimiento: string;
  estado: EstadoGarantia;
}

const DAY_MS = 24 * 60 * 60 * 1000;

function dateKeyUtc(value: Date | string): string {
  if (typeof value === 'string') {
    if (!/^\d{4}-\d{2}-\d{2}/.test(value)) throw new Error(`Fecha no válida: ${value}`);
    return value.slice(0, 10);
  }
  return limaDateKey(value);
}

function utcDay(value: Date | string): number {
  const [year, month, day] = dateKeyUtc(value).split('-').map(Number);
  return Date.UTC(year, month - 1, day);
}

export function diasParaVencer(fechaVencimiento: Date | string, hoy: Date | string = new Date()): number {
  return Math.round((utcDay(fechaVencimiento) - utcDay(hoy)) / DAY_MS);
}

export function nivelAlertaGarantia(diasRestantes: number): NivelAlertaGarantia {
  if (diasRestantes < 0) return 'VENCIDO';
  if (diasRestantes <= 5) return 'CRITICO';
  if (diasRestantes <= 15) return 'ALTO';
  if (diasRestantes <= 30) return 'MEDIO';
  return 'VIGENTE';
}

export function requiereAccionGarantia(garantia: Pick<GarantiaResumen, 'fechaVencimiento' | 'estado'>, hoy: Date | string = new Date()): boolean {
  if (garantia.estado !== 'VIGENTE' && garantia.estado !== 'RENOVADA') return false;
  return diasParaVencer(garantia.fechaVencimiento, hoy) <= 30;
}

export function estaVigenteGarantia(estado: EstadoGarantia): boolean {
  return estado === 'VIGENTE' || estado === 'RENOVADA';
}
