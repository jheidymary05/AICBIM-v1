import type { DomainEventName } from '../../../core/src/events';

export const PORTAL_EVENTS = {
  entregablePublicado: 'entregable.publicado' as DomainEventName,
  cotizacionPublicada: 'cotizacion.publicada' as DomainEventName
} as const;

export const PORTAL_EMITS = [] as const;
export const PORTAL_LISTENS = [PORTAL_EVENTS.entregablePublicado, PORTAL_EVENTS.cotizacionPublicada] as const;
