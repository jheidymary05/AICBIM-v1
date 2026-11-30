import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService } from './connectivity.service';
import { newId } from '../ui/id';
import {
  DetraccionRef,
  LineaNegocioServicio,
  ServicioCatalogoDraft,
  ServicioCatalogoRow
} from '../models/complementos.model';

const CACHE_ALL = 'servicios:catalogo:all';
const CACHE_ACTIVE = 'servicios:catalogo:active';
const CACHE_KEYS = [CACHE_ALL, CACHE_ACTIVE];

function numberOrZero(value: unknown): number {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function normalizeLine(value: unknown): LineaNegocioServicio {
  return value === 'MAQUINARIA' ? 'ALQUILER' : value as LineaNegocioServicio;
}

@Injectable({ providedIn: 'root' })
export class ServiciosService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  async list(includeInactive = false): Promise<ServicioCatalogoRow[]> {
    const cacheKey = includeInactive ? CACHE_ALL : CACHE_ACTIVE;
    return this.cache.readThrough(
      cacheKey,
      async () => {
        let query = this.supabase.client
          .from('servicios_catalogo')
          .select('*, detraccion:detraccion_tipos(codigo, descripcion, porcentaje)')
          .is('deleted_at', null)
          .order('codigo', { ascending: true });
        if (!includeInactive) query = query.eq('activo', true);
        const { data, error } = await query;
        if (error) throw error;
        return ((data ?? []) as unknown as ServicioCatalogoRow[]).map(row => ({
          ...row,
          linea_negocio: normalizeLine(row.linea_negocio),
          precio_referencial: numberOrZero(row.precio_referencial),
          activo: row.activo ?? true
        }));
      },
      'Sin conexión y sin catálogo de servicios guardado.'
    );
  }

  async listDetracciones(): Promise<DetraccionRef[]> {
    const { data, error } = await this.supabase.client
      .from('detraccion_tipos')
      .select('id, codigo, descripcion, porcentaje')
      .eq('activo', true)
      .order('codigo', { ascending: true });
    if (error) throw error;
    return ((data ?? []) as unknown as DetraccionRef[]).map(row => ({
      ...row,
      porcentaje: numberOrZero(row.porcentaje)
    }));
  }

  async create(draft: ServicioCatalogoDraft): Promise<void> {
    const id = newId();
    const record = this.record(id, draft);
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('servicios_catalogo').insert(record);
      if (!error) {
        await this.cache.invalidate(CACHE_KEYS);
        return;
      }
    }
    await this.queue.enqueue({
      label: `Servicio ${draft.codigo}`,
      table: 'servicios_catalogo',
      action: 'insert',
      payload: record,
      invalidate: CACHE_KEYS
    });
    await this.patchCaches(current => [
      ...(current ?? []).filter(row => row.id !== id),
      { ...record, id, detraccion: null } as unknown as ServicioCatalogoRow
    ]);
  }

  async update(id: string, draft: ServicioCatalogoDraft): Promise<void> {
    const changes = this.record(id, draft, false);
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('servicios_catalogo').update(changes).eq('id', id);
      if (!error) {
        await this.cache.invalidate(CACHE_KEYS);
        return;
      }
    }
    await this.queue.enqueue({
      label: `Servicio ${draft.codigo}`,
      table: 'servicios_catalogo',
      action: 'update',
      payload: changes,
      filters: [{ column: 'id', value: id }],
      invalidate: CACHE_KEYS
    });
    await this.patchCaches(current =>
      (current ?? []).map(row => (row.id === id ? { ...row, ...changes } : row))
    );
  }

  async setActive(row: ServicioCatalogoRow, activo: boolean): Promise<void> {
    const changes = { activo, updated_by: this.auth.currentStaff()?.id ?? null };
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('servicios_catalogo').update(changes).eq('id', row.id);
      if (!error) {
        await this.cache.invalidate(CACHE_KEYS);
        return;
      }
    }
    await this.queue.enqueue({
      label: `${activo ? 'Reactivar' : 'Desactivar'} servicio ${row.codigo}`,
      table: 'servicios_catalogo',
      action: 'update',
      payload: changes,
      filters: [{ column: 'id', value: row.id }],
      invalidate: CACHE_KEYS
    });
    await this.patchCaches(current =>
      (current ?? []).map(item => (item.id === row.id ? { ...item, activo } : item))
    );
  }

  private async patchCaches(
    mutator: (current: ServicioCatalogoRow[] | null) => ServicioCatalogoRow[]
  ): Promise<void> {
    for (const key of CACHE_KEYS) {
      await this.cache.patch<ServicioCatalogoRow[]>(key, current => mutator(current));
    }
  }

  private record(id: string, draft: ServicioCatalogoDraft, includeId = true): Record<string, unknown> {
    return {
      ...(includeId ? { id } : {}),
      codigo: draft.codigo.trim().toUpperCase(),
      nombre: draft.nombre.trim(),
      linea_negocio: normalizeLine(draft.linea_negocio),
      unidad: draft.unidad,
      precio_referencial: numberOrZero(draft.precio_referencial),
      tipo_detraccion_id: draft.tipo_detraccion_id || null,
      descripcion_para_cotizacion: draft.descripcion_para_cotizacion?.trim() || null,
      activo: draft.activo,
      updated_by: this.auth.currentStaff()?.id ?? null
    };
  }
}
