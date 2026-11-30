import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService, WriteFilter } from './offline-queue.service';
import { ConnectivityService } from './connectivity.service';
import { AuthService } from './auth.service';
import { newId } from '../ui/id';
import {
  ApprovalDraft,
  ApprovalObservation,
  ApprovalRow,
  ApprovalState,
  PublicationContext,
  PublicationFile
} from '../models/approval.model';

export const APPROVALS_CACHE_KEY = 'approvals:pending:v2';
const CACHE_KEY = APPROVALS_CACHE_KEY;
const OPEN_STATES: ApprovalState[] = ['REVISION_TECNICA', 'EN_REVISION', 'OBSERVADO', 'APROBADO'];

/** Entidades que se pueden publicar y su tabla operativa. */
const ENTITY_TABLES: Record<string, string> = {
  cliente: 'clients',
  cotizacion: 'quotations',
  contrato: 'contracts',
  adenda: 'contracts',
  proyecto: 'projects',
  presupuesto: 'presupuestos',
  cronograma: 'cronogramas',
  entregable: 'entregable_revisiones',
  valorizacion: 'valorizaciones',
  informe_avance: 'documents',
  cuaderno_obra: 'cuaderno_obra',
  parte_maquinaria: 'partes_maquinaria',
  orden_compra: 'ordenes_compra',
  requerimiento: 'requerimientos',
  gasto_caja_chica: 'caja_chica_movimientos',
  tareo: 'tareos',
  comprobante: 'comprobantes'
};

const BIGINT_ENTITIES = new Set([
  'proyecto',
  'ejecucion',
  'valorizacion',
  'maquinaria',
  'mantenimiento',
  'logistica',
  'personal',
  'finanzas'
]);

const PUBLICATION_BUCKETS: Record<string, string> = {
  entregable: 'entregables',
  contrato: 'contracts',
  adenda: 'contracts',
  informe_avance: 'contracts',
  proyecto: 'entregables',
  valorizacion: 'obras',
  cuaderno_obra: 'obras',
  parte_maquinaria: 'maquinaria',
  mantenimiento: 'maquinaria',
  orden_compra: 'logistica',
  requerimiento: 'logistica',
  comprobante: 'comprobantes',
  gasto_caja_chica: 'caja-chica'
};

/**
 * Motor de aprobación del panel.
 * Online usa las RPC (que validan la máquina de estados y la autorización).
 * Sin conexión, aprobar/observar queda en la cola y el trigger de Supabase
 * vuelve a validar todo al sincronizar.
 */
@Injectable({ providedIn: 'root' })
export class ApprovalService {
  private readonly supabase = inject(SupabaseService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly auth = inject(AuthService);

  /** Bandeja completa (abierta + aprobada) optimizada para filtrar en memoria. */
  async listPending(): Promise<ApprovalRow[]> {
    return this.cache.readThrough(
      CACHE_KEY,
      () => this.fetchPending(),
      'Sin conexión y sin aprobaciones guardadas. Conéctate para hacer la primera carga.'
    );
  }

  private async fetchPending(): Promise<ApprovalRow[]> {
    const rpc = await this.supabase.client.rpc('aprobaciones_pendientes', {
      p_entidad: null,
      p_obra_id: null
    });

    if (!rpc.error) {
      return ((rpc.data ?? []) as ApprovalRow[]).map(row => ({
        ...row,
        estado: row.estado as ApprovalState
      }));
    }

    // Respaldo si la RPC no está aplicada todavía. Se enriquecen los mismos
    // campos que la RPC para que la bandeja no navegue con datos incompletos.
    const { data, error } = await this.supabase.client
      .from('aprobaciones')
      .select('*')
      .in('estado', OPEN_STATES)
      .order('solicitado_en', { ascending: true, nullsFirst: false });

    if (error) throw error;
    const rows = (data ?? []) as ApprovalRow[];
    const projectIds = [...new Set(rows.map(row => row.obra_id).filter((id): id is number => id != null))];
    const staffIds = [...new Set(rows.map(row => row.solicitado_por).filter(Boolean))];

    const projects = projectIds.length
      ? (await this.supabase.client
          .from('projects')
          .select('id, title, service_line, project_code')
          .in('id', projectIds)).data ?? []
      : [];
    const staff = staffIds.length
      ? (await this.supabase.client
          .from('staff_profiles')
          .select('id, full_name')
          .in('id', staffIds)).data ?? []
      : [];

    const projectById = new Map(projects.map(project => [Number(project.id), project]));
    const staffById = new Map(staff.map(person => [String(person.id), person]));

    return rows.map(row => {
      const project = projectById.get(Number(row.obra_id));
      const person = staffById.get(String(row.solicitado_por));
      return {
        ...row,
        estado: row.estado as ApprovalState,
        obra_titulo: project?.title ?? row.obra_titulo ?? null,
        service_line: project?.service_line ?? row.service_line ?? null,
        project_code: project?.project_code ?? row.project_code ?? null,
        solicitante_nombre: person?.full_name ?? row.solicitante_nombre ?? null
      };
    });
  }

  async create(draft: ApprovalDraft): Promise<string> {
    this.connectivity.assertOnline('Conéctate a internet para iniciar una aprobación.');
    const { data, error } = await this.supabase.client.rpc('crear_aprobacion', {
      p_entidad: draft.entidad,
      p_entidad_id: draft.entidad_id,
      p_titulo: draft.titulo ?? null,
      p_obra_id: draft.obra_id ?? null
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE_KEY]);
    return String(data);
  }

  async submit(row: ApprovalRow): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.rpc('enviar_aprobacion', { p_id: row.id });
      if (!error) {
        await this.cache.invalidate([CACHE_KEY]);
        await this.invalidateOperational([row]);
        return;
      }
    }

