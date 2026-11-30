export type ComprobanteTipo = 'FACTURA' | 'BOLETA' | 'NOTA_CREDITO' | 'NOTA_DEBITO';
export type ComprobanteOrigen = 'VALORIZACION' | 'ALQUILER' | 'HITO' | 'VENTA_DIRECTA';
export type ComprobanteEstado =
  | 'PENDIENTE_EMISION'
  | 'EMITIDA'
  | 'OBSERVADA'
  | 'RECHAZADA'
  | 'ANULADA';
export type CobranzaEstado = 'POR_EMITIR' | 'PENDIENTE' | 'VENCIDA' | 'COBRADA' | 'ANULADA';
export type PagoEstado = 'PENDIENTE' | 'VENCIDA' | 'PAGADA' | 'ANULADA';
export type MedioPago = 'EFECTIVO' | 'TRANSFERENCIA' | 'DEPOSITO' | 'CHEQUE' | 'DETRACCION' | 'OTRO';
export type CajaChicaEstado = 'ACTIVA' | 'SUSPENDIDA' | 'CERRADA';
export type CajaMovimientoEstado = 'BORRADOR' | 'EN_REVISION' | 'APROBADO' | 'OBSERVADO' | 'ANULADO';
export type CajaMovimientoTipo = 'GASTO' | 'REPOSICION';
export type RendicionEstado = 'BORRADOR' | 'EN_REVISION' | 'APROBADA' | 'OBSERVADA' | 'ANULADA';
export type CajaCategoria = 'MATERIALES' | 'MANO_OBRA' | 'MAQUINARIA' | 'SUBCONTRATOS' | 'GASTOS_GENERALES' | 'OTROS';

export interface ConfiguracionFacturacion {
  id: number;
  proveedor: string;
  ambiente: 'beta' | 'produccion';
  endpoint: string | null;
  activo: boolean;
  credenciales_ref: string | null;
  retencion_tasa: number;
  leyenda_detraccion: string;
  serie_factura: string;
  serie_boleta: string;
  serie_nota_credito: string;
  serie_nota_debito: string;
}

export interface DetraccionTipo {
  id: string;
  codigo: string;
  descripcion: string;
  porcentaje: number;
  monto_minimo: number;
  activo: boolean;
}

export interface ComprobanteItemDraft {
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_unitario: number;
  partida_id?: string | null;
}

export interface ComprobanteItem extends ComprobanteItemDraft {
  id: string;
  comprobante_id: string;
  orden: number;
  subtotal: number;
}

export interface ComprobanteDraft {
  tipo: ComprobanteTipo;
  origen: ComprobanteOrigen;
  origen_id?: string | null;
  cliente_id: string;
  obra_id?: number | null;
  valorizacion_id?: number | null;
  valorizacion_alquiler_id?: number | null;
  nota_referencia_id?: string | null;
  serie: string;
  fecha_emision: string;
  fecha_vencimiento?: string | null;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion_codigo?: string | null;
  detraccion_pct: number;
  detraccion_monto: number;
  retencion_pct: number;
  retencion_monto: number;
  neto_pagar: number;
  observacion?: string | null;
  items: ComprobanteItemDraft[];
}

export interface Comprobante {
  id: string;
  tipo: ComprobanteTipo;
  origen: ComprobanteOrigen;
  origen_id: string | null;
  cliente_id: string;
  obra_id: number | null;
  valorizacion_id: number | null;
  valorizacion_alquiler_id: number | null;
  nota_referencia_id: string | null;
  serie: string;
  numero: string | null;
  correlativo: number | null;
  fecha_emision: string;
  fecha_vencimiento: string | null;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion_codigo: string | null;
  detraccion_pct: number;
  detraccion_monto: number;
  retencion_pct: number;
  retencion_monto: number;
  neto_pagar: number;
  estado: ComprobanteEstado;
  proveedor_fe: string | null;
  xml_path: string | null;
  cdr_path: string | null;
  pdf_path: string | null;
  hash_cpe: string | null;
  emitido_en: string | null;
  motivo_anulacion: string | null;
  anulado_en: string | null;
  observacion: string | null;
  created_at: string;
  items?: ComprobanteItem[];
  cliente?: { id: string; full_name: string; company_name: string | null } | null;
  obra?: { id: number; title: string; project_code: string | null } | null;
}

export interface CuentaPorCobrar {
  id: string;
  serie: string;
  numero: string | null;
  tipo: ComprobanteTipo;
  origen: ComprobanteOrigen;
  fecha_emision: string;
  fecha_vencimiento: string | null;
  cliente_id: string;
  cliente: string;
  obra_id: number | null;
  obra: string | null;
  moneda: string;
  total: number;
  detraccion_monto: number;
  retencion_monto: number;
  neto_pagar: number;
  cobrado: number;
  saldo: number;
  dias_vencido: number;
  estado_cobranza: CobranzaEstado;
  estado: ComprobanteEstado;
}

export interface CobroDraft {
  comprobante_id: string;
  fecha: string;
  monto: number;
  medio_pago: MedioPago;
  referencia?: string | null;
  cuenta_bancaria?: string | null;
  observacion?: string | null;
}

export interface Cobro extends CobroDraft {
  id: string;
  created_at: string;
}

export interface ConstanciaDetraccion {
  id: string;
  comprobante_id: string;
  numero: string;
  fecha: string;
  monto: number;
  cuenta_bn: string | null;
  archivo_path: string | null;
  estado: 'REGISTRADA' | 'VALIDADA' | 'ANULADA';
  observacion: string | null;
}

