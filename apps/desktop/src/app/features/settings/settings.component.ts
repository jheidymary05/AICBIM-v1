import { Component, OnInit, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { COMPANY, COMPANY_LINES } from '../../core/config/company.config';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { SettingsService } from '../../core/services/settings.service';
import { Parametros, ParametrosDraft } from '../../core/models/settings.model';
import { errorText } from '../../core/ui/format';

@Component({
  selector: 'app-settings',
  standalone: true,
  imports: [FormsModule, MatIconModule],
  templateUrl: './settings.component.html'
})
export class SettingsComponent implements OnInit {
  private readonly settings = inject(SettingsService);
  private readonly connectivity = inject(ConnectivityService);

  readonly company = COMPANY;
  readonly lines = COMPANY_LINES;

  readonly loading = signal(true);
  readonly saving = signal(false);
  readonly error = signal<string | null>(null);
  readonly saved = signal(false);
  readonly current = signal<Parametros | null>(null);
  readonly notificacionesEmail = signal(false);
  readonly savingNotificaciones = signal(false);
  readonly notificacionesError = signal<string | null>(null);
  readonly notificacionesSaved = signal(false);

  igvPct = 18;
  uitValor = 5350;
  sencicoPct = 0.2;
  limiteGerencia: number | null = null;
  limiteAdmin: number | null = null;
  limiteCoordinador: number | null = null;
  monedaBase = 'PEN';
  vigenteDesde = new Date().toISOString().slice(0, 10);

  readonly principles = [
    {
      icon: 'cloud_off',
      title: 'Funciona sin internet',
      detail: 'La app de escritorio trabaja sobre una base local. Internet solo sincroniza y publica.'
    },
    {
      icon: 'verified_user',
      title: 'Nada llega al cliente sin aprobación',
      detail: 'La app de clientes lee solo copias congeladas en estado PUBLICADO, nunca el borrador.'
    },
    {
      icon: 'widgets',
      title: 'Módulos separados por área',
      detail: 'Cada módulo tiene sus tablas, servicios y pantallas. Se comunica por IDs y eventos.'
    },
    {
      icon: 'history',
      title: 'Todo queda registrado',
      detail: 'Quién creó, cambió, aprobó, publicó o anuló, cuándo y desde qué dispositivo.'
    },
    {
      icon: 'restore',
      title: 'Nada se borra de verdad',
      detail: 'Se anula o archiva. Un documento aprobado no se edita: se crea una nueva versión.'
    },
    {
      icon: 'tune',
      title: 'Parámetros tributarios configurables',
      detail: 'IGV, detracciones, SENCICO, UIT, series y tipo de cambio viven en configuración.'
    }
  ];

  readonly catalogs = [
    { icon: 'receipt_long', title: 'Detracciones', detail: 'Código, porcentaje y monto mínimo.' },
    { icon: 'confirmation_number', title: 'Series de comprobantes', detail: 'Boleta y factura electrónica.' },
    { icon: 'currency_exchange', title: 'Monedas y tipo de cambio', detail: 'PEN/USD y cotización diaria.' }
  ];

  async ngOnInit(): Promise<void> {
    try {
      const [parametros, empresa] = await Promise.all([
        this.settings.getParametros(),
        this.settings.getEmpresa()
      ]);
      if (parametros) this.apply(parametros);
      if (empresa) this.notificacionesEmail.set(!!empresa.notificaciones_email_habilitadas);
    } catch (e) {
      this.error.set(errorText(e, 'No se pudieron cargar los parámetros.'));
    } finally {
      this.loading.set(false);
    }
  }

  async toggleNotificacionesEmail(): Promise<void> {
    const next = !this.notificacionesEmail();
    this.savingNotificaciones.set(true);
    this.notificacionesError.set(null);
    this.notificacionesSaved.set(false);
    try {
      await this.settings.setNotificacionesEmail(next);
      this.notificacionesEmail.set(next);
      this.notificacionesSaved.set(true);
    } catch (e) {
      this.notificacionesError.set(errorText(e, 'No se pudo actualizar la preferencia de correo.'));
    } finally {
      this.savingNotificaciones.set(false);
    }
  }

  async save(): Promise<void> {
    this.saving.set(true);
    this.error.set(null);
    this.saved.set(false);

    const draft: ParametrosDraft = {
      igv_tasa: this.igvPct / 100,
      uit_valor: this.uitValor,
      sencico_tasa: this.sencicoPct / 100,
      limite_aprobacion_gerencia: this.limiteGerencia,
      limite_aprobacion_admin: this.limiteAdmin,
      limite_aprobacion_coordinador: this.limiteCoordinador,
      moneda_base: this.monedaBase,
      vigente_desde: this.vigenteDesde
    };

    try {
      await this.settings.saveParametros(draft);
      this.saved.set(true);
      this.current.update(value => ({
        id: 1,
        ...draft,
        vigente_hasta: value?.vigente_hasta ?? null,
        updated_at: new Date().toISOString(),
        version: (value?.version ?? 1) + 1
      }));
    } catch (e) {
      this.error.set(errorText(e, 'No se pudieron guardar los parámetros.'));
    } finally {
      this.saving.set(false);
    }
  }

  get offlineSaved(): boolean {
    return this.saved() && !this.connectivity.online();
  }

  private apply(parametros: Parametros): void {
    this.current.set(parametros);
    this.igvPct = round(parametros.igv_tasa * 100, 4);
    this.uitValor = parametros.uit_valor;
    this.sencicoPct = round(parametros.sencico_tasa * 100, 4);
    this.limiteGerencia = parametros.limite_aprobacion_gerencia;
    this.limiteAdmin = parametros.limite_aprobacion_admin;
    this.limiteCoordinador = parametros.limite_aprobacion_coordinador;
    this.monedaBase = parametros.moneda_base;
    this.vigenteDesde = parametros.vigente_desde;
  }
}

function round(value: number, decimals: number): number {
  const factor = 10 ** decimals;
  return Math.round(value * factor) / factor;
}
