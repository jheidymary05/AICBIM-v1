import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { EmpresaConfig, Parametros, ParametrosDraft } from '../models/settings.model';
import { deviceId } from '../sync/device-id';

const PARAMETROS_KEY = 'config:parametros';
const EMPRESA_KEY = 'config:empresa';

@Injectable({ providedIn: 'root' })
export class SettingsService {
  private readonly supabase = inject(SupabaseService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  async getParametros(): Promise<Parametros | null> {
    return this.cache.readThrough(
      PARAMETROS_KEY,
      async () => {
        const { data, error } = await this.supabase.client
          .from('parametros')
          .select('*')
          .eq('id', 1)
          .maybeSingle();
        if (error) throw error;
        return (data as unknown as Parametros | null) ?? null;
      },
      'Sin conexión y sin parámetros guardados. Conéctate para cargar la configuración.'
    );
  }

  async getEmpresa(): Promise<EmpresaConfig | null> {
    return this.cache.readThrough(
      EMPRESA_KEY,
      async () => {
        const { data, error } = await this.supabase.client
          .from('configuracion_empresa')
          .select('*')
          .eq('id', 1)
          .maybeSingle();
        if (error) throw error;
        return (data as unknown as EmpresaConfig | null) ?? null;
      },
      'Sin conexión y sin datos de empresa guardados. Conéctate para cargar la configuración.'
    );
  }

  async saveParametros(draft: ParametrosDraft): Promise<void> {
    const online = this.connectivity.online();
    const payload = {
      id: 1,
      ...draft,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE'
    };

    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client
        .from('parametros')
        .upsert(payload, { onConflict: 'id' })
        .select('id')
        .single();
      if (!error) {
        await this.cache.invalidate([PARAMETROS_KEY]);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Parámetros tributarios',
      table: 'parametros',
      action: 'update',
      payload,
      filters: [{ column: 'id', value: 1 }],
      invalidate: [PARAMETROS_KEY]
    });

    await this.cache.patch<Parametros>(PARAMETROS_KEY, current => ({
      id: 1,
      ...draft,
      vigente_hasta: current?.vigente_hasta ?? null,
      updated_at: new Date().toISOString(),
      version: (current?.version ?? 1) + 1
    }));
  }

  async setNotificacionesEmail(enabled: boolean): Promise<void> {
    const online = this.connectivity.online();
    const payload = {
      id: 1,
      notificaciones_email_habilitadas: enabled,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE'
    };

    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client
        .from('configuracion_empresa')
        .update(payload)
        .eq('id', 1)
        .select('id')
        .single();
      if (!error) {
        await this.cache.invalidate([EMPRESA_KEY]);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Notificaciones por correo',
      table: 'configuracion_empresa',
      action: 'update',
      payload,
      filters: [{ column: 'id', value: 1 }],
      invalidate: [EMPRESA_KEY]
    });

    await this.cache.patch<EmpresaConfig>(EMPRESA_KEY, current => current ? ({
      ...current,
      notificaciones_email_habilitadas: enabled,
      updated_at: new Date().toISOString(),
      version: (current.version ?? 1) + 1
    }) : current);
  }

  async saveEmpresa(draft: Omit<EmpresaConfig, 'id' | 'updated_at' | 'version'>): Promise<void> {
    const online = this.connectivity.online();
    const payload = {
      id: 1,
      ...draft,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE'
    };

    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client
        .from('configuracion_empresa')
        .upsert(payload, { onConflict: 'id' })
        .select('id')
        .single();
      if (!error) {
        await this.cache.invalidate([EMPRESA_KEY]);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Datos de la empresa',
      table: 'configuracion_empresa',
      action: 'update',
      payload,
      filters: [{ column: 'id', value: 1 }],
      invalidate: [EMPRESA_KEY]
    });

    await this.cache.patch<EmpresaConfig>(EMPRESA_KEY, current => ({
      id: 1,
      ...draft,
      updated_at: new Date().toISOString(),
      version: (current?.version ?? 1) + 1
    }));
  }
}
