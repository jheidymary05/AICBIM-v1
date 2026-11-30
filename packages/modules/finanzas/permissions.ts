import type { PermissionCode } from '../../../core/src/permissions';

export const FINANZAS_PERMISSIONS = {
  crear: 'finanzas.crear' as PermissionCode,
  leer: 'finanzas.leer' as PermissionCode,
  editar: 'finanzas.editar' as PermissionCode,
  enviar: 'finanzas.enviar' as PermissionCode,
  comprobanteCrear: 'comprobante.crear' as PermissionCode,
  comprobanteLeer: 'comprobante.leer' as PermissionCode,
  comprobanteAnular: 'comprobante.anular' as PermissionCode
} as const;

export const FINANZAS_PERMISSION_CODES = Object.values(FINANZAS_PERMISSIONS);
