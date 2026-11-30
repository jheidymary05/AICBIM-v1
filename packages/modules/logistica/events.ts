import type { DomainEventName } from '../../../core/src/events';

export const LOGISTICA_EVENTS = {
  requerimientoAprobado: 'requerimiento.aprobado' as DomainEventName
} as const;

export const LOGISTICA_EMITS = [LOGISTICA_EVENTS.requerimientoAprobado] as const;
export const LOGISTICA_LISTENS = ['presupuesto.aprobado'] as const;
