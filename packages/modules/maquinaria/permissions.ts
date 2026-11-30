import type { PermissionCode } from '../../../core/src/permissions';

export const MAQUINARIA_PERMISSIONS = {
  crear: 'maquinaria.crear' as PermissionCode,
  leer: 'maquinaria.leer' as PermissionCode,
  editar: 'maquinaria.editar' as PermissionCode,
  enviar: 'maquinaria.enviar' as PermissionCode,
  parteCrear: 'parte_maquinaria.crear' as PermissionCode,
  parteAprobar: 'parte_maquinaria.aprobar' as PermissionCode,
  mantenimientoCrear: 'mantenimiento.crear' as PermissionCode,
  mantenimientoAprobar: 'mantenimiento.aprobar' as PermissionCode
} as const;

export const MAQUINARIA_PERMISSION_CODES = Object.values(MAQUINARIA_PERMISSIONS);
