import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService } from './connectivity.service';
import { newId } from '../ui/id';
import { NotificacionRow, PreferenciaNotificacion, NotificationEvent } from '../models/complementos.model';
import {
  NOTIFICATION_EVENTS,
  NOTIFICATION_EVENT_LABELS,
  NOTIFICATION_EVENT_GROUPS,
  NOTIFICATION_GROUP_LABELS,
  notificationGroup,
  rolesForNotification
} from '@aicbim/modules/notificaciones/domain/eventos';

@Injectable({ providedIn: 'root' })
export class NotificacionesService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  readonly eventCatalog = NOTIFICATION_EVENTS.map(evento => ({
    evento,
    label: NOTIFICATION_EVENT_LABELS[evento],
    group: notificationGroup(evento),
    groupLabel: NOTIFICATION_GROUP_LABELS[NOTIFICATION_EVENT_GROUPS[evento]],
    roles: rolesForNotification(evento)
  }));

  private cacheKey(): string {
    return `notificaciones:${this.auth.currentStaff()?.id ?? 'anon'}`;
  }

  async list(): Promise<NotificacionRow[]> {
    return this.cache.readThrough(
      this.cacheKey(),
      async () => {
        const { data, error } = await this.supabase.client
          .from('notificaciones')
          .select('*')
          .is('deleted_at', null)
          .order('fecha', { ascending: false })
          .limit(200);
        if (error) throw error;
        return (data ?? []) as unknown as NotificacionRow[];
      },
      'Sin conexión y sin notificaciones guardadas.'
    );
  }

  async unreadCount(): Promise<number> {
    const rows = await this.list();
    return rows.filter(row => !row.leida).length;
  }

  async markRead(id: string): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('notificaciones')
        .update({ leida: true, updated_at: new Date().toISOString() })
        .eq('id', id);
      if (!error) {
        await this.cache.invalidate([this.cacheKey()]);
        return;
      }
    }

    await this.queue.enqueue({
      label: 'Notificación leída',
      table: 'notificaciones',
      action: 'update',
      payload: { leida: true },
      filters: [{ column: 'id', value: id }],
      invalidate: [this.cacheKey()]
    });
    await this.cache.patch<NotificacionRow[]>(this.cacheKey(), current =>
      (current ?? []).map(row => (row.id === id ? { ...row, leida: true } : row))
    );
  }

  async markAllRead(): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.rpc('marcar_todas_notificaciones_leidas');
      if (!error) {
        await this.cache.invalidate([this.cacheKey()]);
        return;
      }
    }

    await this.queue.enqueue({
      label: 'Marcar notificaciones como leídas',
      table: 'notificaciones',
      action: 'update',
      payload: { leida: true },
      filters: [{ column: 'leida', value: false }],
      invalidate: [this.cacheKey()]
    });
    await this.cache.patch<NotificacionRow[]>(this.cacheKey(), current =>
      (current ?? []).map(row => ({ ...row, leida: true }))
    );
  }

  async listPreferences(): Promise<PreferenciaNotificacion[]> {
    const saved = await this.cache.readThrough(
      `notificaciones:${this.auth.currentStaff()?.id ?? 'anon'}:preferencias`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('preferencias_notificacion')
          .select('*');
        if (error) throw error;
        return (data ?? []) as unknown as PreferenciaNotificacion[];
      },
      'Sin conexión y sin preferencias guardadas.'
    );

    const byEvent = new Map(saved.map(row => [row.evento, row]));
    return NOTIFICATION_EVENTS.map(evento => byEvent.get(evento) ?? {
      evento,
      en_app: true,
      por_correo: false
    });
  }

  async savePreference(preferencia: PreferenciaNotificacion): Promise<void> {
    const staffId = this.auth.currentStaff()?.id;
    if (!staffId) throw new Error('Debes iniciar sesión.');

    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.rpc('guardar_preferencia_notificacion', {
        p_evento: preferencia.evento,
        p_en_app: preferencia.en_app,
        p_por_correo: preferencia.por_correo
      });
      if (!error) {
        await this.cache.invalidate([`notificaciones:${staffId}:preferencias`]);
        return;
      }
    }

    const record = {
      id: preferencia.id ?? newId(),
      usuario_id: staffId,
      evento: preferencia.evento,
      en_app: preferencia.en_app,
      por_correo: preferencia.por_correo
    };
    await this.queue.enqueue({
      label: `Preferencia ${NOTIFICATION_EVENT_LABELS[preferencia.evento]}`,
      table: 'preferencias_notificacion',
      action: preferencia.id ? 'update' : 'insert',
      payload: record,
      filters: preferencia.id ? [{ column: 'id', value: preferencia.id }] : undefined,
      invalidate: [`notificaciones:${staffId}:preferencias`]
    });
    await this.cache.patch<PreferenciaNotificacion[]>(
      `notificaciones:${staffId}:preferencias`,
      current => {
        const rows = current ?? [];
        const index = rows.findIndex(row => row.evento === preferencia.evento);
        if (index < 0) return [...rows, record];
        return rows.map(row => (row.evento === preferencia.evento ? { ...row, ...record } : row));
      }
    );
  }

  eventLabel(evento: NotificationEvent | string | null): string {
    if (!evento) return 'Notificación';
    return NOTIFICATION_EVENT_LABELS[evento as NotificationEvent] ?? evento;
  }
}
