import type { DomainEventName } from '../../../core/src/events';

export const CLIENTES_EVENTS = {
  creado: 'cliente.creado' as DomainEventName
} as const;

export const CLIENTES_EMITS = [CLIENTES_EVENTS.creado] as const;
export const CLIENTES_LISTENS = [] as const;
