import { ClientSummary } from './client.model';

export type QuotationStatus = 'en_revision' | 'pendiente_contrato' | 'aprobada' | 'rechazada';
export type QuotationTipo = 'BIM' | 'OBRA' | 'ALQUILER' | 'MIXTO';
export type QuotationEstadoComercial =
  | 'EN_REVISION'
  | 'ENVIADA'
  | 'OBSERVADA_POR_CLIENTE'
  | 'ACEPTADA'
  | 'RECHAZADA'
  | 'VENCIDA'
  | 'ACEPTADA_CLIENTE'
  | 'RECHAZADA_CLIENTE';
/** Columna legada que se conserva mientras Angular termina la migración. */
export type ServiceLine = 'consultoria' | 'obra' | 'alquiler' | 'mixto';

/** Contrato generado cuando la cotización se aprueba. */
export interface QuotationContract {
  contract_number: string;
  status: 'activo' | 'finalizado' | 'suspendido';
  signed_date: string | null;
  total_amount: number | null;
}

export interface Quotation {
  id: string;
  client_id: string;
  /** Fuente de verdad de la línea de negocio. */
  tipo?: QuotationTipo | null;
  /** Columna legada que se conserva mientras Angular termina la migración. */
  service_line: ServiceLine;
  title: string;
  description: string | null;
  discipline: string | null;
  estimated_area: number | null;
  status: QuotationStatus;
  estado_comercial?: QuotationEstadoComercial | null;
  fecha_vencimiento_comercial?: string | null;
  version_comercial?: number;
  publicada_en?: string | null;
  moneda?: string;
  subtotal?: number;
  igv?: number;
  total?: number;
  servicio_detraccion_id?: string | null;
  contract_id: string | null;
  rejection_reason: string | null;
  created_at: string;
  /** Viene del embed `client:clients(...)`. */
  client?: ClientSummary | null;
  /** Viene del embed `contract:contracts(...)` cuando ya fue aprobada. */
  contract?: QuotationContract | null;
  /** Snapshot del catálogo al momento de cotizar. */
  servicio_id?: string | null;
  servicio_codigo?: string | null;
  servicio_nombre?: string | null;
  servicio_unidad?: string | null;
  servicio_precio_referencial?: number | null;
}

/** Cliente mínimo para elegir al registrar una cotización desde el panel. */
export type QuotationClient = ClientSummary & { id: string };

/** Datos editables de una cotización. */
export interface QuotationDraft {
  client_id: string;
  tipo?: QuotationTipo;
  service_line: ServiceLine;
  title: string;
  description: string | null;
  discipline: string | null;
  estimated_area: number | null;
  moneda?: string;
  subtotal?: number;
  igv?: number;
  total?: number;
  servicio_id?: string | null;
  servicio_codigo?: string | null;
  servicio_nombre?: string | null;
  servicio_unidad?: string | null;
  servicio_precio_referencial?: number | null;
  servicio_detraccion_id?: string | null;
}
