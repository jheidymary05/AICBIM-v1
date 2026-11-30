import { StaffProfile } from './staff.model';

export type PresupuestoEstado = 'BORRADOR' | 'EN_REVISION' | 'OBSERVADO' | 'CONGELADO' | 'PUBLICADO' | 'ANULADO';
export type PresupuestoTipo = 'CONTRACTUAL' | 'META';
export type PresupuestoOrigen = 'MANUAL' | 'EXCEL' | 'S10';
export type CuadernoEstado = 'BORRADOR' | 'APROBADO';
export type CuadernoTipo = 'NOTA' | 'INSTRUCCION' | 'OCURRENCIA' | 'LLUVIA' | 'PARALIZACION' | 'OTRO';
export type ParteEstado = 'BORRADOR' | 'ENVIADO' | 'APROBADO' | 'ANULADO';
export type ValorizacionEstado = PresupuestoEstado;
export type ClienteValorizacionEstado = 'PENDIENTE' | 'CONFORME' | 'OBSERVADO';
export type RequerimientoPrioridad = 'BAJA' | 'MEDIA' | 'ALTA' | 'URGENTE';
export type RequerimientoEstado = 'BORRADOR' | 'EN_REVISION' | 'APROBADO' | 'ATENDIDO' | 'ANULADO';
export type ProtocoloEstado = 'PENDIENTE' | 'EN_PROCESO' | 'CONFORME' | 'NO_CONFORME' | 'CERRADO';
export type NoConformidadEstado = 'ABIERTA' | 'EN_TRATAMIENTO' | 'CERRADA';
export type InspeccionEstado = 'ABIERTA' | 'EN_TRATAMIENTO' | 'CERRADA';
export type IncidenteSsomaTipo = 'ACCIDENTE' | 'INCIDENTE' | 'CASI_ACCIDENTE';
export type IncidenteSsomaGravedad = 'LEVE' | 'MODERADA' | 'GRAVE' | 'FATAL';
export type IncidenteSsomaEstado = 'ABIERTO' | 'INVESTIGACION' | 'CERRADO';
export type DocumentoObraTipo = 'PLANO' | 'CONTRATO' | 'CERTIFICADO' | 'INFORME' | 'ACTA' | 'OTRO';
export type ObraEstado = 'PLANIFICADO' | 'EN_EJECUCION' | 'EN_REVISION' | 'PAUSADO' | 'CERRADO' | 'CANCELADO';
export type TrabajadorEstado = 'ACTIVO' | 'INACTIVO';
export type MaquinariaEstado = 'OPERATIVO' | 'MANTENIMIENTO' | 'INACTIVO';

export interface ObraResumen {
  id: number;
  project_code: string;
  title: string;
  status: string;
  estado: ObraEstado | null;
  progress: number;
  client_id?: string | null;
  contract_id?: string | null;
  contract_number?: string | null;
  fecha_inicio?: string | null;
  fecha_fin?: string | null;
  fecha_entrega_terreno?: string | null;
  plazo_dias?: number | null;
  monto_contrato?: number | null;
  residente_id?: string | null;
  supervisor_externo?: string | null;
  cliente_nombre?: string | null;
  presupuesto_id?: string | null;
  presupuesto_revision?: number | null;
  presupuesto_estado?: PresupuestoEstado | null;
  presupuesto_total?: number | null;
  monto_valorizado?: number | null;
  ultima_valorizacion?: number | null;
  requerimientos_pendientes?: number | null;
  calidad_abiertos?: number | null;
  ssoma_abiertos?: number | null;
}

export interface ObraDraft {
  title: string;
  residente_id: string | null;
  supervisor_externo: string | null;
  fecha_inicio: string | null;
  fecha_fin: string | null;
  plazo_dias: number | null;
  monto_contrato: number | null;
  fecha_entrega_terreno: string | null;
  estado: ObraEstado;
}

