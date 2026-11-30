import type { RoleCode } from '../../../core/src/permissions';

export const NOTIFICATION_EVENTS = [
  'documento.enviado_revision',
  'documento.observado',
  'documento.aprobado',
  'documento.publicado',
  'portal.visto',
  'portal.conforme',
  'portal.observado',
  'equipo.documento_por_vencer',
  'mantenimiento.proximo',
  'factura.por_vencer',
  'factura.vencida',
  'stock.bajo_minimo',
  'personal.documento_por_vencer',
  'garantia.por_vencer',
  'licencia.obra_por_vencer',
  'sync.conflicto'
] as const;

export type NotificationEvent = (typeof NOTIFICATION_EVENTS)[number];

export type NotificationGroup = 'documento' | 'portal' | 'operacion' | 'finanzas' | 'sincronizacion';

export const NOTIFICATION_EVENT_LABELS: Record<NotificationEvent, string> = {
  'documento.enviado_revision': 'Documento enviado a revisión',
  'documento.observado': 'Documento observado',
  'documento.aprobado': 'Documento aprobado',
  'documento.publicado': 'Documento publicado',
  'portal.visto': 'Publicación vista por el cliente',
  'portal.conforme': 'Conformidad del cliente',
  'portal.observado': 'Observación del cliente',
  'equipo.documento_por_vencer': 'Documento de equipo por vencer',
  'mantenimiento.proximo': 'Mantenimiento preventivo próximo',
  'factura.por_vencer': 'Factura por vencer',
  'factura.vencida': 'Factura vencida',
  'stock.bajo_minimo': 'Stock bajo mínimo',
  'personal.documento_por_vencer': 'Documento de personal por vencer',
  'garantia.por_vencer': 'Carta fianza por vencer',
  'licencia.obra_por_vencer': 'Licencia de obra por vencer',
  'sync.conflicto': 'Conflicto de sincronización'
};

export const NOTIFICATION_EVENT_GROUPS: Record<NotificationEvent, NotificationGroup> = {
  'documento.enviado_revision': 'documento',
  'documento.observado': 'documento',
  'documento.aprobado': 'documento',
  'documento.publicado': 'documento',
  'portal.visto': 'portal',
  'portal.conforme': 'portal',
  'portal.observado': 'portal',
  'equipo.documento_por_vencer': 'operacion',
  'mantenimiento.proximo': 'operacion',
  'factura.por_vencer': 'finanzas',
  'factura.vencida': 'finanzas',
  'stock.bajo_minimo': 'operacion',
  'personal.documento_por_vencer': 'operacion',
  'garantia.por_vencer': 'finanzas',
  'licencia.obra_por_vencer': 'operacion',
  'sync.conflicto': 'sincronizacion'
};

export const NOTIFICATION_GROUP_LABELS: Record<NotificationGroup, string> = {
  documento: 'Aprobaciones y publicaciones',
  portal: 'Respuestas del cliente',
  operacion: 'Operación y vencimientos',
  finanzas: 'Finanzas y garantías',
  sincronizacion: 'Sincronización'
};

export const NOTIFICATION_EVENT_ROLES: Record<NotificationEvent, readonly RoleCode[]> = {
  'documento.enviado_revision': ['GER'],
  'documento.observado': [],
  'documento.aprobado': [],
  'documento.publicado': [],
  'portal.visto': ['GER'],
  'portal.conforme': ['GER'],
  'portal.observado': ['GER'],
  'equipo.documento_por_vencer': ['ADM', 'GER'],
  'mantenimiento.proximo': ['ADM', 'RES', 'GER'],
  'factura.por_vencer': ['ADM', 'GER'],
  'factura.vencida': ['ADM', 'GER'],
  'stock.bajo_minimo': ['ADM', 'GER'],
  'personal.documento_por_vencer': ['ADM', 'GER'],
  'garantia.por_vencer': ['ADM', 'GER'],
  'licencia.obra_por_vencer': ['ADM', 'RES', 'GER'],
  'sync.conflicto': ['GER']
};

export function rolesForNotification(event: NotificationEvent): readonly RoleCode[] {
  return NOTIFICATION_EVENT_ROLES[event];
}

export function notificationGroup(event: NotificationEvent): NotificationGroup {
  return NOTIFICATION_EVENT_GROUPS[event];
}

export function isNotificationEvent(value: string): value is NotificationEvent {
  return (NOTIFICATION_EVENTS as readonly string[]).includes(value);
}
