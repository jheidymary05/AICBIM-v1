import type { PermissionCode } from '../../../core/src/permissions';

export const SUBCONTRATOS_PERMISSIONS = {
  crear: 'subcontrato.crear' as PermissionCode,
  leer: 'subcontrato.leer' as PermissionCode,
  editar: 'subcontrato.editar' as PermissionCode,
  enviar: 'subcontrato.enviar' as PermissionCode,
  aprobar: 'subcontrato.aprobar' as PermissionCode,
  valorizacionCrear: 'subcontrato_valorizacion.crear' as PermissionCode,
  valorizacionLeer: 'subcontrato_valorizacion.leer' as PermissionCode,
  valorizacionEditar: 'subcontrato_valorizacion.editar' as PermissionCode,
  valorizacionAprobar: 'subcontrato_valorizacion.aprobar' as PermissionCode
} as const;

export const SUBCONTRATOS_PERMISSION_CODES = Object.values(SUBCONTRATOS_PERMISSIONS);