export interface Presupuesto {
  id: string;
  obra_id: number;
  tipo: PresupuestoTipo;
  revision: number;
  estado: PresupuestoEstado;
  moneda: string;
  origen: PresupuestoOrigen;
  gastos_generales_pct: number;
  utilidad_pct: number;
  igv_pct: number;
  costo_directo: number;
  gastos_generales: number;
  utilidad: number;
  subtotal: number;
  igv: number;
  total: number;
  aprobacion_id?: string | null;
  aprobado_en?: string | null;
  publicado_en?: string | null;
  created_at?: string;
}

export interface PresupuestoPartida {
  id: string;
  presupuesto_id: string;
  padre_id?: string | null;
  codigo: string;
  descripcion: string;
  unidad?: string | null;
  metrado?: number | null;
  precio_unitario?: number | null;
  parcial: number;
  es_titulo: boolean;
  nivel: number;
  orden: number;
  centro_costo_id?: number | null;
}

export interface PartidaImportada {
  codigo: string;
  padre_codigo: string | null;
  descripcion: string;
  unidad: string | null;
  metrado: number | null;
  precio_unitario: number | null;
  es_titulo: boolean;
  orden: number;
}

export interface Insumo {
  id: string;
  codigo: string;
  nombre: string;
  tipo: string;
  unidad: string;
  costo_base: number;
  moneda: string;
  activo: boolean;
}

export interface ApuPartida {
  id: string;
  partida_id: string;
  rendimiento: number;
  costo_unitario: number;
  observacion?: string | null;
}

export interface ApuRecurso {
  id: string;
  apu_id: string;
  insumo_id?: string | null;
  tipo: string;
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio: number;
  porcentaje: number;
  costo: number;
  orden: number;
}

export interface Cronograma {
  id: string;
  obra_id: number;
  revision: number;
  nombre: string;
  fecha_inicio: string;
  fecha_fin: string;
  estado: PresupuestoEstado;
  aprobacion_id?: string | null;
  created_at?: string;
  actividades?: CronogramaActividad[];
}

export interface CronogramaActividad {
  id: string;
  cronograma_id: string;
  partida_id?: string | null;
  padre_id?: string | null;
  codigo: string;
  nombre: string;
  fecha_inicio: string;
  fecha_fin: string;
  duracion: number;
  monto: number;
  porcentaje: number;
  hito: boolean;
  orden: number;
}

export interface CronogramaDraft {
  nombre: string;
  fecha_inicio: string;
  fecha_fin: string;
}

export interface CuadernoAsiento {
  id: string;
  obra_id: number;
  numero: number;
  fecha: string;
  tipo: CuadernoTipo;
  titulo?: string | null;
  descripcion: string;
  estado: CuadernoEstado;
  creado_por_nombre?: string | null;
  aprobado_por?: string | null;
  aprobado_en?: string | null;
  created_at?: string;
}

export interface CuadernoDraft {
  fecha: string;
  tipo: CuadernoTipo;
  titulo: string;
  descripcion: string;
}

export interface ParteDiario {
  id: string;
  obra_id: number;
  fecha: string;
  clima?: string | null;
  observaciones?: string | null;
  estado: ParteEstado;
  aprobado_por?: string | null;
  aprobado_en?: string | null;
  created_at?: string;
  partidas?: PartePartida[];
  personal?: PartePersonal[];
  equipos?: ParteEquipo[];
}

export interface PartePartida {
  id: string;
  parte_id: string;
  partida_id: string;
  metrado_ejecutado: number;
  observacion?: string | null;
  partida?: Pick<PresupuestoPartida, 'id' | 'codigo' | 'descripcion' | 'unidad' | 'precio_unitario'> | null;
}

export interface PartePersonal {
  id: string;
  parte_id: string;
  nombre: string;
  cargo?: string | null;
  horas: number;
  costo_hora: number;
  costo: number;
  asistencia: boolean;
}

export interface ParteEquipo {
  id: string;
  parte_id: string;
  nombre: string;
  horas: number;
  costo_hora: number;
  costo: number;
  combustible: number;
}

export interface ParteDraft {
  fecha: string;
  clima: string;
  observaciones: string;
}

export interface PartePartidaDraft {
  partida_id: string;
  metrado_ejecutado: number;
  observacion: string;
}

