import { ClientType, DocumentType } from './client.model';

export type SolicitudServicioEstado =
  | 'PENDIENTE_PRECIO'
  | 'COTIZADA'
  | 'APROBADA'
  | 'PUBLICADA'
  | 'ACEPTADA'
  | 'RECHAZADA';
export type SolicitudServicioTipo = 'BIM' | 'OBRA' | 'ALQUILER' | 'MIXTO';
export type SolicitudServicioUnidad = 'glb' | 'm2' | 'hora' | 'dia' | 'mes' | 'entregable';

export interface SolicitudServicioCliente {
  id?: string;
  client_type: ClientType;
  full_name: string;
  company_name: string | null;
  document_type: DocumentType | null;
  document_number: string | null;
}

export interface SolicitudServicioStaff {
  id: string;
  full_name: string | null;
  role: string | null;
}

export interface SolicitudServicio {
  id: string;
  cliente_id: string;
  titulo: string;
  descripcion: string;
  tipo: SolicitudServicioTipo;
  unidad: SolicitudServicioUnidad;
  cantidad: number;
  ubicacion: string | null;
  fecha_deseada: string | null;
  estado: SolicitudServicioEstado;
  moneda: string;
  precio_ingeniero: number | null;
  precio_aprobado: number | null;
  precio_observacion: string | null;
  ingeniero_responsable_id: string | null;
  preciado_por: string | null;
  preciado_en: string | null;
  aprobado_por: string | null;
  aprobado_en: string | null;
  motivo_rechazo: string | null;
  cotizacion_id: string | null;
  publicacion_id: string | null;
  publicada_por: string | null;
  publicada_en: string | null;
  cliente_respuesta_en: string | null;
  cliente_acepta: boolean | null;
  contrato_id: string | null;
  origen: 'CLIENTE' | 'INTERNO';
  creado_por: string | null;
  created_at: string;
  updated_at: string;
  cliente?: SolicitudServicioCliente | null;
  ingeniero?: SolicitudServicioStaff | null;
}

export interface SolicitudServicioDraft {
  cliente_id: string;
  titulo: string;
  descripcion: string;
  tipo: SolicitudServicioTipo;
  unidad: SolicitudServicioUnidad;
  cantidad: number;
  ubicacion: string | null;
  fecha_deseada: string | null;
}

export interface SolicitudServicioPrecio {
  precio: number;
  ingeniero_id: string | null;
  observacion: string | null;
}

export interface SolicitudArchivo {
  id: string;
  solicitud_id: string;
  nombre: string;
  ruta_storage: string;
  bucket: string;
  tipo_mime: string | null;
  tamano: number | null;
  uploaded_by: string | null;
  created_at: string;
}
