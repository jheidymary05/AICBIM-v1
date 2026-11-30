import type { DomainEventName } from '../../../core/src/events';

export const SUBCONTRATOS_EVENTS = {
  subcontratoAprobado: 'subcontrato.aprobado' as DomainEventName,
  valorizacionAprobada: 'subcontrato_valorizacion.aprobada' as DomainEventName
} as const;

export const SUBCONTRATOS_EMITS = [
  SUBCONTRATOS_EVENTS.subcontratoAprobado,
  SUBCONTRATOS_EVENTS.valorizacionAprobada
] as const;
export const SUBCONTRATOS_LISTENS = ['valorizacion.aprobada'] as const;
