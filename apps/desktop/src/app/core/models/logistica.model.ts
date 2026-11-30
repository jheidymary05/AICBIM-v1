export type LogRequerimientoEstado = 'BORRADOR' | 'EN_REVISION' | 'APROBADO' | 'ATENDIDO' | 'ANULADO';
export type LogRequerimientoPrioridad = 'BAJA' | 'MEDIA' | 'ALTA' | 'URGENTE';
export type LogCotizacionEstado = 'RECIBIDA' | 'SELECCIONADA' | 'DESCARTADA';
export type LogOrdenCompraEstado = 'EMITIDA' | 'RECIBIDA_PARCIAL' | 'RECIBIDA' | 'ANULADA';
export type LogOrdenCompraTipo = 'COMPRA' | 'SERVICIO';
export type LogAlmacenTipo = 'CENTRAL' | 'OBRA';
export type LogMovimientoTipo = 'INGRESO' | 'SALIDA' | 'TRANSFERENCIA' | 'AJUSTE' | 'DEVOLUCION';
export type LogHerramientaEstado = 'DISPONIBLE' | 'PRESTADA' | 'MANTENIMIENTO' | 'BAJA';
export type LogEntregaEstado = 'PRESTADA' | 'DEVUELTA' | 'PERDIDA';
export type LogTareoEstado = 'BORRADOR' | 'EN_REVISION' | 'APROBADO' | 'ANULADO';
export type LogTrabajadorTipo = 'PLANILLA' | 'RECIBO_HONORARIOS' | 'CONSTRUCCION_CIVIL';
export type LogTrabajadorCategoria =
  | 'OPERARIO' | 'OFICIAL' | 'PEON' | 'OPERADOR_MAQUINARIA'
  | 'CHOFER' | 'INGENIERO' | 'TECNICO' | 'ADMINISTRATIVO' | 'OTRO';
export type LogCertificacionTipo =
  | 'TRABAJO_ALTURA' | 'OPERADOR_CERTIFICADO' | 'SOLDADOR'
  | 'PRIMEROS_AUXILIOS' | 'OTRO';
export type LogAlertaNivel = 'VENCIDO' | 'CRITICO' | 'ALTO' | 'MEDIO' | 'VIGENTE';

export interface ObraRefLog {
  id: number;
  title: string;
  project_code?: string | null;
}

export interface InsumoRefLog {
  id: string;
  codigo: string;
  nombre: string;
  tipo?: string | null;
  unidad: string;
  costo_base: number;
  stock_minimo?: number;
  punto_pedido?: number;
  activo?: boolean;
}

export interface PartidaRefLog {
  id: string;
  codigo: string;
  descripcion: string;
  unidad?: string | null;
  precio_unitario?: number | null;
}

export interface ProveedorLog {
  id: string;
  ruc?: string | null;
  razon_social: string;
  nombre_comercial?: string | null;
  tipo?: string | null;
  contacto?: string | null;
  telefono?: string | null;
  email?: string | null;
  direccion?: string | null;
  activo: boolean;
  rubro?: string | null;
  es_buen_contribuyente: boolean;
  es_agente_retencion: boolean;
  calificacion_puntualidad: number;
  calificacion_calidad: number;
  observacion?: string | null;
}

export interface ProveedorDraftLog {
  ruc: string;
  razon_social: string;
  nombre_comercial: string;
  tipo: string;
  contacto: string;
  telefono: string;
  email: string;
  direccion: string;
  rubro: string;
  es_buen_contribuyente: boolean;
  es_agente_retencion: boolean;
  observacion: string;
}

export interface ProveedorContacto {
  id: string;
  proveedor_id: string;
  nombre: string;
  cargo?: string | null;
  telefono?: string | null;
  email?: string | null;
  principal: boolean;
  observacion?: string | null;
}

export interface ProveedorCuenta {
  id: string;
  proveedor_id: string;
  banco: string;
  moneda: string;
  numero_cuenta: string;
  cci?: string | null;
  principal: boolean;
  observacion?: string | null;
}

export interface RequerimientoItem {
  id: string;
  requerimiento_id: string;
  insumo_id?: string | null;
  partida_id?: string | null;
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_estimado: number;
  fecha_requerida?: string | null;
  centro_costo_id?: number | null;
  orden: number;
  insumo?: Pick<InsumoRefLog, 'id' | 'codigo' | 'nombre' | 'unidad'> | null;
  partida?: Pick<PartidaRefLog, 'id' | 'codigo' | 'descripcion' | 'unidad'> | null;
}

export interface RequerimientoItemDraft {
  insumo_id: string;
  partida_id: string;
  descripcion: string;
  unidad: string;
  cantidad: number | null;
  precio_estimado: number | null;
  fecha_requerida: string;
}

export interface RequerimientoResumen {
  id: string;
  codigo?: string | null;
  obra_id: number;
  obra: string;
  project_code?: string | null;
  descripcion: string;
  fecha_requerida?: string | null;
  prioridad: LogRequerimientoPrioridad;
  estado: LogRequerimientoEstado;
  aprobacion_id?: string | null;
  solicitado_por?: string | null;
  solicitante?: string | null;
  created_at?: string;
  centro_costo_id?: number | null;
  items: number;
  monto_estimado: number;
  cotizaciones: number;
  ordenes: number;
}

