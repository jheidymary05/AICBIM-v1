export type SyncStatus = 'PENDIENTE' | 'SINCRONIZADO' | 'CONFLICTO';

export type SyncOperation = 'insert' | 'update' | 'delete';

export interface SyncFields {
  id: string;
  created_at: string;
  updated_at: string;
  created_by: string | null;
  updated_by: string | null;
  version: number;
  deleted_at: string | null;
  device_id: string;
  sync_status: SyncStatus;
}

export interface OutboxEntry {
  id: string;
  entidad: string;
  entidad_id: string;
  operacion: SyncOperation;
  payload: Record<string, unknown>;
  version_base: number;
  fecha: string;
}

export interface SyncConflict {
  id: string;
  entidad: string;
  entidad_id: string;
  campo: string;
  valor_local: unknown;
  valor_servidor: unknown;
  resolucion: 'pendiente' | 'local' | 'servidor';
  created_at: string;
}

export const SESSION_MAX_OFFLINE_DAYS = 7;

export const LEGAL_ENTITIES = [
  'cotizaciones',
  'contratos',
  'valorizaciones',
  'comprobantes',
  'partes_diarios_aprobados'
] as const;

export const MASTER_ENTITIES = [
  'clientes',
  'proveedores',
  'equipos',
  'trabajadores'
] as const;
