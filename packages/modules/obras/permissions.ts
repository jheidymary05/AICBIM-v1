import type { PermissionCode } from '../../../core/src/permissions';

export const OBRAS_PERMISSIONS = {
  presupuestoCrear: 'presupuesto.crear' as PermissionCode,
  presupuestoAprobar: 'presupuesto.aprobar' as PermissionCode,
  ejecucionCrear: 'ejecucion.crear' as PermissionCode,
  ejecucionEnviar: 'ejecucion.enviar' as PermissionCode,
  valorizacionCrear: 'valorizacion.crear' as PermissionCode,
  valorizacionAprobar: 'valorizacion.aprobar' as PermissionCode,
  valorizacionPublicar: 'valorizacion.publicar' as PermissionCode
} as const;

export const OBRAS_PERMISSION_CODES = Object.values(OBRAS_PERMISSIONS);
