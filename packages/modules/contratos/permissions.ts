import type { PermissionCode } from '../../../core/src/permissions';

export const CONTRATOS_PERMISSIONS = {
  crear: 'contrato.crear' as PermissionCode,
  leer: 'contrato.leer' as PermissionCode,
  editar: 'contrato.editar' as PermissionCode,
  enviar: 'contrato.enviar' as PermissionCode,
  aprobar: 'contrato.aprobar' as PermissionCode,
  publicar: 'contrato.publicar' as PermissionCode,
  anular: 'contrato.anular' as PermissionCode
} as const;

export const CONTRATOS_PERMISSION_CODES = Object.values(CONTRATOS_PERMISSIONS);
