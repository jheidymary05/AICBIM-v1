import type { DomainEventName } from '../../../core/src/events';

export const PERSONAL_EVENTS = {
  tareoAprobado: 'tareo.aprobado' as DomainEventName
} as const;

export const PERSONAL_EMITS = [PERSONAL_EVENTS.tareoAprobado] as const;
export const PERSONAL_LISTENS = ['parte_diario.aprobado'] as const;
