import type { PermissionCode } from '../../../core/src/permissions';

export const PROYECTOS_PERMISSIONS = {
  crear: 'proyecto.crear' as PermissionCode,
  leer: 'proyecto.leer' as PermissionCode,
  editar: 'proyecto.editar' as PermissionCode,
  enviar: 'proyecto.enviar' as PermissionCode,
  aprobar: 'proyecto.aprobar' as PermissionCode,
  publicar: 'proyecto.publicar' as PermissionCode,
  anular: 'proyecto.anular' as PermissionCode
} as const;

export const PROYECTOS_PERMISSION_CODES = Object.values(PROYECTOS_PERMISSIONS);
