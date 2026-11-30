export type ClientSegment = 'clave' | 'oportunidad' | 'crecimiento' | 'activar' | 'riesgo';
export type ClientPriority = 'alta' | 'media' | 'baja';
export type FactorImpact = 'up' | 'down' | 'neutral';

export interface ClientFactor {
  label: string;
  value: string;
  impact: FactorImpact;
}

export interface ClientIntelligence {
  /** Probabilidad estimada de cierre/renovación, 0–100. */
  score: number;
  /** Riesgo estimado de fuga o inactividad, 0–100. */
  risk: number;
  segment: ClientSegment;
  priority: ClientPriority;
  nextAction: string;
  factors: ClientFactor[];
}

export interface ClientSignals {
  hasAccount: boolean;
  hasRuc: boolean;
  hasEmail: boolean;
  hasPhone: boolean;
  projectCount: number;
  activeProjectCount: number;
  contractCount: number;
  contractValue: number;
  quoteCount: number;
  openQuoteCount: number;
  approvedQuoteCount: number;
  avgProgress: number;
  daysSinceActivity: number;
}

const clamp = (value: number, min = 0, max = 1): number => Math.min(max, Math.max(min, value));
const sigmoid = (value: number): number => 1 / (1 + Math.exp(-value));

const MONEY = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', maximumFractionDigits: 0 });
const money = (value: number): string => MONEY.format(value);

export function clientIntelligence(signals: ClientSignals): ClientIntelligence {
  const conversion = signals.quoteCount > 0 ? signals.approvedQuoteCount / signals.quoteCount : 0;
  const pipeline = clamp(signals.openQuoteCount / 2);
  const portfolio = clamp((signals.activeProjectCount + signals.contractCount * 0.7) / 3);
  const value = clamp(Math.log10(1 + Math.max(0, signals.contractValue)) / 6);
  const recency = Math.exp(-Math.max(0, signals.daysSinceActivity) / 90);
  const engagement = signals.hasAccount ? 1 : 0;
  const digital = (signals.hasEmail ? 0.45 : 0) + (signals.hasPhone ? 0.3 : 0) + (signals.hasRuc ? 0.25 : 0);

  const raw = -1.4
    + 2.1 * conversion
    + 1.6 * pipeline
    + 1.5 * portfolio
    + 1.2 * value
    + 0.8 * engagement
    + 0.7 * recency
    + 0.5 * digital;

  const score = Math.round(sigmoid(raw) * 100);
  const quality = clamp(digital);
  const inactivity = clamp((signals.daysSinceActivity - 45) / 180);
  const stalledPipeline = signals.quoteCount > 0 && signals.openQuoteCount === 0 ? 1 : 0;
  const dormant = signals.projectCount === 0 && signals.contractCount === 0 ? clamp(signals.daysSinceActivity / 60) : 0;

  const riskRaw = -1.9
    + 2.8 * (1 - quality)
    + 2.4 * inactivity
    + 1.4 * stalledPipeline
    + 2.1 * dormant;
  const risk = Math.round(sigmoid(riskRaw) * 100);

  let segment: ClientSegment;
  if (risk >= 65 && signals.projectCount + signals.contractCount > 0) segment = 'riesgo';
  else if (score >= 75 && (signals.contractValue >= 100_000 || signals.contractCount >= 2)) segment = 'clave';
  else if (signals.openQuoteCount > 0) segment = 'oportunidad';
  else if (signals.projectCount > 0 || signals.contractCount > 0) segment = 'crecimiento';
  else segment = 'activar';

  let priority: ClientPriority;
  if (risk >= 70 || score >= 75 || (signals.openQuoteCount > 0 && score >= 55)) priority = 'alta';
  else if (score >= 45) priority = 'media';
  else priority = 'baja';

  let nextAction: string;
  if (!signals.hasRuc) nextAction = 'Completar el RUC para facturación y contratos.';
  else if (!signals.hasEmail) nextAction = 'Registrar el correo para vincular su cuenta en la app.';
  else if (signals.openQuoteCount > 0) {
    nextAction = `Hacer seguimiento a ${signals.openQuoteCount} ${signals.openQuoteCount === 1 ? 'cotización abierta' : 'cotizaciones abiertas'}.`;
  } else if (signals.projectCount === 0 && signals.contractCount === 0) {
    nextAction = 'Crear la primera cotización para activar la cuenta.';
  } else if (signals.contractValue === 0 && signals.projectCount > 0) {
    nextAction = 'Formalizar el contrato del proyecto en curso.';
  } else if (risk >= 65) {
    nextAction = 'Reactivar la cuenta con un contacto directo esta semana.';
  } else if (signals.contractCount > 0) {
    nextAction = 'Buscar ampliación, renovación o un nuevo servicio.';
  } else {
    nextAction = 'Mantener el contacto y registrar la próxima oportunidad.';
  }

  const factors: ClientFactor[] = [
    {
      label: 'Conversión',
      value: signals.quoteCount > 0 ? `${Math.round(conversion * 100)}%` : 'Sin historial',
      impact: conversion >= 0.6 ? 'up' : conversion > 0 ? 'neutral' : 'down'
    },
    {
      label: 'Pipeline abierto',
      value: `${signals.openQuoteCount}`,
      impact: signals.openQuoteCount > 0 ? 'up' : 'neutral'
    },
    {
      label: 'Valor contratado',
      value: money(signals.contractValue),
      impact: signals.contractValue >= 100_000 ? 'up' : signals.contractValue > 0 ? 'neutral' : 'down'
    },
    {
      label: 'Actividad',
      value: signals.daysSinceActivity <= 30 ? 'Reciente' : signals.daysSinceActivity <= 90 ? 'Media' : 'Inactiva',
      impact: signals.daysSinceActivity <= 30 ? 'up' : signals.daysSinceActivity <= 90 ? 'neutral' : 'down'
    },
    {
      label: 'Calidad de ficha',
      value: `${[signals.hasRuc, signals.hasEmail, signals.hasPhone].filter(Boolean).length}/3`,
      impact: quality >= 0.75 ? 'up' : quality >= 0.4 ? 'neutral' : 'down'
    },
    {
      label: 'Avance portafolio',
      value: `${Math.round(clamp(signals.avgProgress) * 100)}%`,
      impact: signals.avgProgress >= 0.6 ? 'up' : signals.avgProgress > 0 ? 'neutral' : 'down'
    }
  ];

  return { score, risk, segment, priority, nextAction, factors };
}

export const SEGMENT_LABEL: Record<ClientSegment, string> = {
  clave: 'Cuenta clave',
  oportunidad: 'Oportunidad caliente',
  crecimiento: 'En crecimiento',
  activar: 'Por activar',
  riesgo: 'En riesgo'
};

export const PRIORITY_LABEL: Record<ClientPriority, string> = {
  alta: 'Prioridad alta',
  media: 'Prioridad media',
  baja: 'Prioridad baja'
};