export interface RequerimientoDraftLog {
  obra_id: number;
  descripcion: string;
  justificacion: string;
  fecha_requerida: string;
  prioridad: LogRequerimientoPrioridad;
  items: RequerimientoItemDraft[];
}

export interface CotizacionResumen {
  id: string;
  numero?: string | null;
  requerimiento_id: string;
  requerimiento_codigo?: string | null;
  proveedor_id: string;
  proveedor: string;
  fecha: string;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  plazo_dias: number;
  validez_dias: number;
  estado: LogCotizacionEstado;
  observacion?: string | null;
  archivo_path?: string | null;
  centro_costo_id?: number | null;
  ranking: number;
}

export interface CotizacionItem {
  id: string;
  cotizacion_id: string;
  requerimiento_item_id?: string | null;
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_unitario: number;
  subtotal: number;
  orden: number;
}

export interface CotizacionItemDraft {
  requerimiento_item_id: string;
  descripcion: string;
  unidad: string;
  cantidad: number | null;
  precio_unitario: number | null;
  orden: number;
}

export interface CotizacionDraft {
  requerimiento_id: string;
  proveedor_id: string;
  fecha: string;
  moneda: string;
  plazo_dias: number | null;
  validez_dias: number | null;
  observacion: string;
  items: CotizacionItemDraft[];
}

export interface OrdenCompraResumen {
  id: string;
  numero?: string | null;
  tipo: LogOrdenCompraTipo;
  requerimiento_id?: string | null;
  requerimiento_codigo?: string | null;
  proveedor_id: string;
  proveedor: string;
  fecha_emision: string;
  fecha_entrega?: string | null;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  estado: LogOrdenCompraEstado;
  aprobacion_id?: string | null;
  aprobacion_estado?: string | null;
  centro_costo_id?: number | null;
  obra?: string | null;
  items: number;
  recibido: number;
}

export interface OrdenCompraItem {
  id: string;
  orden_id: string;
  requerimiento_item_id?: string | null;
  insumo_id?: string | null;
  partida_id?: string | null;
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_unitario: number;
  cantidad_recibida: number;
  subtotal: number;
  centro_costo_id?: number | null;
  orden: number;
}

export interface Almacen {
  id: string;
  codigo: string;
  nombre: string;
  tipo: LogAlmacenTipo;
  obra_id?: number | null;
  centro_costo_id?: number | null;
  direccion?: string | null;
  responsable_id?: string | null;
  activo: boolean;
}

export interface StockAlmacen {
  id: string;
  almacen_id: string;
  almacen_codigo: string;
  almacen: string;
  almacen_tipo: LogAlmacenTipo;
  obra_id?: number | null;
  obra?: string | null;
  insumo_id: string;
  insumo_codigo: string;
  insumo: string;
  unidad: string;
  stock_minimo: number;
  punto_pedido: number;
  cantidad: number;
  costo_promedio: number;
  valor_total: number;
  alerta_stock: boolean;
}

export interface KardexMovimiento {
  id: string;
  movimiento_id: string;
  almacen_id: string;
  almacen_codigo: string;
  almacen: string;
  insumo_id: string;
  insumo_codigo: string;
  insumo: string;
  fecha: string;
  tipo: LogMovimientoTipo;
  cantidad: number;
  costo_unitario: number;
  costo_total: number;
  saldo_cantidad: number;
  saldo_costo_promedio: number;
  saldo_valor: number;
  centro_costo_id?: number | null;
  guia?: string | null;
  observacion?: string | null;
}

export interface MovimientoAlmacen {
  id: string;
  tipo: LogMovimientoTipo;
  fecha: string;
  almacen_origen_id?: string | null;
  almacen_destino_id?: string | null;
  insumo_id: string;
  cantidad: number;
  costo_unitario: number;
  costo_total: number;
  centro_costo_id?: number | null;
  obra_id?: number | null;
  partida_id?: string | null;
  orden_trabajo_id?: string | null;
  orden_compra_id?: string | null;
  requerimiento_id?: string | null;
  guia?: string | null;
  observacion?: string | null;
  created_at?: string;
}

export interface MovimientoDraft {
  tipo: LogMovimientoTipo;
  almacen_origen_id: string;
  almacen_destino_id: string;
  insumo_id: string;
  cantidad: number | null;
  costo_unitario: number | null;
  fecha: string;
  partida_id: string;
  obra_id: string;
  orden_trabajo_id: string;
  guia: string;
  observacion: string;
}

export interface StockMinimo {
  insumo_id: string;
  codigo: string;
  nombre: string;
  unidad: string;
  stock_minimo: number;
  punto_pedido: number;
  stock_total: number;
  valor_total: number;
  nivel: 'CRITICO' | 'REPONER' | 'OK';
}

