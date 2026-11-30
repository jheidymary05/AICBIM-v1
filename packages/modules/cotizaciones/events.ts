import type { DomainEventName } from '../../../core/src/events';

export const COTIZACIONES_EVENTS = {
  aprobada: 'cotizacion.aprobada' as DomainEventName,
  publicada: 'cotizacion.publicada' as DomainEventName
} as const;

export const COTIZACIONES_EMITS = [COTIZACIONES_EVENTS.aprobada, COTIZACIONES_EVENTS.publicada] as const;
export const COTIZACIONES_LISTENS = [] as const;
