import type { PermissionCode } from '../../../core/src/permissions';

export const REPORTES_PERMISSIONS = {
  ver: 'reporte.ver' as PermissionCode,
  leer: 'reporte.leer' as PermissionCode
} as const;

export const REPORTES_PERMISSION_CODES = Object.values(REPORTES_PERMISSIONS);
