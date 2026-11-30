import type { DomainEventName } from '../../../core/src/events';

export const OBRAS_EVENTS = {
  presupuestoAprobado: 'presupuesto.aprobado' as DomainEventName,
  parteDiarioAprobado: 'parte_diario.aprobado' as DomainEventName,
  valorizacionAprobada: 'valorizacion.aprobada' as DomainEventName
} as const;

export const OBRAS_EMITS = [
  OBRAS_EVENTS.presupuestoAprobado,
  OBRAS_EVENTS.parteDiarioAprobado,
  OBRAS_EVENTS.valorizacionAprobada
] as const;
export const OBRAS_LISTENS = ['tareo.aprobado', 'parte_maquinaria.aprobado'] as const;
