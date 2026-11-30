export interface ProjectContract {
  id?: string;
  contract_number: string;
  status: string;
  title?: string | null;
  linea_negocio?: string | null;
  service_line?: string | null;
  modalidad?: string | null;
  signed_date?: string | null;
  total_amount?: number | null;
}

import { EstadoProyecto, TipoProyecto } from './consultoria.model';
import { ClientSummary } from './client.model';

export type ProjectLineaNegocio = 'BIM' | 'OBRA' | 'ALQUILER' | 'MIXTO';

export interface Project {
  /** En la base de datos es bigint, por eso llega como número. */
  id?: number;
  project_code: string;
  title: string;
  discipline: string;
  status: 'En revisión' | 'En progreso' | 'Aprobado' | 'Completado' | string;
  progress: number;
  delivery_date: string;
  user_id?: string | null;
  client_id?: string | null;
  /** Fuente de verdad de la línea de negocio. */
  linea_negocio?: ProjectLineaNegocio | null;
  /** Columna legada que se conserva mientras Angular termina la migración. */
  service_line?: 'consultoria' | 'obra' | 'alquiler' | 'mixto' | null;
  contract_id?: string | null;
  quotation_id?: string | null;
  monto_contrato?: number | null;
  client_feedback?: string | null;
  feedback_type?: string | null;
  feedback_location?: string | null;
  feedback_priority?: string | null;
  current_version?: string | null;
  contract_number?: string | null;
  /** Viene del embed `contract:contracts(...)` cuando el proyecto tiene contrato. */
  contract?: ProjectContract | null;
  /** Cliente embebido para la ficha del proyecto. */
  client?: ClientSummary | null;
  coordinator_name?: string | null;
  coordinator_phone?: string | null;
  /** Datos de la ficha de Consultoría BIM. */
  tipo?: TipoProyecto | null;
  ubicacion?: string | null;
  ubigeo?: string | null;
  latitud?: number | null;
  longitud?: number | null;
  responsable_id?: string | null;
  fecha_inicio?: string | null;
  fecha_fin?: string | null;
  estado?: EstadoProyecto | null;
  centro_costo_id?: number | null;
  created_at?: string;
}
