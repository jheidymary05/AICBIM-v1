import type { PermissionCode } from '../../../core/src/permissions';

export const CLIENTES_PERMISSIONS = {
  crear: 'cliente.crear' as PermissionCode,
  leer: 'cliente.leer' as PermissionCode,
  editar: 'cliente.editar' as PermissionCode,
  enviar: 'cliente.enviar' as PermissionCode
} as const;

export const CLIENTES_PERMISSION_CODES = Object.values(CLIENTES_PERMISSIONS);
