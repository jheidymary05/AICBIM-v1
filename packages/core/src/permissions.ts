export const MODULES = [
  'configuracion',
  'usuario',
  'cliente',
  'cotizacion',
  'solicitud',
  'contrato',
  'proyecto',
  'presupuesto',
  'ejecucion',
  'valorizacion',
  'maquinaria',
  'parte_maquinaria',
  'mantenimiento',
  'logistica',
  'personal',
  'tareo',
  'finanzas',
  'comprobante',
  'reporte',
  'auditoria',
  'aprobacion',
  'publicacion',
  'delegacion',
  'portal',
  'servicio',
  'subcontrato',
  'subcontrato_valorizacion',
  'garantia',
  'licencia',
  'notificacion',
  'cierre'
] as const;

export type ModuleCode = (typeof MODULES)[number];

export const ACTIONS = ['crear', 'leer', 'editar', 'preciar', 'enviar', 'aprobar', 'publicar', 'anular', 'ver', 'lote'] as const;

export type ActionCode = (typeof ACTIONS)[number];

export type PermissionCode = `${ModuleCode}.${ActionCode}`;

export const ALL_PERMISSIONS = MODULES.flatMap(modulo =>
  ACTIONS.map(accion => `${modulo}.${accion}` as PermissionCode)
);

export const ROLE_CODES = ['GER', 'ING', 'RES', 'ADM', 'CLI'] as const;

export type RoleCode = (typeof ROLE_CODES)[number];

export const ROLE_CODE_LABELS: Record<RoleCode, string> = {
  GER: 'Gerente General',
  ING: 'Ingeniería / BIM',
  RES: 'Residente de obra',
  ADM: 'Administración',
  CLI: 'Cliente'
};

export const MODULE_LABELS: Record<ModuleCode, string> = {
  configuracion: 'Configuración',
  usuario: 'Usuarios',
  cliente: 'Clientes',
  cotizacion: 'Cotizaciones',
  solicitud: 'Solicitudes de servicio',
  contrato: 'Contratos',
  proyecto: 'Proyectos',
  presupuesto: 'Presupuestos',
  ejecucion: 'Ejecución de obra',
  valorizacion: 'Valorizaciones',
  maquinaria: 'Maquinaria',
  parte_maquinaria: 'Partes de maquinaria',
  mantenimiento: 'Mantenimiento',
  logistica: 'Logística',
  personal: 'Personal',
  tareo: 'Tareo',
  finanzas: 'Finanzas',
  comprobante: 'Comprobantes',
  reporte: 'Reportes',
  auditoria: 'Auditoría',
  aprobacion: 'Aprobaciones',
  publicacion: 'Publicaciones',
  delegacion: 'Delegaciones',
  portal: 'Portal de clientes',
  servicio: 'Catálogo de servicios',
  subcontrato: 'Subcontratos',
  subcontrato_valorizacion: 'Valorizaciones de subcontrato',
  garantia: 'Cartas fianza',
  licencia: 'Licencias de obra',
  notificacion: 'Notificaciones',
  cierre: 'Cierre de obra'
};

export interface UserScope {
  tipo: 'OBRA' | 'PROYECTO';
  referencia_id: number;
}

export interface UserDelegation {
  de_usuario?: string;
  tipo_documento: string;
  fecha_fin: string;
}

function perms(
  modules: Partial<Record<ModuleCode, readonly ActionCode[]>>
): PermissionCode[] {
  return Object.entries(modules).flatMap(([modulo, acciones]) =>
    (acciones ?? []).map(accion => `${modulo}.${accion}` as PermissionCode)
  );
}

