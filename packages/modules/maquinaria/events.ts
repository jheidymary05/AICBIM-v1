import type { DomainEventName } from '../../../core/src/events';

export const MAQUINARIA_EVENTS = {
  parteAprobado: 'parte_maquinaria.aprobado' as DomainEventName,
  mantenimientoCompletado: 'mantenimiento.completado' as DomainEventName,
  equipoDisponible: 'equipo.disponible' as DomainEventName,
  alertaGenerada: 'alerta.generada' as DomainEventName
} as const;

export const MAQUINARIA_EMITS = [
  MAQUINARIA_EVENTS.parteAprobado,
  MAQUINARIA_EVENTS.mantenimientoCompletado,
  MAQUINARIA_EVENTS.equipoDisponible,
  MAQUINARIA_EVENTS.alertaGenerada
] as const;
export const MAQUINARIA_LISTENS = ['parte_diario.aprobado'] as const;
