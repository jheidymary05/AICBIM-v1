export interface LiquidacionObraInput {
  montoContratoCents: number;
  montoFinalCents?: number;
  totalValorizadoCents: number;
  adelantosAmortizadosCents: number;
  penalidadesCents: number;
  fondoGarantiaCents: number;
}

export interface LiquidacionObraTotals {
  montoFinalCents: number;
  saldoFinalCents: number;
}

export type EstadoLiquidacion = 'BORRADOR' | 'EN_REVISION' | 'OBSERVADO' | 'APROBADO' | 'PUBLICADO' | 'ANULADO';

export interface CierreObraInput {
  estadoLiquidacion: EstadoLiquidacion;
  esGerente: boolean;
  obraCerrada: boolean;
}

export interface CierreObraDecision {
  puedeCerrar: boolean;
  motivo: string | null;
}

function assertCents(value: number, label: string): void {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new Error(`${label} debe estar en céntimos enteros y no ser negativo.`);
  }
}

export function calcularLiquidacionObra(input: LiquidacionObraInput): LiquidacionObraTotals {
  assertCents(input.montoContratoCents, 'Monto de contrato');
  assertCents(input.totalValorizadoCents, 'Total valorizado');
  assertCents(input.adelantosAmortizadosCents, 'Adelantos amortizados');
  assertCents(input.penalidadesCents, 'Penalidades');
  assertCents(input.fondoGarantiaCents, 'Fondo de garantía');

  const montoFinalCents = input.montoFinalCents ?? input.montoContratoCents;
  assertCents(montoFinalCents, 'Monto final');

  return {
    montoFinalCents,
    saldoFinalCents: montoFinalCents
      - input.totalValorizadoCents
      - input.adelantosAmortizadosCents
      - input.penalidadesCents
      - input.fondoGarantiaCents
  };
}

export function puedeCerrarObra(input: CierreObraInput): CierreObraDecision {
  if (!input.esGerente) return { puedeCerrar: false, motivo: 'Solo Gerencia puede cerrar una obra.' };
  if (input.obraCerrada) return { puedeCerrar: false, motivo: 'La obra ya está cerrada.' };
  if (input.estadoLiquidacion !== 'APROBADO' && input.estadoLiquidacion !== 'PUBLICADO') {
    return { puedeCerrar: false, motivo: 'La liquidación final debe estar aprobada.' };
  }
  return { puedeCerrar: true, motivo: null };
}
