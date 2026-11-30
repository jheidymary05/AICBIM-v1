import { ClientSummary } from './client.model';

export type ContractStatus = 'activo' | 'finalizado' | 'suspendido';
export type ContractLineaNegocio = 'BIM' | 'OBRA' | 'ALQUILER' | 'MIXTO';
export type ContractModalidad = 'SUMA_ALZADA' | 'PRECIOS_UNITARIOS' | 'POR_HORAS' | 'ALQUILER';
/** Columna legada que se conserva mientras Angular termina la migración. */
export type ContractServiceLine = 'consultoria' | 'obra' | 'alquiler' | 'mixto';

export interface ContractProjectRef {
  id: number;
  project_code: string;
  title: string;
  status: string;
  progress: number;
  client_id?: string | null;
  contract_id?: string | null;
  service_line?: string | null;
}

export interface ContractQuotationRef {
  id: string;
  title?: string | null;
  description?: string | null;
  tipo?: string | null;
  service_line?: string | null;
  servicio_codigo?: string | null;
  servicio_nombre?: string | null;
  servicio_unidad?: string | null;
  subtotal?: number | null;
  igv?: number | null;
  total?: number | null;
  moneda?: string | null;
  status?: string | null;
  estado_comercial?: string | null;
}

export interface ContractSolicitudRef {
  id: string;
  titulo?: string | null;
  descripcion?: string | null;
  tipo?: string | null;
  unidad?: string | null;
  cantidad?: number | null;
  ubicacion?: string | null;
  fecha_deseada?: string | null;
  precio_aprobado?: number | null;
  estado?: string | null;
}

export interface ContractDocumentRef {
  id: string;
  contract_id: string;
  doc_type: string;
  storage_path: string;
  description?: string | null;
  created_at?: string;
}

export interface ContractClient extends ClientSummary {
  id: string;
}

export type ContractOrigen = 'SOLICITUD' | 'COTIZACION';

export interface Contract {
  id?: string;
  client_id: string;
  contract_number: string;
  origen?: ContractOrigen | null;
  cotizacion_id?: string | null;
  solicitud_id?: string | null;
  /** Fuente de verdad de la línea de negocio. */
  linea_negocio?: ContractLineaNegocio | null;
  /** Columna legada que se conserva mientras Angular termina la migración. */
  service_line: ContractServiceLine;
  modalidad?: ContractModalidad | null;
  title: string;
  signed_date?: string | null;
  total_amount?: number | null;
  status: ContractStatus;
  created_at?: string;
  client?: ClientSummary | null;
  projects?: ContractProjectRef[];
  quotations?: ContractQuotationRef[];
  solicitud?: ContractSolicitudRef | null;
  documents?: ContractDocumentRef[];
}

export interface ContractDraft {
  client_id: string;
  contract_number: string;
  linea_negocio?: ContractLineaNegocio;
  service_line: ContractServiceLine;
  modalidad?: ContractModalidad;
  title: string;
  signed_date: string | null;
  total_amount: number | null;
  status: ContractStatus;
}
