import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { NotificacionesService } from '../../core/services/notificaciones.service';
import { NotificacionRow, PreferenciaNotificacion } from '../../core/models/complementos.model';
import { errorText } from '../../core/ui/format';

type Vista = 'bandeja' | 'preferencias';

interface GrupoPreferencias {
  label: string;
  eventos: {
    evento: PreferenciaNotificacion['evento'];
    label: string;
    roles: readonly string[];
  }[];
}

@Component({
  selector: 'app-notificaciones',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule],
  templateUrl: './notificaciones.component.html'
})
export class NotificacionesComponent implements OnInit {
  private readonly service = inject(NotificacionesService);
  private readonly snack = inject(MatSnackBar);

  readonly vista = signal<Vista>('bandeja');
  readonly loading = signal(true);
  readonly error = signal<string | null>(null);
  readonly rows = signal<NotificacionRow[]>([]);
  readonly preferences = signal<PreferenciaNotificacion[]>([]);
  readonly saving = signal<string | null>(null);

  readonly unread = computed(() => this.rows().filter(row => !row.leida).length);

  readonly groups = computed<GrupoPreferencias[]>(() => {
    const byGroup = new Map<string, GrupoPreferencias>();
    for (const item of this.service.eventCatalog) {
      if (!byGroup.has(item.groupLabel)) byGroup.set(item.groupLabel, { label: item.groupLabel, eventos: [] });
      byGroup.get(item.groupLabel)!.eventos.push(item);
    }
    return [...byGroup.values()];
  });

  async ngOnInit(): Promise<void> {
    await this.reload();
  }

  async reload(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    const [rows, prefs] = await Promise.allSettled([
      this.service.list(),
      this.service.listPreferences()
    ]);
    if (rows.status === 'fulfilled') this.rows.set(rows.value);
    else this.error.set(errorText(rows.reason, 'No se pudieron cargar las notificaciones.'));
    if (prefs.status === 'fulfilled') this.preferences.set(prefs.value);
    this.loading.set(false);
  }

  setVista(vista: Vista): void {
    this.vista.set(vista);
  }

  preference(evento: PreferenciaNotificacion['evento']): PreferenciaNotificacion {
    return this.preferences().find(row => row.evento === evento) ?? { evento, en_app: true, por_correo: false };
  }

  async toggle(evento: PreferenciaNotificacion['evento'], field: 'en_app' | 'por_correo'): Promise<void> {
    const current = this.preference(evento);
    const next: PreferenciaNotificacion = { ...current, [field]: !current[field] };
    if (!next.en_app && !next.por_correo) {
      this.snack.open('Deja al menos un canal activo para este evento.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.saving.set(evento);
    try {
      await this.service.savePreference(next);
      this.preferences.set(
        this.preferences().some(row => row.evento === evento)
          ? this.preferences().map(row => (row.evento === evento ? next : row))
          : [...this.preferences(), next]
      );
      this.snack.open('Preferencia guardada.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar la preferencia.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.saving.set(null);
    }
  }

  async markRead(row: NotificacionRow): Promise<void> {
    if (row.leida) return;
    try {
      await this.service.markRead(row.id);
      this.rows.set(this.rows().map(item => (item.id === row.id ? { ...item, leida: true } : item)));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo marcar como leída.'), 'Cerrar', { duration: 4000 });
    }
  }

  async markAll(): Promise<void> {
    try {
      await this.service.markAllRead();
      this.rows.set(this.rows().map(row => ({ ...row, leida: true })));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudieron marcar todas como leídas.'), 'Cerrar', { duration: 5000 });
    }
  }

  label(row: NotificacionRow): string {
    return this.service.eventLabel(row.evento);
  }

  date(value: string): string {
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return value;
    return date.toLocaleString('es-PE', { dateStyle: 'medium', timeStyle: 'short' });
  }

  tone(row: NotificacionRow): string {
    const evento = row.evento ?? '';
    if (evento.includes('vencid') || evento.includes('conflicto') || evento.includes('observado')) return 'bad';
    if (evento.includes('por_vencer') || evento.includes('revision')) return 'warn';
    return 'teal';
  }
}