    await this.enqueueUpdate(row.id, {
      estado: 'EN_REVISION',
      solicitado_en: new Date().toISOString()
    }, `Enviar ${row.titulo ?? row.entidad_id} a revisión`);
    await this.patchCache(row.id, { estado: 'EN_REVISION' });
  }

  async approve(row: ApprovalRow, comentario?: string | null): Promise<ApprovalState> {
    if (this.connectivity.online()) {
      const context = await this.publicationContext(row);
      const { data, error } = await this.supabase.client.rpc('aprobar_aprobacion', {
        p_id: row.id,
        p_comentario: comentario ?? null,
        p_snapshot: context.snapshot,
        p_archivos: context.archivos,
        p_cliente_id: context.clienteId
      });
      if (error) throw error;
      await this.cache.invalidate([CACHE_KEY]);
      await this.invalidateOperational([row]);
      return (data as ApprovalState) ?? 'APROBADO';
    }

    const payload = {
      estado: 'APROBADO',
      comentario: comentario ?? null,
      resuelto_por: this.auth.currentStaff()?.id ?? null,
      resuelto_en: new Date().toISOString()
    };
    await this.enqueueUpdate(row.id, payload, `Aprobar ${row.titulo ?? row.entidad_id}`, 'aprobado');
    await this.patchCache(row.id, payload as Partial<ApprovalRow>);
    return 'APROBADO';
  }

  /** Aprobación en lote para partes de maquinaria, tareos, etc. */
  async approveMany(rows: ApprovalRow[], comentario?: string | null): Promise<number> {
    const pending = rows.filter(row => row.estado === 'EN_REVISION');
    if (pending.length === 0) return 0;

    if (this.connectivity.online()) {
      const { data, error } = await this.supabase.client.rpc('aprobar_aprobaciones_lote', {
        p_ids: pending.map(row => row.id),
        p_comentario: comentario ?? null
      });
      if (error) throw error;
      await this.cache.invalidate([CACHE_KEY]);
      await this.invalidateOperational(pending);
      return Number(data) || 0;
    }

    const resolvedAt = new Date().toISOString();
    const resolvedBy = this.auth.currentStaff()?.id ?? null;
    for (const row of pending) {
      const payload = {
        estado: 'APROBADO',
        comentario: comentario ?? null,
        resuelto_por: resolvedBy,
        resuelto_en: resolvedAt
      };
      await this.enqueueUpdate(row.id, payload, `Aprobar ${row.titulo ?? row.entidad_id} (lote)`, 'aprobado');
    }
    await this.patchCacheMany(pending.map(row => row.id), {
      estado: 'APROBADO',
      comentario: comentario ?? null,
      resuelto_por: resolvedBy,
      resuelto_en: resolvedAt
    } as Partial<ApprovalRow>);
    return pending.length;
  }

  async observe(
    row: ApprovalRow,
    comentario: string,
    observations: ApprovalObservation[] = []
  ): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.rpc('observar_aprobacion', {
        p_id: row.id,
        p_comentario: comentario,
        p_observaciones: observations.map(item => ({
          seccion_o_campo: item.seccion_o_campo,
          texto: item.texto
        }))
      });
      if (error) throw error;
      await this.cache.invalidate([CACHE_KEY]);
      await this.invalidateOperational([row]);
      return;
    }

    const resolvedAt = new Date().toISOString();
    const payload = {
      estado: 'OBSERVADO',
      comentario,
      resuelto_por: this.auth.currentStaff()?.id ?? null,
      resuelto_en: resolvedAt
    };
    await this.enqueueUpdate(row.id, payload, `Observar ${row.titulo ?? row.entidad_id}`, 'observado');
    for (const observation of observations) {
      await this.queue.enqueue({
        label: `Observación de ${row.titulo ?? row.entidad_id}`,
        table: 'observaciones',
        action: 'insert',
        payload: {
          id: newId(),
          aprobacion_id: row.id,
          seccion_o_campo: observation.seccion_o_campo,
          texto: observation.texto,
          created_by: this.auth.currentStaff()?.id ?? null
        },
        invalidate: [CACHE_KEY]
      });
    }
    await this.patchCache(row.id, payload as Partial<ApprovalRow>);
  }

  async publish(row: ApprovalRow): Promise<void> {
    this.connectivity.assertOnline('Publicar exige conexión para congelar el snapshot en el servidor.');
    const context = await this.publicationContext(row);
    const { error } = await this.supabase.client.rpc('publicar_aprobacion', {
      p_id: row.id,
      p_snapshot: context.snapshot,
      p_archivos: context.archivos,
      p_cliente_id: context.clienteId
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE_KEY]);
  }

  async annul(row: ApprovalRow, motivo: string): Promise<void> {
    this.connectivity.assertOnline('Anular requiere conexión para retirar la publicación del cliente.');
    const { error } = await this.supabase.client.rpc('anular_aprobacion', {
      p_id: row.id,
      p_motivo: motivo
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE_KEY]);
    await this.invalidateOperational([row]);
  }

  async reviewTechnica(row: ApprovalRow, aprobar: boolean, comentario: string | null): Promise<void> {
    this.connectivity.assertOnline('La revisión técnica requiere conexión para validar la máquina de estados.');
    const { error } = await this.supabase.client.rpc('revisar_aprobacion_tecnica', {
      p_id: row.id,
      p_aprobar: aprobar,
      p_comentario: comentario
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE_KEY]);
  }


  /**
   * Invalida las cachés operativas afectadas por una aprobación.
   * Las partes de maquinaria viven en claves por equipo, así que se resuelve
   * el equipo desde la entidad aprobada antes de limpiar.
   */
  private async invalidateOperational(rows: ApprovalRow[]): Promise<void> {
    const relevant = rows.filter(row =>
      ['parte_maquinaria', 'requerimiento', 'orden_compra', 'tareo'].includes(row.entidad)
    );
    if (relevant.length === 0) return;

    const keys = new Set<string>();
    const parts = relevant.filter(row => row.entidad === 'parte_maquinaria');
    const requerimientos = relevant.filter(row => row.entidad === 'requerimiento');
    const ordenes = relevant.filter(row => row.entidad === 'orden_compra');
    const tareos = relevant.filter(row => row.entidad === 'tareo');

    if (parts.length > 0) {
      keys.add('maquinaria:partes');
      keys.add('maquinaria:flota');
      keys.add('maquinaria:alquiler:facturable');
    }
    if (requerimientos.length > 0) {
      keys.add('logistica:requerimientos');
      keys.add('logistica:cotizaciones');
      keys.add('logistica:ordenes');
      for (const row of requerimientos) {
        keys.add(`logistica:requerimiento:${row.entidad_id}:items`);
        keys.add(`logistica:requerimiento:${row.entidad_id}:cotizaciones`);
      }
    }
    if (ordenes.length > 0) {
      keys.add('logistica:ordenes');
      for (const row of ordenes) keys.add(`logistica:orden:${row.entidad_id}:items`);
    }
    if (tareos.length > 0) {
      keys.add('logistica:tareos');
      keys.add('obras:list');
      for (const row of tareos) {
        keys.add(`logistica:tareo:${row.entidad_id}:detalle`);
        if (row.obra_id != null) keys.add(`logistica:${row.obra_id}:tareos`);
      }
    }

    try {
      if (parts.length > 0) {
        const { data } = await this.supabase.client
          .from('partes_maquinaria')
          .select('id, equipo_id')
          .in('id', parts.map(row => row.entidad_id));
        for (const part of (data ?? []) as { equipo_id?: string }[]) {
          if (!part.equipo_id) continue;
          keys.add(`maquinaria:${part.equipo_id}:partes`);
          keys.add(`maquinaria:${part.equipo_id}:equipo`);
          keys.add(`maquinaria:${part.equipo_id}:costos`);
        }
      }
    } catch {
      // La limpieza genérica ya cubre el listado; no bloquea la aprobación.
    }

    await this.cache.invalidate([...keys]);
  }

  /**
   * Arma el snapshot congelado y deduce el cliente de la entidad.
   * Si la tabla operativa aún no existe, publica metadatos mínimos para no
   * bloquear el flujo mientras se implementan los módulos de las otras partes.
   */
  async publicationContext(row: ApprovalRow): Promise<PublicationContext> {
    if (row.entidad === 'entregable') {
      try {
        return await this.entregablePublicationContext(row);
      } catch {
        return {
          clienteId: null,
          archivos: [],
          snapshot: {
            entidad: row.entidad,
            entidad_id: row.entidad_id,
            version: row.version,
            titulo: row.titulo,
            obra_id: row.obra_id,
            generado_en: new Date().toISOString(),
            archivos: [],
            datos: null
          }
        };
      }
    }

    const table = ENTITY_TABLES[row.entidad];
    let datos: Record<string, unknown> | null = null;

    if (table) {
      try {
        const id = BIGINT_ENTITIES.has(row.entidad) ? Number(row.entidad_id) : row.entidad_id;
        const { data } = await this.supabase.client
          .from(table)
          .select('*')
          .eq('id', id)
          .maybeSingle();
        datos = (data as Record<string, unknown> | null) ?? null;
      } catch {
        datos = null;
      }
    }

    let clienteId: string | null = null;
    if (row.entidad === 'cliente') {
      clienteId = row.entidad_id;
    } else if (datos && typeof datos['client_id'] === 'string') {
      clienteId = datos['client_id'];
    } else {
      const projectId = datos?.['project_id'] ?? datos?.['obra_id'] ?? row.obra_id;
      if (projectId != null) {
        const { data: project } = await this.supabase.client
          .from('projects')
          .select('client_id')
          .eq('id', Number(projectId))
          .maybeSingle();
        const candidate = (project as { client_id?: unknown } | null)?.client_id;
        if (typeof candidate === 'string') clienteId = candidate;
      }
    }

    const archivos = await this.publicationFiles(row, datos);

    return {
      clienteId,
      archivos,
      snapshot: {
        entidad: row.entidad,
        entidad_id: row.entidad_id,
        version: row.version,
        titulo: row.titulo,
        obra_id: row.obra_id,
        generado_en: new Date().toISOString(),
        archivos,
        datos
      }
    };
  }

  /**
   * Snapshot específico de una revisión de entregable. Incluye el id del
   * entregable para que el trigger de publicación pueda retirar la revisión
   * anterior y el cliente vea solo la vigente.
   */
  private async entregablePublicationContext(row: ApprovalRow): Promise<PublicationContext> {
    const { data, error } = await this.supabase.client
      .from('entregable_revisiones')
      .select('*, entregable:entregables(*, proyecto:projects(client_id, project_code, title))')
      .eq('id', row.entidad_id)
      .maybeSingle();

    if (error) throw error;

    const revision = (data ?? null) as Record<string, any> | null;
    const entregable = (revision?.['entregable'] ?? null) as Record<string, any> | null;
    const proyecto = (entregable?.['proyecto'] ?? null) as Record<string, any> | null;
    const clienteId = typeof proyecto?.['client_id'] === 'string' ? proyecto['client_id'] : null;
    const archivos = await this.publicationFiles(row, revision);

    return {
      clienteId,
      archivos,
      snapshot: {
        entidad: row.entidad,
        entidad_id: row.entidad_id,
        version: row.version,
        titulo: row.titulo,
        obra_id: row.obra_id,
        entregable_id: revision?.['entregable_id'] ?? null,
        entregable_codigo: entregable?.['codigo'] ?? null,
        entregable_nombre: entregable?.['nombre'] ?? null,
        version_label: revision?.['version_label'] ?? null,
        archivo_path: revision?.['archivo_path'] ?? null,
        archivo_nombre: revision?.['archivo_nombre'] ?? null,
        cliente_id: clienteId,
        codigo_proyecto: proyecto?.['project_code'] ?? null,
        proyecto: proyecto?.['title'] ?? null,
        generado_en: new Date().toISOString(),
        archivos,
        datos: revision
      }
    };
  }

  private async publicationFiles(
    row: ApprovalRow,
    datos: Record<string, any> | null
  ): Promise<PublicationFile[]> {
    const archivos: PublicationFile[] = [];
    const bucket = PUBLICATION_BUCKETS[row.entidad] ?? 'entregables';

    const add = (archivo: PublicationFile): void => {
      if (!archivo.ruta_storage?.trim()) return;
      if (archivos.some(item =>
        item.ruta_storage === archivo.ruta_storage && item.bucket === archivo.bucket
      )) return;
      archivos.push(archivo);
    };

    const addFrom = (source: Record<string, any> | null, fallbackBucket = bucket): void => {
      if (!source) return;
      const ruta = source['archivo_path'] ?? source['ruta_storage'] ?? source['storage_path']
        ?? source['pdf_path'] ?? source['documento_path'] ?? source['path'];
      if (typeof ruta !== 'string' || !ruta.trim()) return;
      const nombre = source['archivo_nombre'] ?? source['nombre'] ?? source['description']
        ?? source['file_name'] ?? this.baseName(ruta);
      const mime = source['archivo_tipo'] ?? source['tipo_mime'] ?? source['mime'] ?? null;
      const bytes = source['archivo_bytes'] ?? source['tamano'] ?? source['size'] ?? null;
      add({
        nombre: String(nombre),
        ruta_storage: ruta,
        bucket: typeof source['bucket'] === 'string' && source['bucket'].trim()
          ? source['bucket']
          : fallbackBucket,
        tipo_mime: typeof mime === 'string' ? mime : null,
        tamano: this.positiveNumber(bytes)
      });
    };

    addFrom(datos);

    if (row.entidad === 'contrato' || row.entidad === 'adenda') {
      try {
        const { data } = await this.supabase.client
          .from('documents')
          .select('storage_path, description, doc_type, created_at')
          .eq('contract_id', row.entidad_id)
          .order('created_at', { ascending: false });
        for (const doc of (data ?? []) as Record<string, any>[]) {
          addFrom({ ...doc, bucket: 'contracts' }, 'contracts');
        }
      } catch {
        return archivos;
      }
    }

    return archivos;
  }

  private positiveNumber(value: unknown): number | null {
    const parsed = Number(value);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : null;
  }

  private baseName(path: string): string {
    return path.split('/').pop() || 'archivo';
  }

  private async enqueueUpdate(
    id: string,
    payload: Record<string, unknown>,
    label: string,
    invalidateKey?: string
  ): Promise<void> {
    const filters: WriteFilter[] = [{ column: 'id', value: id }];
    await this.queue.enqueue({
      label,
      table: 'aprobaciones',
      action: 'update',
      payload,
      filters,
      invalidate: [CACHE_KEY, ...(invalidateKey ? [invalidateKey] : [])]
    });
  }

  private async patchCache(id: string, changes: Partial<ApprovalRow>): Promise<void> {
    await this.cache.patch<ApprovalRow[]>(CACHE_KEY, current =>
      (current ?? []).map(row => (row.id === id ? { ...row, ...changes } : row))
    );
  }

  private async patchCacheMany(ids: string[], changes: Partial<ApprovalRow>): Promise<void> {
    const selected = new Set(ids);
    await this.cache.patch<ApprovalRow[]>(CACHE_KEY, current =>
      (current ?? []).map(row => (selected.has(row.id) ? { ...row, ...changes } : row))
    );
  }
}
