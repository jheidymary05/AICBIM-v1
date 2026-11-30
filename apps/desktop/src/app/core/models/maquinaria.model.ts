export type EquipoEstado = 'DISPONIBLE' | 'ASIGNADO' | 'AVERIADO' | 'EN_MANTENIMIENTO' | 'FUERA_SERVICIO' | 'DE_BAJA';
export type EquipoPropiedad = 'PROPIO' | 'ALQUILADO_A_TERCERO' | 'ALQUILADO_DE_TERCERO';
export type TipoMedidor = 'HOROMETRO' | 'KILOMETRAJE' | 'DIAS';
export type AsignacionModalidad = 'INTERNA' | 'ALQUILER_TERCERO' | 'ALQUILER_RECIBIDO';
export type AsignacionEstado = 'ACTIVA' | 'FINALIZADA' | 'CANCELADA';
export type ParteMaquinariaEstado = 'BORRADOR' | 'EN_REVISION' | 'OBSERVADO' | 'APROBADO' | 'ANULADO';
export type DocumentoEquipoTipo =
  | 'SOAT' | 'REVISION_TECNICA' | 'TARJETA_PROPIEDAD' | 'CERTIFICADO'
  | 'SEGURO' | 'POLIZA' | 'PERMISO' | 'CONTRATO' | 'CALIBRACION'
  | 'CERTIFICADO_OPERATIVIDAD' | 'OTRO';
export type MantenimientoTipo = 'PREVENTIVO' | 'CORRECTIVO' | 'INSPECCION';
export type OrdenEstado = 'ABIERTA' | 'EN_PROCESO' | 'CERRADA' | 'ANULADA';
export type PlanIntervalo = 'HORAS' | 'KILOMETROS' | 'DIAS';

export interface Proveedor {
  id: string;
  ruc?: string | null;
  razon_social: string;
  nombre_comercial?: string | null;
  tipo?: string | null;
  contacto?: string | null;
  telefono?: string | null;
  email?: string | null;
  activo?: boolean;
}

export interface Operador {
  id: string;
  nombre: string;
  documento?: string | null;
  cargo?: string | null;
  es_operador?: boolean;
  licencia_conducir?: string | null;
  licencia_categoria?: string | null;
  licencia_vigente_hasta?: string | null;
  activo?: boolean;
}

export interface ObraRef {
  id: number;
  title: string;
  project_code?: string | null;
}

export interface ClienteRef {
  id: string;
  full_name: string;
  company_name?: string | null;
}

export interface Equipo {
  id: string;
  codigo: string;
  codigo_interno: string | null;
  nombre: string;
  tipo: string | null;
  clase: string | null;
  marca: string | null;
  modelo: string | null;
  anio: number | null;
  serie_chasis: string | null;
  placa: string | null;
  foto_paths: string[];
  propiedad: EquipoPropiedad;
  proveedor_id: string | null;
  valor_adquisicion: number;
  vida_util: number | null;
  tipo_medidor: TipoMedidor;
  lectura_actual: number;
  ubicacion_actual: string | null;
  obra_actual_id: number | null;
  tarifa_interna_hora: number;
  tarifa_comercial_hora: number;
  tarifa_comercial_dia: number;
  costo_operador_hora: number;
  costo_combustible_hora: number;
  costo_mantenimiento_hora: number;
  costo_depreciacion_hora: number;
  costo_hora: number;
  estado: EquipoEstado;
  activo: boolean;
  created_at?: string;
  updated_at?: string;
}

export interface FlotaResumen extends Equipo {
  obra_actual?: string | null;
  cliente_actual?: string | null;
  documentos_vencidos: number;
  ordenes_abiertas: number;
  horas_mes: number;
  galones_mes: number;
  costo_mes: number;
  ingreso_mes: number;
  proximo_mantenimiento: number | null;
}

export interface EquipoDraft {
  codigo: string;
  codigo_interno: string;
  nombre: string;
  tipo: string;
  clase: string;
  marca: string;
  modelo: string;
  anio: number | null;
  serie_chasis: string;
  placa: string;
  propiedad: EquipoPropiedad;
  proveedor_id: string;
  valor_adquisicion: number;
  vida_util: number | null;
  tipo_medidor: TipoMedidor;
  lectura_actual: number;
  tarifa_interna_hora: number;
  tarifa_comercial_hora: number;
  tarifa_comercial_dia: number;
  costo_operador_hora: number;
  costo_combustible_hora: number;
  costo_mantenimiento_hora: number;
  costo_depreciacion_hora: number;
  estado: EquipoEstado;
  activo: boolean;
}

