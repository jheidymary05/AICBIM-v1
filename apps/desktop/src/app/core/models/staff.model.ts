import { PermissionCode, RoleCode, UserDelegation, UserScope } from '../auth/permissions';

export type StaffRole =
  | 'admin'
  | 'gerencia'
  | 'coordinador'
  | 'especialista_bim'
  | 'residente_obra'
  | 'supervisor';

export interface StaffProfile {
  id: string;
  full_name: string;
  role: StaffRole;
  email?: string;
  /** Tarifa de costo por hora usada en Consultoría BIM. */
  tarifa_hora?: number | null;
  /** Roles nuevos (multirol). Puede venir vacío en perfiles cacheados antiguos. */
  roles?: RoleCode[];
  /** Permisos efectivos resueltos por el servidor. */
  permissions?: PermissionCode[];
  /** Obras/proyectos asignados. Gerencia y Administración no necesitan alcance. */
  scopes?: UserScope[];
  /** Delegaciones temporales de aprobación vigentes. */
  delegations?: UserDelegation[];
}

/** Nombre legible de cada rol (se muestra en el menú de usuario). */
export const ROLE_LABELS: Record<StaffRole, string> = {
  admin: 'Administrador',
  gerencia: 'Gerencia',
  coordinador: 'Coordinador',
  especialista_bim: 'Especialista BIM',
  residente_obra: 'Residente de obra',
  supervisor: 'Supervisor'
};
