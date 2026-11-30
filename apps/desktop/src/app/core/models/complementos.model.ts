export type NotificationEvent =
  | 'documento.enviado_revision'
  | 'documento.observado'
  | 'documento.aprobado'
  | 'documento.publicado'
  | 'portal.visto'
  | 'portal.conforme'
  | 'portal.observado'
  | 'equipo.documento_por_vencer'
  | 'mantenimiento.proximo'
  | 'factura.por_vencer'
  | 'factura.vencida'
  | 'stock.bajo_minimo'
  | 'personal.documento_por_vencer'
  | 'garantia.por_vencer'
  | 'licencia.obra_por_vencer'
  | 'sync.conflicto';

export interface NotificacionRow {
  id: string;
  usuario_id: string;
  tipo: string;
  evento: NotificationEvent | null;
  titulo: string;
  mensaje: string | null;
  entidad: string | null;
  entidad_id: string | null;
  leida: boolean;
  fecha: string;
  por_correo: boolean;
  correo_enviado_en: string | null;
}

export interface PreferenciaNotificacion {
  id?: string;
  usuario_id?: string;
  evento: NotificationEvent;
  en_app: boolean;
  por_correo: boolean;
}

export type LineaNegocioServicio = 'BIM' | 'OBRA' | 'ALQUILER';
export type UnidadServicio = 'glb' | 'm2' | 'hora' | 'dia' | 'mes' | 'entregable';

export interface ServicioCatalogoRow {
  id: string;
  codigo: string;
  nombre: string;
  linea_negocio: LineaNegocioServicio;
  unidad: UnidadServicio;
  precio_referencial: number;
  tipo_detraccion_id: string | null;
  descripcion_para_cotizacion: string | null;
  activo: boolean;
  detraccion?: { codigo: string; descripcion: string; porcentaje: number } | null;
}

export interface ServicioCatalogoDraft {
  codigo: string;
  nombre: string;
  linea_negocio: LineaNegocioServicio;
  unidad: UnidadServicio;
  precio_referencial: number;
  tipo_detraccion_id: string | null;
  descripcion_para_cotizacion: string | null;
  activo: boolean;
}

export interface DetraccionRef {
  id: string;
  codigo: string;
  descripcion: string;
  porcentaje: number;
}

export interface ObraRefComplemento {
  id: number;
  title: string;
  project_code: string | null;
  client_id: string | null;
}

export interface ProveedorRefComplemento {
  id: string;
  razon_social: string;
  ruc: string | null;
}

export interface SubcontratoPartida {
  id: string;
  subcontrato_id: string;
  partida_id: string | null;
  descripcion: string;
  unidad: string | null;
  metrado: number;
  precio_unitario: number;
  monto: number;
  orden: number;
}

export interface SubcontratoValorizacionPartida {
  id: string;
  valorizacion_id: number;
  subcontrato_partida_id: string | null;
  descripcion: string;
  unidad: string | null;
  metrado_anterior: number;
  metrado_periodo: number;
  metrado_acumulado: number;
  precio_unitario: number;
  monto_periodo: number;
  orden: number;
}

export interface SubcontratoValorizacion {
  id: number;
  subcontrato_id: string;
  numero: number;
  periodo_inicio: string;
  periodo_fin: string;
  fecha: string;
  estado: string;
  moneda: string;
  subtotal: number;
  igv_pct: number;
  igv: number;
  total: number;
  retencion: number;
  amortizacion_adelanto: number;
  neto_pagar: number;
  aprobacion_id: string | null;
  aprobado_en: string | null;
  observacion: string | null;
  partidas?: SubcontratoValorizacionPartida[];
}

export interface Subcontrato {
  id: string;
  codigo: string;
  proveedor_id: string;
  obra_id: number;
  descripcion: string;
  monto_contrato: number;
  moneda: string;
  plazo_dias: number | null;
  fecha_inicio: string | null;
  fecha_fin: string | null;
  adelanto_monto: number;
  retencion_pct: number;
  estado: string;
  aprobacion_id: string | null;
  observacion: string | null;
  proveedor?: ProveedorRefComplemento | null;
  obra?: ObraRefComplemento | null;
  partidas?: SubcontratoPartida[];
  valorizaciones?: SubcontratoValorizacion[];
}

