import type { DomainEventName } from '../../../core/src/events';

export const NOTIFICACIONES_EVENTS = {
  notificacionEnviada: 'notificacion.enviada' as DomainEventName,
  alertaGenerada: 'alerta.generada' as DomainEventName
} as const;

export const NOTIFICACIONES_EMITS = [
  NOTIFICACIONES_EVENTS.notificacionEnviada,
  NOTIFICACIONES_EVENTS.alertaGenerada
] as const;
export const NOTIFICACIONES_LISTENS = [
  'documento.publicado',
  'portal.conforme',
  'portal.observado',
  'obra.cerrada',
  'proyecto.cerrado'
] as const;