export interface EquipoDocumento {
  id: string;
  equipo_id: string;
  tipo: DocumentoEquipoTipo;
  nombre: string;
  numero_documento: string | null;
  entidad_emisora: string | null;
  fecha_emision: string | null;
  fecha_vencimiento: string | null;
  storage_path: string | null;
  obligatorio: boolean;
  observacion: string | null;
  created_at?: string;
}

export interface DocumentoDraft {
  tipo: DocumentoEquipoTipo;
  nombre: string;
  numero_documento: string;
  entidad_emisora: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  obligatorio: boolean;
  observacion: string;
}

export interface DocumentoAlerta {
  id: string;
  equipo_id: string;
  codigo_interno: string | null;
  equipo: string;
  tipo: DocumentoEquipoTipo;
  documento: string;
  fecha_vencimiento: string;
  dias_restantes: number;
  nivel_alerta: 'VENCIDO' | 'CRITICO' | 'ALTO' | 'MEDIO' | 'VIGENTE';
  obligatorio: boolean;
  storage_path: string | null;
}

export interface AsignacionEquipo {
  id: string;
  equipo_id: string;
  obra_id: number | null;
  cliente_id: string | null;
  proveedor_id: string | null;
  operador_id: string | null;
  modalidad: AsignacionModalidad;
  fecha_inicio: string;
  fecha_fin_prevista: string;
  fecha_fin_real: string | null;
  tarifa_unidad: number;
  con_operador: boolean;
  con_combustible: boolean;
  estado: AsignacionEstado;
  forzado_por_gerencia: boolean;
  motivo_forzado: string | null;
  observacion: string | null;
  obra?: ObraRef | null;
  cliente?: ClienteRef | null;
  proveedor?: Proveedor | null;
  operador?: Operador | null;
}

export interface AsignacionDraft {
  modalidad: AsignacionModalidad;
  obra_id: string;
  cliente_id: string;
  proveedor_id: string;
  operador_id: string;
  fecha_inicio: string;
  fecha_fin_prevista: string;
  tarifa_unidad: number;
  con_operador: boolean;
  con_combustible: boolean;
  forzado_por_gerencia: boolean;
  motivo_forzado: string;
  observacion: string;
}

export interface ParteMaquinaria {
  id: string;
  numero: number | null;
  equipo_id: string;
  operador_id: string | null;
  obra_id: number | null;
  asignacion_id: string | null;
  partida_id: string | null;
  frente_trabajo: string | null;
  fecha: string;
  horometro_inicial: number;
  horometro_final: number;
  horas_trabajadas: number;
  horas_espera: number;
  horas_paradas_falla: number;
  combustible_galones: number;
  actividades: string | null;
  firma_operador_path: string | null;
  firma_residente_path: string | null;
  foto_horometro_path: string | null;
  estado: ParteMaquinariaEstado;
  aprobacion_id: string | null;
  aprobado_por: string | null;
  aprobado_en: string | null;
  alerta_horometro: boolean;
  alerta_detalle: string | null;
  modalidad: AsignacionModalidad;
  cliente_id: string | null;
  proveedor_id: string | null;
  tarifa_aplicada: number;
  tarifa_facturable: number;
  es_facturable: boolean;
  costo_hora: number;
  costo_total: number;
  monto_facturable: number;
  obra?: ObraRef | null;
  cliente?: ClienteRef | null;
  operador?: Operador | null;
  created_at?: string;
}

export interface ParteMaquinariaDraft {
  fecha: string;
  asignacion_id: string;
  operador_id: string;
  obra_id: string;
  partida_id: string;
  frente_trabajo: string;
  horometro_inicial: number | null;
  horometro_final: number | null;
  horas_trabajadas: number;
  horas_espera: number;
  horas_paradas_falla: number;
  combustible_galones: number;
  actividades: string;
  firma_operador_path: string;
  firma_residente_path: string;
  foto_horometro_path: string;
}

export interface CombustibleMovimiento {
  id: string;
  equipo_id: string;
  obra_id: number | null;
  parte_id: string | null;
  proveedor_id: string | null;
  tipo: 'DESPACHO' | 'INGRESO' | 'AJUSTE';
  fecha: string;
  galones: number;
  precio_unitario: number;
  monto: number;
  lectura_medidor: number | null;
  observacion: string | null;
}

export interface CombustibleDraft {
  tipo: 'DESPACHO' | 'INGRESO' | 'AJUSTE';
  fecha: string;
  galones: number | null;
  precio_unitario: number | null;
  lectura_medidor: number | null;
  proveedor_id: string;
  obra_id: string;
  observacion: string;
}

