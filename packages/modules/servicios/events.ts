import type { DomainEventName } from '../../../core/src/events';

export const SERVICIOS_EVENTS = {
  servicioCreado: 'servicio.creado' as DomainEventName,
  servicioActualizado: 'servicio.actualizado' as DomainEventName
} as const;

export const SERVICIOS_EMITS = [
  SERVICIOS_EVENTS.servicioCreado,
  SERVICIOS_EVENTS.servicioActualizado
] as const;
export const SERVICIOS_LISTENS = ['cotizacion.aprobada'] as const;
