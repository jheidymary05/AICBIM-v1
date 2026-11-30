export type ModuleStatus = 'operativo' | 'parcial' | 'planificado';
export type FeatureState = 'listo' | 'parcial' | 'pendiente';

export interface ModuleFeature {
  label: string;
  state: FeatureState;
}

export interface SystemModule {
  name: string;
  commercial?: string;
  description: string;
  group: string;
  status: ModuleStatus;
  route?: string;
  icon: string;
  owner: string;
  nextStep?: string;
  features: ModuleFeature[];
}

export const MODULE_GROUPS = [
  'Operación general',
  'Ingeniería (CIIU 7110)',
  'Obras civiles y construcción civil (CIIU 4290)',
  'Administración',
  'App de clientes'
];

const FEATURE_WEIGHT: Record<FeatureState, number> = {
  listo: 1,
  parcial: 0.5,
  pendiente: 0
};

/** Avance del módulo: una capacidad lista suma completo y una a medias suma la mitad. */
export function moduleProgress(module: SystemModule): number {
  if (module.features.length === 0) return 0;
  const weight = module.features.reduce((sum, feature) => sum + FEATURE_WEIGHT[feature.state], 0);
  return Math.round((weight / module.features.length) * 100);
}

/** El estado refleja lo que existe hoy; el resto del plan está en specs/tasks.md. */
export const SYSTEM_MODULES: SystemModule[] = [
  {
    group: MODULE_GROUPS[0],
    name: 'Cotizaciones',
    description: 'Recibir, valorizar y decidir solicitudes de servicio. Al aprobar se generan el contrato y el proyecto vinculados.',
    status: 'operativo',
    route: '/cotizaciones',
    icon: 'request_quote',
    owner: 'Comercial y Gerencia',
    features: [
      { label: 'Bandeja, búsqueda, filtros y detalle', state: 'listo' },
      { label: 'Alta y edición de solicitudes', state: 'listo' },
      { label: 'Aprobación con contrato y proyecto automáticos', state: 'listo' },
      { label: 'Rechazo con motivo y trazabilidad', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[0],
    name: 'Solicitudes de servicio',
    description: 'Recibir pedidos del cliente o del equipo, asignar ingeniero, registrar precio y aprobarlo en Gerencia antes de cotizar.',
    status: 'operativo',
    route: '/solicitudes',
    icon: 'support_agent',
    owner: 'Ingeniería y Gerencia',
    features: [
      { label: 'Registro de solicitudes desde el panel', state: 'listo' },
      { label: 'RPC seguro para solicitudes desde la app del cliente', state: 'listo' },
      { label: 'Precio por ingeniero asignado', state: 'listo' },
      { label: 'Aprobación de precio y cotización generada', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[0],
    name: 'Proyectos',
    description: 'Controlar estado, avance, coordinador, fecha de entrega y contrato de cada proyecto de ingeniería u obra.',
    status: 'operativo',
    route: '/proyectos',
    icon: 'engineering',
    owner: 'Coordinación',
    features: [
      { label: 'Estado, avance y coordinador', state: 'listo' },
      { label: 'Fecha de entrega y contrato vinculado', state: 'listo' },
      { label: 'Edición desde la ficha (solo admin/gerencia)', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[0],
    name: 'Clientes',
    description: 'Mantener la ficha de empresas y personas, sus vínculos comerciales y la priorización de la cartera.',
    status: 'operativo',
    route: '/clientes',
    icon: 'groups',
    owner: 'Gerencia comercial',
    features: [
      { label: 'Empresas, entidades y personas naturales', state: 'listo' },
      { label: 'Scoring ML, prioridad y riesgo', state: 'listo' },
      { label: 'Ficha, accesos y vínculos comerciales', state: 'listo' },
      { label: 'Acceso real desde la app del cliente', state: 'pendiente' }
    ]
  },
  {
    group: MODULE_GROUPS[0],
    name: 'Contratos',
    commercial: 'Nexus CRM & Contracts',
    description: 'Formalizar el acuerdo con el cliente: monto, estado, PDF firmado y vínculo con el proyecto.',
    status: 'parcial',
    route: '/contratos',
    icon: 'description',
    owner: 'Administración',
    nextStep: 'Aplicar el bucket y la columna de documentos para habilitar el PDF firmado en producción.',
    features: [
      { label: 'Alta, edición, estados y montos', state: 'listo' },
      { label: 'Asignación a proyectos sin contrato', state: 'listo' },
      { label: 'PDF firmado, reemplazo y visor', state: 'parcial' },
      { label: 'Hitos de pago por contrato', state: 'pendiente' }
    ]
  },

  {
    group: MODULE_GROUPS[1],
    name: 'Entregables BIM',
    commercial: 'BIM Studio & Dossier',
    description: 'Producir y controlar el expediente técnico: modelos IFC/RVT, niveles LOD, interferencias y revisiones.',
    status: 'operativo',
    route: '/proyectos',
    icon: 'architecture',
    owner: 'Equipo BIM',
    nextStep: 'Aplicar la migración de Consultoría BIM en Supabase para sincronizar entregables y revisiones en producción.',
    features: [
      { label: 'Expediente técnico y entregables por disciplina', state: 'listo' },
      { label: 'Niveles LOD 200 a 500 y revisiones', state: 'listo' },
      { label: 'Control de incidencias e interferencias', state: 'listo' },
      { label: 'Especialistas asignados y consultas RFI', state: 'listo' }
    ]
  },

  {
    group: MODULE_GROUPS[2],
    name: 'Ejecución de obra',
    commercial: 'FieldOps & Works',
    description: 'Controlar presupuesto, cronograma, cuaderno, partes diarios, valorizaciones, calidad y SSOMA de cada obra.',
    status: 'operativo',
    route: '/obras',
    icon: 'construction',
    owner: 'Residente de obra',
    nextStep: 'Aplicar la migración de Obras Civiles en Supabase y validar RLS y Storage en producción.',
    features: [
      { label: 'Presupuesto, APU e importación Excel', state: 'listo' },
      { label: 'Cronograma valorizado y avance programado', state: 'listo' },
      { label: 'Cuaderno de obra, partes diarios y metrados', state: 'listo' },
      { label: 'Valorizaciones y avance físico acumulado', state: 'listo' },
      { label: 'Calidad, SSOMA, requerimientos y documentos', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[2],
    name: 'Maquinaria y recursos',
    commercial: 'Fleet & Asset Control',
    description: 'Controlar maquinaria, vehículos y equipos: uso diario, disponibilidad, combustible, mantenimiento y alquileres.',
    status: 'operativo',
    route: '/maquinaria',
    icon: 'precision_manufacturing',
    owner: 'Logística de obra',
    nextStep: 'Aplicar la migración de Maquinaria y Equipos en Supabase y validar RLS, Storage y aprobaciones.',
    features: [
      { label: 'Ficha de flota, documentos y vencimientos', state: 'listo' },
      { label: 'Asignaciones, disponibilidad y alquileres', state: 'listo' },
      { label: 'Partes diarios con aprobación y offline', state: 'listo' },
      { label: 'Combustible, rendimiento y costos por hora', state: 'listo' },
      { label: 'Planes y órdenes de mantenimiento', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[2],
    name: 'Logística y almacén',
    commercial: 'Supply & Warehouse',
    description: 'Gestionar requerimientos, cotizaciones, órdenes de compra, almacenes, kardex, herramientas y proveedores.',
    status: 'operativo',
    route: '/logistica',
    icon: 'inventory_2',
    owner: 'Logística de obra',
    nextStep: 'Aplicar la migración de Logística y Personal en Supabase y validar RLS, RPCs y Storage.',
    features: [
      { label: 'Requerimientos offline con aprobación', state: 'listo' },
      { label: 'Cotizaciones, comparativo y órdenes de compra', state: 'listo' },
      { label: 'Almacenes, stock mínimo, kardex y transferencias', state: 'listo' },
      { label: 'Herramientas entregadas y devoluciones', state: 'listo' },
      { label: 'Proveedores, contactos y cuentas bancarias', state: 'listo' }
    ]
  },

  {
    group: MODULE_GROUPS[3],
    name: 'Finanzas',
    commercial: 'Finance & Billing',
    description: 'Emitir comprobantes electrónicos, cobrar facturas, pagar proveedores, controlar caja chica, impuestos y rentabilidad por obra.',
    status: 'operativo',
    route: '/finanzas',
    icon: 'account_balance_wallet',
    owner: 'Administración / Gerencia',
    nextStep: 'Aplicar la migración de Finanzas en Supabase, desplegar la Edge Function de emisión y validar RLS y Storage.',
    features: [
      { label: 'Comprobantes desde valorización, alquiler y venta directa', state: 'listo' },
      { label: 'Emisión electrónica y cola offline de pendientes', state: 'parcial' },
      { label: 'Cobranzas, detracciones y cuentas por cobrar', state: 'listo' },
      { label: 'Pagos a proveedores y cuentas por pagar', state: 'listo' },
      { label: 'Caja chica, rendiciones y reposiciones', state: 'listo' },
      { label: 'IGV, SENCICO y rentabilidad real por obra', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Reportes',
    commercial: 'Insight & Reports',
    description: 'Exportar a Excel o imprimir reportes operativos y financieros: cotizaciones, contratos, valorizaciones, partes, kardex, equipo y cartera.',
    status: 'operativo',
    route: '/reportes',
    icon: 'summarize',
    owner: 'Gerencia / Administración',
    features: [
      { label: 'Reportes comerciales y contractuales', state: 'listo' },
      { label: 'Valorizaciones, partes e informe mensual de obra', state: 'listo' },
      { label: 'Historial de equipo y kardex de almacén', state: 'listo' },
      { label: 'Cuentas por cobrar, por pagar y rentabilidad', state: 'listo' },
      { label: 'Exportación Excel y PDF imprimible', state: 'listo' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Documentos',
    commercial: 'Vault & DataCore',
    description: 'Guardar y versionar los archivos de cada proyecto con registro de quién los subió y cuándo.',
    status: 'parcial',
    icon: 'picture_as_pdf',
    owner: 'Administración',
    nextStep: 'Repositorio por proyecto y control de versiones.',
    features: [
      { label: 'PDF firmado por contrato', state: 'parcial' },
      { label: 'Visor y URL firmada', state: 'parcial' },
      { label: 'Repositorio documental por proyecto', state: 'pendiente' },
      { label: 'Versionado de documentos aprobados', state: 'pendiente' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Configuración',
    description: 'Definir la empresa, los parámetros tributarios y las reglas de operación del sistema.',
    status: 'operativo',
    route: '/configuracion',
    icon: 'tune',
    owner: 'Administración / Gerencia',
    features: [
      { label: 'Datos de la empresa y líneas de negocio', state: 'listo' },
      { label: 'IGV, UIT, SENCICO, moneda y límites de aprobación', state: 'listo' },
      { label: 'Catálogos de detracciones, series y tipo de cambio', state: 'parcial' },
      { label: 'Historial de cambios de parámetros', state: 'pendiente' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Personas y accesos',
    description: 'Dar de alta al personal, asignar roles y mantener actualizados los permisos de cada cuenta.',
    status: 'parcial',
    icon: 'admin_panel_settings',
    owner: 'Administración / TI',
    nextStep: 'Crear la función de servidor para altas y asignación de roles desde el panel.',
    features: [
      { label: 'Personal y roles registrados en la base de datos', state: 'listo' },
      { label: 'Permisos por rol en cada pantalla', state: 'parcial' },
      { label: 'Alta de personal desde el panel', state: 'pendiente' },
      { label: 'Asignación de roles desde el panel', state: 'pendiente' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Nómina y asistencia',
    commercial: 'Talent & Payroll Hub',
    description: 'Registrar jornadas, asistencia y cuadrillas del personal como base para la planilla.',
    status: 'operativo',
    route: '/personal',
    icon: 'badge',
    owner: 'Recursos humanos',
    nextStep: 'Validar en producción las tareas offline, las alertas SCTR/EPP y el flujo de aprobación.',
    features: [
      { label: 'Trabajadores, régimen, tarifas y SCTR', state: 'listo' },
      { label: 'Registro de tareas diario offline con aprobación', state: 'listo' },
      { label: 'Certificaciones y alertas de vencimiento', state: 'listo' },
      { label: 'Entregas de EPP y reposiciones', state: 'listo' },
      { label: 'Cálculo de planilla', state: 'pendiente' }
    ]
  },
  {
    group: MODULE_GROUPS[3],
    name: 'Seguridad y auditoría',
    description: 'Registrar quién creó, cambió o aprobó cada dato y proteger el acceso por fila.',
    status: 'parcial',
    icon: 'verified_user',
    owner: 'Administración / TI',
    nextStep: 'Aplicar los scripts pendientes y exponer la auditoría en el panel.',
    features: [
      { label: 'Validación de RUC y documentos', state: 'listo' },
      { label: 'RLS en proyectos', state: 'listo' },
      { label: 'RLS en cotizaciones y contratos', state: 'parcial' },
      { label: 'Registro de inicios de sesión', state: 'parcial' },
      { label: 'Visor de auditoría en el panel', state: 'pendiente' }
    ]
  },

  {
    group: MODULE_GROUPS[4],
    name: 'App de clientes',
    commercial: 'AIC BIM Client',
    description: 'Canal externo para que el cliente consulte su proyecto y reciba solo lo publicado por Gerencia.',
    status: 'planificado',
    icon: 'phone_android',
    owner: 'Producto / TI',
    nextStep: 'Pausada hasta la Fase 5. Al retomarla, leerá únicamente la copia congelada aprobada por Gerencia.',
    features: [
      { label: 'Registro y recuperación de acceso', state: 'pendiente' },
      { label: 'Solicitud de cotizaciones', state: 'parcial' },
      { label: 'Avance y documentos publicados', state: 'pendiente' },
      { label: 'Notificaciones al cliente', state: 'pendiente' },
      { label: 'Lectura de snapshots PUBLICADOS', state: 'pendiente' }
    ]
  }
];
