import type { PermissionCode } from '../../../core/src/permissions';

export const PORTAL_PERMISSIONS = {
  leer: 'portal.leer' as PermissionCode
} as const;

export const PORTAL_PERMISSION_CODES = Object.values(PORTAL_PERMISSIONS);
