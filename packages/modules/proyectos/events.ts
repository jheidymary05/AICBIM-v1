import type { DomainEventName } from '../../../core/src/events';

export const PROYECTOS_EVENTS = {
  creado: 'proyecto.creado' as DomainEventName
} as const;

export const PROYECTOS_EMITS = [PROYECTOS_EVENTS.creado] as const;
export const PROYECTOS_LISTENS = ['contrato.aprobado'] as const;