export const PERMISSIONS_BY_ROLE: Record<RoleCode, PermissionCode[]> = {
  GER: [...ALL_PERMISSIONS],
  ADM: perms({
    configuracion: ['leer'],
    usuario: ['leer'],
    cliente: ['crear', 'leer', 'editar', 'enviar'],
    cotizacion: ['crear', 'leer', 'editar', 'enviar'],
    solicitud: ['crear', 'leer', 'ver'],
    contrato: ['crear', 'leer', 'editar', 'enviar'],
    proyecto: ['leer'],
    presupuesto: ['leer'],
    ejecucion: ['leer'],
    valorizacion: ['leer', 'editar'],
    maquinaria: ['crear', 'leer', 'editar', 'enviar'],
    parte_maquinaria: ['leer'],
    mantenimiento: ['crear', 'leer', 'editar', 'enviar'],
    logistica: ['crear', 'leer', 'editar', 'enviar'],
    personal: ['crear', 'leer', 'editar', 'enviar'],
    tareo: ['leer', 'editar'],
    finanzas: ['crear', 'leer', 'editar', 'enviar'],
    comprobante: ['crear', 'leer', 'editar', 'enviar'],
    servicio: ['crear', 'leer', 'editar', 'ver'],
    subcontrato: ['leer', 'ver'],
    subcontrato_valorizacion: ['leer', 'ver'],
    garantia: ['crear', 'leer', 'editar', 'anular', 'ver'],
    licencia: ['crear', 'leer', 'editar', 'ver'],
    notificacion: ['leer', 'editar', 'ver'],
    cierre: ['leer', 'ver'],
    reporte: ['ver'],
    publicacion: ['leer']
  }),
  ING: perms({
    cliente: ['leer'],
    cotizacion: ['crear', 'leer', 'editar', 'enviar'],
    solicitud: ['leer', 'preciar', 'ver'],
    contrato: ['leer'],
    proyecto: ['crear', 'leer', 'editar', 'enviar'],
    presupuesto: ['crear', 'leer', 'editar', 'enviar'],
    ejecucion: ['leer'],
    valorizacion: ['leer', 'editar'],
    maquinaria: ['leer'],
    parte_maquinaria: ['leer'],
    logistica: ['crear', 'leer'],
    personal: ['leer'],
    servicio: ['leer', 'ver'],
    subcontrato: ['leer', 'ver'],
    licencia: ['leer', 'ver'],
    notificacion: ['leer', 'ver'],
    cierre: ['leer', 'ver'],
    reporte: ['ver'],
    publicacion: ['leer']
  }),
  RES: perms({
    cliente: ['leer'],
    cotizacion: ['leer'],
    solicitud: ['leer', 'ver'],
    contrato: ['leer'],
    proyecto: ['leer'],
    presupuesto: ['leer'],
    ejecucion: ['crear', 'leer', 'editar', 'enviar'],
    valorizacion: ['crear', 'leer', 'editar', 'enviar'],
    maquinaria: ['leer'],
    parte_maquinaria: ['crear', 'leer', 'editar', 'enviar'],
    mantenimiento: ['crear', 'leer'],
    logistica: ['crear', 'leer'],
    personal: ['leer'],
    tareo: ['crear', 'leer', 'editar', 'enviar'],
    finanzas: ['crear'],
    servicio: ['leer', 'ver'],
    subcontrato: ['crear', 'leer', 'editar', 'enviar', 'ver'],
    subcontrato_valorizacion: ['crear', 'leer', 'editar', 'enviar', 'ver'],
    licencia: ['crear', 'leer', 'editar', 'ver'],
    notificacion: ['leer', 'ver'],
    cierre: ['crear', 'leer', 'editar', 'enviar', 'ver'],
    reporte: ['ver'],
    publicacion: ['leer']
  }),
  CLI: perms({ portal: ['leer'], notificacion: ['leer', 'ver'] })
};

export const LEGACY_ROLE_MAP: Record<string, RoleCode[]> = {
  admin: ['GER', 'ADM'],
  gerencia: ['GER'],
  coordinador: ['ING'],
  especialista_bim: ['ING'],
  residente_obra: ['RES'],
  supervisor: ['RES']
};

export function permissionsForRoles(roles: readonly RoleCode[]): PermissionCode[] {
  return [...new Set(roles.flatMap(role => PERMISSIONS_BY_ROLE[role] ?? []))];
}

export function permissionsForLegacyRole(role: string): PermissionCode[] {
  return permissionsForRoles(LEGACY_ROLE_MAP[role] ?? []);
}

export function can(granted: readonly PermissionCode[], required: PermissionCode): boolean {
  return granted.includes(required);
}

export function canAny(granted: readonly PermissionCode[], required: readonly PermissionCode[]): boolean {
  return required.some(code => can(granted, code));
}

export function canAll(granted: readonly PermissionCode[], required: readonly PermissionCode[]): boolean {
  return required.every(code => can(granted, code));
}
