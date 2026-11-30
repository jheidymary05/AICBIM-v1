import type { PermissionCode } from '../../../core/src/permissions';

export const COTIZACIONES_PERMISSIONS = {
  crear: 'cotizacion.crear' as PermissionCode,
  leer: 'cotizacion.leer' as PermissionCode,
  editar: 'cotizacion.editar' as PermissionCode,
  enviar: 'cotizacion.enviar' as PermissionCode,
  aprobar: 'cotizacion.aprobar' as PermissionCode,
  publicar: 'cotizacion.publicar' as PermissionCode,
  anular: 'cotizacion.anular' as PermissionCode
} as const;

export const COTIZACIONES_PERMISSION_CODES = Object.values(COTIZACIONES_PERMISSIONS);