export interface CombustibleRendimiento {
  equipo_id: string;
  codigo_interno: string | null;
  equipo: string;
  horas_30d: number;
  galones_30d: number;
  galones_hora_30d: number | null;
  galones_hora_hist: number | null;
  desviacion_pct: number;
  alerta: boolean;
}

export interface PlanMantenimiento {
  id: string;
  equipo_id: string;
  nombre: string;
  tipo_intervalo: PlanIntervalo;
  intervalo_valor: number;
  alerta_antes: number;
  ultimo_servicio_lectura: number | null;
  ultimo_servicio_fecha: string | null;
  proximo_servicio_lectura: number | null;
  proximo_servicio_fecha: string | null;
  activo: boolean;
  observacion: string | null;
}

export interface PlanDraft {
  nombre: string;
  tipo_intervalo: PlanIntervalo;
  intervalo_valor: number | null;
  alerta_antes: number | null;
  observacion: string;
}

export interface MantenimientoAlerta {
  id: string;
  equipo_id: string;
  codigo_interno: string | null;
  equipo: string;
  plan: string;
  tipo_intervalo: PlanIntervalo;
  intervalo_valor: number;
  alerta_antes: number;
  ultimo_servicio_lectura: number | null;
  ultimo_servicio_fecha: string | null;
  proximo_servicio_lectura: number | null;
  proximo_servicio_fecha: string | null;
  faltan: number | null;
  alerta: boolean;
}

export interface OrdenTrabajo {
  id: string;
  codigo: string;
  equipo_id: string;
  plan_id: string | null;
  obra_id: number | null;
  proveedor_id: string | null;
  responsable_id: string | null;
  tipo: MantenimientoTipo;
  estado: OrdenEstado;
  fecha_apertura: string;
  fecha_cierre: string | null;
  descripcion: string;
  reporte_falla: string | null;
  costo_repuestos: number;
  costo_mano_obra: number;
  costo_total: number;
  dias_fuera_servicio: number | null;
  observacion: string | null;
  repuestos?: OrdenRepuesto[];
  mano_obra?: OrdenManoObra[];
}

export interface OrdenRepuesto {
  id: string;
  orden_id: string;
  descripcion: string;
  cantidad: number;
  precio_unitario: number;
  costo: number;
}

export interface OrdenManoObra {
  id: string;
  orden_id: string;
  trabajador_id: string | null;
  descripcion: string;
  horas: number;
  costo_hora: number;
  costo: number;
}

export interface OrdenDraft {
  tipo: MantenimientoTipo;
  plan_id: string;
  obra_id: string;
  proveedor_id: string;
  responsable_id: string;
  fecha_apertura: string;
  descripcion: string;
  reporte_falla: string;
  observacion: string;
}

export interface CostoObra {
  id: string;
  obra_id: number | null;
  equipo_id: string | null;
  origen: string;
  origen_id: string;
  fecha: string;
  categoria: string;
  descripcion: string | null;
  monto: number;
}

export interface CalendarioEquipo {
  id: string;
  equipo_id: string;
  codigo_interno: string | null;
  equipo: string;
  tipo: string | null;
  fecha_inicio: string;
  fecha_fin: string;
  modalidad: AsignacionModalidad;
  estado: AsignacionEstado;
  obra_id: number | null;
  obra: string | null;
  cliente_id: string | null;
  cliente: string | null;
  proveedor_id: string | null;
  proveedor: string | null;
  operador_id: string | null;
  operador: string | null;
}

export interface AlquilerFacturable {
  cliente_id: string;
  cliente: string;
  equipo_id: string;
  codigo_interno: string | null;
  equipo: string;
  periodo: string;
  horas: number;
  importe: number;
}

export interface ValorizacionAlquiler {
  id: number;
  numero: string;
  cliente_id: string;
  periodo_inicio: string;
  periodo_fin: string;
  fecha_emision: string;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion_pct: number;
  detraccion_monto: number;
  neto_pagar: number;
  estado: 'BORRADOR' | 'APROBADA' | 'FACTURADA' | 'ANULADA';
  factura_id: string | null;
  cliente?: ClienteRef | null;
}

export interface FacturaAlquiler {
  id: string;
  valorizacion_id: number;
  cliente_id: string;
  serie: string;
  numero: string;
  fecha_emision: string;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion_pct: number;
  detraccion_monto: number;
  neto_pagar: number;
  estado: 'EMITIDA' | 'ANULADA';
  cliente?: ClienteRef | null;
}
