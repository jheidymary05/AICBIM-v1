import type { PermissionCode } from '../../../core/src/permissions';

export const LOGISTICA_PERMISSIONS = {
  crear: 'logistica.crear' as PermissionCode,
  leer: 'logistica.leer' as PermissionCode,
  editar: 'logistica.editar' as PermissionCode,
  enviar: 'logistica.enviar' as PermissionCode,
  aprobar: 'logistica.aprobar' as PermissionCode,
  anular: 'logistica.anular' as PermissionCode
} as const;

export const LOGISTICA_PERMISSION_CODES = Object.values(LOGISTICA_PERMISSIONS);
