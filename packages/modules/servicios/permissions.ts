import type { PermissionCode } from '../../../core/src/permissions';

export const SERVICIOS_PERMISSIONS = {
  crear: 'servicio.crear' as PermissionCode,
  leer: 'servicio.leer' as PermissionCode,
  editar: 'servicio.editar' as PermissionCode,
  ver: 'servicio.ver' as PermissionCode
} as const;

export const SERVICIOS_PERMISSION_CODES = Object.values(SERVICIOS_PERMISSIONS);
