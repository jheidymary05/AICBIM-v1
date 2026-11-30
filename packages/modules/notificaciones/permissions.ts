import type { PermissionCode } from '../../../core/src/permissions';

export const NOTIFICACIONES_PERMISSIONS = {
  leer: 'notificacion.leer' as PermissionCode,
  editar: 'notificacion.editar' as PermissionCode,
  ver: 'notificacion.ver' as PermissionCode
} as const;

export const NOTIFICACIONES_PERMISSION_CODES = Object.values(NOTIFICACIONES_PERMISSIONS);