export interface SubcontratoDraft {
  codigo: string;
  proveedor_id: string;
  obra_id: number;
  descripcion: string;
  monto_contrato: number;
  moneda: string;
  plazo_dias: number | null;
  fecha_inicio: string | null;
  fecha_fin: string | null;
  adelanto_monto: number;
  retencion_pct: number;
  observacion: string | null;
}

export interface SubcontratoPartidaDraft {
  partida_id: string | null;
  descripcion: string;
  unidad: string | null;
  metrado: number;
  precio_unitario: number;
  orden: number;
}

export interface SubcontratoValorizacionDraft {
  periodo_inicio: string;
  periodo_fin: string;
  fecha: string;
  moneda: string;
  igv_pct: number;
  amortizacion_adelanto: number;
  observacion: string | null;
}

export type EstadoCartaFianza = 'VIGENTE' | 'RENOVADA' | 'DEVUELTA' | 'EJECUTADA';
export type TipoCartaFianza = 'FIEL_CUMPLIMIENTO' | 'ADELANTO' | 'GARANTIA' | 'OTRA';

export interface CartaFianza {
  id: string;
  tipo: TipoCartaFianza;
  banco_o_aseguradora: string;
  numero: string;
  monto: number;
  moneda: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  contrato_id: string | null;
  obra_id: number | null;
  estado: EstadoCartaFianza;
  storage_path: string | null;
  observacion: string | null;
  obra?: { id: number; title: string } | null;
  dias_restantes?: number;
  nivel_alerta?: string;
}

export interface CartaFianzaDraft {
  tipo: TipoCartaFianza;
  banco_o_aseguradora: string;
  numero: string;
  monto: number;
  moneda: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  contrato_id: string | null;
  obra_id: number | null;
  estado: EstadoCartaFianza;
  storage_path: string | null;
  observacion: string | null;
}

export interface CartaFianzaHistorial {
  id: string;
  carta_fianza_id: string;
  tipo_movimiento: string;
  fecha: string;
  monto_anterior: number | null;
  monto_nuevo: number | null;
  fecha_vencimiento_anterior: string | null;
  fecha_vencimiento_nueva: string | null;
  observacion: string | null;
}

export interface LicenciaObra {
  id: string;
  obra_id: number;
  tipo: string;
  entidad: string;
  numero: string | null;
  fecha_emision: string | null;
  fecha_vencimiento: string | null;
  estado: string;
  storage_path: string | null;
  observacion: string | null;
  dias_restantes?: number;
  nivel_alerta?: string;
}

export interface LicenciaObraDraft {
  obra_id: number;
  tipo: string;
  entidad: string;
  numero: string | null;
  fecha_emision: string | null;
  fecha_vencimiento: string | null;
  estado: string;
  storage_path: string | null;
  observacion: string | null;
}

export interface ActaObra {
  id: string;
  obra_id: number;
  tipo: 'ACTA_TERMINACION' | 'ACTA_RECEPCION';
  fecha: string;
  descripcion: string | null;
  storage_path: string | null;
  estado: string;
  aprobacion_id: string | null;
  observaciones?: ObservacionRecepcion[];
}

export interface ObservacionRecepcion {
  id: string;
  acta_id: string;
  descripcion: string;
  ubicacion: string | null;
  responsable_id: string | null;
  fecha_compromiso: string | null;
  levantada: boolean;
  levantada_en: string | null;
  evidencia_path: string | null;
}

export interface LiquidacionObra {
  id: string;
  obra_id: number;
  monto_contrato: number;
  monto_final: number;
  total_valorizado: number;
  adelantos_amortizados: number;
  penalidades: number;
  fondo_garantia: number;
  saldo_final: number;
  estado: string;
  aprobacion_id: string | null;
  snapshot_json: Record<string, unknown>;
  observacion: string | null;
}

export interface LiquidacionObraDraft {
  obra_id: number;
  monto_contrato: number;
  monto_final: number;
  total_valorizado: number;
  adelantos_amortizados: number;
  penalidades: number;
  fondo_garantia: number;
  observacion: string | null;
}

export interface CierreProyecto {
  id: string;
  project_id: number;
  tipo: 'OBRA' | 'PROYECTO';
  cerrado_en: string;
  rentabilidad_json: Record<string, unknown>;
  acta_path: string | null;
  observacion: string | null;
}
