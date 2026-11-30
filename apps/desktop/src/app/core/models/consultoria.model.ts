import { StaffProfile } from './staff.model';

export type TipoProyecto = 'CONSULTORIA' | 'OBRA' | 'MIXTO';
export type EstadoProyecto = 'PLANIFICADO' | 'EN_EJECUCION' | 'EN_REVISION' | 'PAUSADO' | 'CERRADO' | 'CANCELADO';
export type RolProyecto = 'RESPONSABLE' | 'COORDINADOR' | 'INGENIERO' | 'ARQUITECTO' | 'REVISOR' | 'MIEMBRO';
export type EspecialidadBim = 'ARQUITECTURA' | 'ESTRUCTURAS' | 'MEP' | 'COORDINACION' | 'MODELADO' | 'OTRO';
export type FormatoEntregable = 'RVT' | 'IFC' | 'DWG' | 'PDF' | 'XLSX';
export type EstadoTarea = 'PENDIENTE' | 'EN_PROCESO' | 'BLOQUEADA' | 'HECHA';
export type OrigenTarea = 'INTERNA' | 'CLIENTE' | 'RFI' | 'INCIDENCIA';
export type EstadoClienteRevision = 'PENDIENTE' | 'CONFORME' | 'OBSERVADO';
export type EstadoRfi = 'BORRADOR' | 'ENVIADA' | 'RESPONDIDA' | 'CERRADA';
export type EstadoIncidencia = 'ABIERTA' | 'EN_REVISION' | 'RESUELTA' | 'CERRADA';
export type ApprovalState = 'BORRADOR' | 'EN_REVISION' | 'OBSERVADO' | 'APROBADO' | 'PUBLICADO' | 'ANULADO';

export interface ProyectoMiembro {
  id: string;
  proyecto_id: number;
  usuario_id: string;
  rol_proyecto: RolProyecto;
  created_at?: string;
  staff?: Pick<StaffProfile, 'id' | 'full_name' | 'role' | 'email' | 'tarifa_hora'> | null;
}

export interface RevisionAprobacion {
  id: string;
  entidad: string;
  entidad_id: string;
  version: number;
  estado: ApprovalState;
  titulo?: string | null;
  obra_id?: number | null;
  solicitado_por: string;
  solicitado_en?: string | null;
  comentario?: string | null;
  resuelto_en?: string | null;
}

export interface EntregableRevision {
  id: string;
  entregable_id: string;
  proyecto_id: number;
  numero: number;
  version_label: string;
  archivo_path?: string | null;
  archivo_nombre?: string | null;
  archivo_tipo?: string | null;
  archivo_bytes?: number | null;
  notas_cambio?: string | null;
  aprobacion_id?: string | null;
  cliente_estado: EstadoClienteRevision;
  cliente_comentario?: string | null;
  cliente_respondido_en?: string | null;
  publicada_en?: string | null;
  created_at?: string;
  created_by?: string | null;
  aprobacion?: RevisionAprobacion | null;
}

export interface Entregable {
  id: string;
  proyecto_id: number;
  codigo?: string | null;
  nombre: string;
  especialidad: EspecialidadBim;
  formato: FormatoEntregable;
  fecha_comprometida?: string | null;
  responsable_id?: string | null;
  horas_presupuestadas: number;
  created_at?: string;
  responsable?: Pick<StaffProfile, 'id' | 'full_name'> | null;
  revisiones?: EntregableRevision[];
}

export interface TareaEntregable {
  id: string;
  proyecto_id: number;
  entregable_id?: string | null;
  titulo: string;
  descripcion?: string | null;
  estado: EstadoTarea;
  origen: OrigenTarea;
  responsable_id?: string | null;
  fecha_limite?: string | null;
  created_at?: string;
  updated_at?: string;
  responsable?: Pick<StaffProfile, 'id' | 'full_name'> | null;
  entregable?: Pick<Entregable, 'id' | 'nombre' | 'codigo'> | null;
}

export interface RegistroHoras {
  id: string;
  proyecto_id: number;
  entregable_id?: string | null;
  tarea_id?: string | null;
  usuario_id: string;
  fecha: string;
  horas: number;
  tarifa_hora: number;
  costo: number;
  centro_costo_id: number;
  notas?: string | null;
  created_at?: string;
  usuario?: Pick<StaffProfile, 'id' | 'full_name'> | null;
  entregable?: Pick<Entregable, 'id' | 'nombre' | 'codigo'> | null;
  tarea?: Pick<TareaEntregable, 'id' | 'titulo'> | null;
}

export interface ConsultaRfi {
  id: string;
  proyecto_id: number;
  numero: number;
  asunto: string;
  pregunta: string;
  respuesta?: string | null;
  fecha_limite?: string | null;
  impacto_plazo_dias: number;
  impacto_costo: number;
  estado: EstadoRfi;
  origen: 'INTERNA' | 'PORTAL';
  publicada_en?: string | null;
  publicada_por?: string | null;
  created_at?: string;
  created_by?: string | null;
}

export interface IncidenciaBim {
  id: string;
  proyecto_id: number;
  numero: number;
  especialidad: EspecialidadBim;
  descripcion: string;
  captura_path?: string | null;
  estado: EstadoIncidencia;
  created_at?: string;
  created_by?: string | null;
}

export interface ProyectoDocumento {
  id: string;
  project_id?: number | null;
  contract_id?: string | null;
  doc_type?: string | null;
  storage_path?: string | null;
  description?: string | null;
  created_at?: string;
}

export interface EntregableDraft {
  codigo?: string | null;
  nombre: string;
  especialidad: EspecialidadBim;
  formato: FormatoEntregable;
  fecha_comprometida?: string | null;
  responsable_id?: string | null;
  horas_presupuestadas: number;
}

export interface TareaDraft {
  titulo: string;
  descripcion?: string | null;
  entregable_id?: string | null;
  responsable_id?: string | null;
  fecha_limite?: string | null;
}

export interface HorasDraft {
  usuario_id: string;
  entregable_id?: string | null;
  tarea_id?: string | null;
  fecha: string;
  horas: number;
  notas?: string | null;
}

export interface RfiDraft {
  asunto: string;
  pregunta: string;
  fecha_limite?: string | null;
  impacto_plazo_dias: number;
  impacto_costo: number;
}

export interface IncidenciaDraft {
  especialidad: EspecialidadBim;
  descripcion: string;
}