export interface Valorizacion {
  id: number;
  obra_id: number;
  numero: number;
  periodo_inicio: string;
  periodo_fin: string;
  fecha: string;
  estado: ValorizacionEstado;
  moneda: string;
  metrado_valorizado: number;
  acumulado_anterior: number;
  acumulado_actual: number;
  avance_pct: number;
  adelanto_pct: number;
  retencion_pct: number;
  amortizacion_adelanto: number;
  retencion: number;
  subtotal: number;
  igv_pct: number;
  igv: number;
  total: number;
  aprobacion_id?: string | null;
  cliente_estado: ClienteValorizacionEstado;
  cliente_comentario?: string | null;
  cliente_respondido_en?: string | null;
  facturada: boolean;
  facturada_en?: string | null;
  created_at?: string;
  partidas?: ValorizacionPartida[];
}

export interface ValorizacionPartida {
  id: string;
  valorizacion_id: number;
  partida_id: string;
  metrado_anterior: number;
  metrado_periodo: number;
  metrado_acumulado: number;
  precio_unitario: number;
  monto_anterior: number;
  monto_periodo: number;
  monto_acumulado: number;
  avance_pct: number;
  partida?: Pick<PresupuestoPartida, 'id' | 'codigo' | 'descripcion' | 'unidad'> | null;
}

export interface ValorizacionDraft {
  periodo_inicio: string;
  periodo_fin: string;
  adelanto_pct: number;
  retencion_pct: number;
  igv_pct: number;
}

export interface ProtocoloCalidad {
  id: string;
  obra_id: number;
  partida_id?: string | null;
  codigo?: string | null;
  nombre: string;
  fecha: string;
  estado: ProtocoloEstado;
  responsable_id?: string | null;
  observacion?: string | null;
  responsable?: Pick<StaffProfile, 'id' | 'full_name'> | null;
}

export interface NoConformidad {
  id: string;
  obra_id: number;
  protocolo_id?: string | null;
  codigo?: string | null;
  descripcion: string;
  fecha: string;
  estado: NoConformidadEstado;
  responsable_id?: string | null;
  accion_correctiva?: string | null;
  fecha_cierre?: string | null;
}

export interface CharlaSsoma {
  id: string;
  obra_id: number;
  fecha: string;
  tema: string;
  expositor?: string | null;
  duracion_min: number;
  observacion?: string | null;
}

export interface InspeccionSsoma {
  id: string;
  obra_id: number;
  fecha: string;
  tipo: string;
  area?: string | null;
  hallazgos?: string | null;
  estado: InspeccionEstado;
  responsable?: string | null;
}

export interface IncidenteSsoma {
  id: string;
  obra_id: number;
  fecha: string;
  tipo: IncidenteSsomaTipo;
  descripcion: string;
  gravedad: IncidenteSsomaGravedad;
  estado: IncidenteSsomaEstado;
  accion_correctiva?: string | null;
}

export interface Requerimiento {
  id: string;
  obra_id: number;
  codigo?: string | null;
  descripcion: string;
  material?: string | null;
  unidad?: string | null;
  cantidad: number;
  fecha_requerida?: string | null;
  prioridad: RequerimientoPrioridad;
  estado: RequerimientoEstado;
  aprobacion_id?: string | null;
  solicitado_por?: string | null;
  created_at?: string;
}

export interface RequerimientoDraft {
  descripcion: string;
  material: string;
  unidad: string;
  cantidad: number;
  fecha_requerida: string;
  prioridad: RequerimientoPrioridad;
}

export interface DocumentoObra {
  id: string;
  obra_id: number;
  nombre: string;
  tipo: DocumentoObraTipo;
  storage_path: string;
  descripcion?: string | null;
  created_at?: string;
}

export interface Trabajador {
  id: string;
  documento?: string | null;
  nombre: string;
  cargo?: string | null;
  costo_hora: number;
  estado: TrabajadorEstado;
  activo: boolean;
}

export interface Maquinaria {
  id: string;
  codigo: string;
  nombre: string;
  tipo?: string | null;
  marca?: string | null;
  modelo?: string | null;
  costo_hora: number;
  estado: MaquinariaEstado;
  activo: boolean;
}