export interface CuentaPorPagar {
  id: string;
  proveedor_id: string;
  proveedor: string;
  obra_id: number | null;
  obra: string | null;
  origen: string;
  origen_id: string;
  numero_factura: string | null;
  fecha_emision: string;
  fecha_vencimiento: string | null;
  fecha_programada_pago: string | null;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion: number;
  neto_pagar: number;
  pagado: number;
  saldo: number;
  dias_vencido: number;
  estado_pago: PagoEstado;
  estado: 'PENDIENTE' | 'PARCIAL' | 'PAGADA' | 'ANULADA';
}

export interface PagoCuentaDraft {
  cuenta_por_pagar_id: string;
  fecha_programada?: string | null;
  fecha_pago?: string | null;
  monto: number;
  medio_pago: MedioPago;
  referencia?: string | null;
  observacion?: string | null;
}

export interface PagoCuenta extends PagoCuentaDraft {
  id: string;
  estado: 'PROGRAMADO' | 'PAGADO' | 'ANULADO';
  created_at: string;
}

export interface CajaChica {
  id: string;
  obra_id: number;
  obra: string;
  responsable_id: string | null;
  responsable: string | null;
  fondo_asignado: number;
  moneda: string;
  estado: CajaChicaEstado;
  gastos_aprobados: number;
  reposiciones: number;
  saldo: number;
  pendientes: number;
  ultimo_movimiento: string | null;
}

export interface CajaChicaDraft {
  obra_id: number;
  responsable_id?: string | null;
  fondo_asignado: number;
  moneda: string;
  estado: CajaChicaEstado;
  observacion?: string | null;
}

export interface CajaChicaMovimiento {
  id: string;
  caja_id: string;
  fecha: string;
  tipo: CajaMovimientoTipo;
  categoria: CajaCategoria;
  descripcion: string;
  proveedor: string | null;
  numero_comprobante: string | null;
  monto: number;
  centro_costo_id: number | null;
  comprobante_path: string | null;
  estado: CajaMovimientoEstado;
  aprobado_por: string | null;
  aprobado_en: string | null;
  observacion: string | null;
  created_at: string;
}

export interface GastoCajaDraft {
  caja_id: string;
  fecha: string;
  categoria: CajaCategoria;
  descripcion: string;
  proveedor?: string | null;
  numero_comprobante?: string | null;
  monto: number;
  centro_costo_id?: number | null;
  comprobante_path?: string | null;
  estado: CajaMovimientoEstado;
  observacion?: string | null;
}

export interface CajaChicaRendicion {
  id: string;
  caja_id: string;
  periodo_inicio: string;
  periodo_fin: string;
  monto_gastos: number;
  monto_reposicion: number;
  estado: RendicionEstado;
  aprobado_por: string | null;
  aprobado_en: string | null;
  observacion: string | null;
  created_at: string;
}

export interface RendicionDraft {
  caja_id: string;
  periodo_inicio: string;
  periodo_fin: string;
  monto_reposicion?: number | null;
  observacion?: string | null;
}

export interface IgvMensual {
  periodo: string;
  ventas_base: number;
  igv_ventas: number;
  compras_base: number;
  igv_compras: number;
  igv_resultado: number;
}

export interface SencicoMensual {
  periodo: string;
  ingresos_construccion: number;
  tasa: number;
  sencico: number;
}

export interface RentabilidadObra {
  obra_id: number;
  project_code: string | null;
  title: string;
  status: string;
  estado: string | null;
  progress: number;
  facturado: number;
  valorizado: number;
  materiales: number;
  mano_obra: number;
  maquinaria: number;
  subcontratos: number;
  gastos_generales: number;
  total_costos: number;
  margen_real: number;
  margen_real_pct: number | null;
  presupuesto_subtotal: number | null;
  presupuesto_total: number | null;
  utilidad_presupuestada: number | null;
  margen_presupuestado_pct: number | null;
  desvio_margen_pct: number | null;
}

export interface DashboardFinanzas {
  aprobaciones_pendientes: number;
  obras_atrasadas: number;
  cobros_mes: number;
  pagos_mes: number;
  cxc_vencidas: number;
  equipos_disponibles: number;
  documentos_por_vencer: number;
  comprobantes_por_emitir: number;
  garantias_por_vencer: number;
}

export interface ClienteFinanzas {
  id: string;
  full_name: string;
  company_name: string | null;
  document_number: string | null;
  agente_retencion: boolean;
  retencion_pct: number;
}

export interface ObraFinanzas {
  id: number;
  title: string;
  project_code: string | null;
  client_id: string | null;
  contract_id?: string | null;
  monto_contrato?: number | null;
  linea_negocio?: string | null;
  service_line?: string | null;
  tipo?: string | null;
  progress?: number | null;
}

export interface AreaContratoFinanzas {
  contract_id: string;
  estimated_area: number | null;
  total: number | null;
  moneda: string | null;
}

export interface ValorizacionPendiente {
  id: number;
  numero: number;
  obra_id: number;
  periodo_inicio: string;
  periodo_fin: string;
  fecha: string;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  estado: string;
  facturada: boolean;
  obra?: { id: number; title: string; project_code: string | null; client_id: string | null } | null;
}

export interface HitoPendiente {
  id: string;
  contract_id: string;
  contract_number: string;
  cliente_id: string;
  cliente_nombre: string;
  descripcion: string;
  monto: number;
  fecha_vencimiento: string | null;
}

export interface AlquilerPendiente {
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
  estado: string;
}

export interface ProveedorFinanzas {
  id: string;
  razon_social: string;
  ruc: string | null;
}

export interface DashboardRol {
  rol: 'GER' | 'ING' | 'RES' | 'ADM' | 'OTRO';
  finanzas: DashboardFinanzas;
  indicadores: { label: string; value: string; detail: string; icon: string; tone?: string }[];
}
