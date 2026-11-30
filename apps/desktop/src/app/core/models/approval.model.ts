import { ModuleCode } from '../auth/permissions';

export type ApprovalState =
  | 'BORRADOR'
  | 'REVISION_TECNICA'
  | 'EN_REVISION'
  | 'OBSERVADO'
  | 'APROBADO'
  | 'PUBLICADO'
  | 'ANULADO';

export const APPROVAL_STATE_LABELS: Record<ApprovalState, string> = {
  BORRADOR: 'Borrador',
  REVISION_TECNICA: 'Revisión técnica',
  EN_REVISION: 'En revisión',
  OBSERVADO: 'Observado',
  APROBADO: 'Aprobado',
  PUBLICADO: 'Publicado',
  ANULADO: 'Anulado'
};

export interface ApprovalRow {
  id: string;
  entidad: string;
  entidad_id: string;
  version: number;
  estado: ApprovalState;
  titulo: string | null;
  obra_id: number | null;
  obra_titulo?: string | null;
  service_line?: string | null;
  project_code?: string | null;
  equipo_id?: string | null;
  solicitado_por: string;
  solicitante_nombre?: string | null;
  solicitado_en: string | null;
  comentario: string | null;
  puede_aprobar?: boolean;
  puede_publicar?: boolean;
  puede_revisar_tecnica?: boolean;
  created_at?: string;
}

export interface ApprovalObservation {
  id?: string;
  aprobacion_id?: string;
  seccion_o_campo: string | null;
  texto: string;
  resuelto?: boolean;
  created_at?: string;
}

export interface ApprovalDraft {
  entidad: ModuleCode | string;
  entidad_id: string;
  titulo?: string | null;
  obra_id?: number | null;
}

export interface PublicationFile {
  nombre: string;
  ruta_storage: string;
  bucket: string;
  tipo_mime: string | null;
  tamano: number | null;
}

export interface PublicationContext {
  snapshot: Record<string, unknown>;
  archivos: PublicationFile[];
  clienteId: string | null;
}

export interface ApprovalFilters {
  entidad: ModuleCode | 'todas';
  estado: ApprovalState | 'todos';
  texto: string;
}
