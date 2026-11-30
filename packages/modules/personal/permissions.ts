import type { PermissionCode } from '../../../core/src/permissions';

export const PERSONAL_PERMISSIONS = {
  crear: 'personal.crear' as PermissionCode,
  leer: 'personal.leer' as PermissionCode,
  editar: 'personal.editar' as PermissionCode,
  enviar: 'personal.enviar' as PermissionCode,
  tareoCrear: 'tareo.crear' as PermissionCode,
  tareoAprobar: 'tareo.aprobar' as PermissionCode
} as const;

export const PERSONAL_PERMISSION_CODES = Object.values(PERSONAL_PERMISSIONS);