export interface Herramienta {
  id: string;
  codigo: string;
  nombre: string;
  insumo_id?: string | null;
  marca?: string | null;
  modelo?: string | null;
  serie?: string | null;
  costo: number;
  estado: LogHerramientaEstado;
  activo: boolean;
  observacion?: string | null;
}

export interface HerramientaDraft {
  codigo: string;
  nombre: string;
  insumo_id: string;
  marca: string;
  modelo: string;
  serie: string;
  costo: number | null;
  observacion: string;
}

export interface HerramientaEntrega {
  id: string;
  herramienta_id: string;
  codigo: string;
  herramienta: string;
  trabajador_id: string;
  trabajador: string;
  obra_id: number;
  obra: string;
  fecha_entrega: string;
  fecha_devolucion?: string | null;
  estado: LogEntregaEstado;
  cargo_path?: string | null;
  observacion?: string | null;
  centro_costo_id?: number | null;
}

export interface HerramientaEntregaDraft {
  herramienta_id: string;
  trabajador_id: string;
  obra_id: number | null;
  fecha_entrega: string;
  observacion: string;
}

export interface TrabajadorLog {
  id: string;
  documento?: string | null;
  nombre: string;
  cargo?: string | null;
  costo_hora: number;
  estado: 'ACTIVO' | 'INACTIVO';
  activo: boolean;
  tipo: LogTrabajadorTipo;
  categoria?: LogTrabajadorCategoria | null;
  tarifa_diaria: number;
  tarifa_horaria: number;
  sctr_vencimiento?: string | null;
  es_operador?: boolean;
  licencia_conducir?: string | null;
  licencia_categoria?: string | null;
  licencia_vigente_hasta?: string | null;
}

export interface TrabajadorDraftLog {
  documento: string;
  nombre: string;
  cargo: string;
  tipo: LogTrabajadorTipo;
  categoria: string;
  tarifa_diaria: number | null;
  tarifa_horaria: number | null;
  sctr_vencimiento: string;
  estado: 'ACTIVO' | 'INACTIVO';
  activo: boolean;
}

export interface Certificacion {
  id: string;
  trabajador_id: string;
  tipo: LogCertificacionTipo;
  nombre: string;
  entidad_emisora?: string | null;
  fecha_emision?: string | null;
  fecha_vencimiento?: string | null;
  archivo_path?: string | null;
  observacion?: string | null;
}

export interface CertificacionDraft {
  trabajador_id: string;
  tipo: LogCertificacionTipo;
  nombre: string;
  entidad_emisora: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  observacion: string;
}

export interface PersonalAlerta {
  trabajador_id: string;
  trabajador: string;
  documento?: string | null;
  tipo: 'SCTR' | 'LICENCIA' | 'CERTIFICACION';
  detalle: string;
  fecha_vencimiento: string;
  dias_restantes: number;
  nivel_alerta: LogAlertaNivel;
}

export interface TareoResumen {
  id: string;
  numero?: number | null;
  obra_id: number;
  obra: string;
  fecha: string;
  estado: LogTareoEstado;
  aprobacion_id?: string | null;
  aprobado_en?: string | null;
  costo_total: number;
  centro_costo_id?: number | null;
  trabajadores: number;
  horas_normales: number;
  horas_extra: number;
}

export interface TareoDetalle {
  id: string;
  tareo_id: string;
  trabajador_id: string;
  partida_id?: string | null;
  horas_normales: number;
  horas_extra: number;
  costo_hora: number;
  costo_total: number;
  centro_costo_id?: number | null;
  observacion?: string | null;
  trabajador?: Pick<TrabajadorLog, 'id' | 'nombre'> | null;
  partida?: Pick<PartidaRefLog, 'id' | 'codigo' | 'descripcion'> | null;
}

export interface TareoDetalleDraft {
  trabajador_id: string;
  partida_id: string;
  horas_normales: number | null;
  horas_extra: number | null;
  costo_hora: number | null;
  observacion: string;
}

export interface TareoDraft {
  obra_id: number | null;
  fecha: string;
  observacion: string;
  detalles: TareoDetalleDraft[];
}

export interface EppEntrega {
  id: string;
  obra_id: number;
  obra: string;
  trabajador_id?: string | null;
  trabajador?: string | null;
  fecha: string;
  epp: string;
  cantidad: number;
  talla?: string | null;
  observacion?: string | null;
  firma_path?: string | null;
  fecha_reposicion?: string | null;
  insumo_id?: string | null;
  costo: number;
  centro_costo_id?: number | null;
}

export interface EppDraft {
  obra_id: number | null;
  trabajador_id: string;
  fecha: string;
  epp: string;
  cantidad: number | null;
  talla: string;
  observacion: string;
  fecha_reposicion: string;
  insumo_id: string;
  costo: number | null;
}

export interface EppAlerta {
  id: string;
  obra_id: number;
  obra: string;
  trabajador_id?: string | null;
  trabajador?: string | null;
  epp: string;
  fecha: string;
  fecha_reposicion: string;
  dias_restantes: number;
  nivel_alerta: LogAlertaNivel;
}
