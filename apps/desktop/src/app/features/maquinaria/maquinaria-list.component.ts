import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { Router } from '@angular/router';
import { AuthService } from '../../core/services/auth.service';
import { MaquinariaService } from '../../core/services/maquinaria.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import {
  AlquilerFacturable,
  CalendarioEquipo,
  ClienteRef,
  DocumentoAlerta,
  EquipoDraft,
  EquipoEstado,
  EquipoPropiedad,
  FacturaAlquiler,
  FlotaResumen,
  MantenimientoAlerta,
  TipoMedidor,
  ValorizacionAlquiler
} from '../../core/models/maquinaria.model';
import { ChipTone } from '../../core/ui/status';
import { errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type Tab = 'flota' | 'calendario' | 'alquileres';
type Filter = 'todos' | 'disponible' | 'asignado' | 'mantenimiento' | 'alerta';

const ESTADO_LABELS: Record<EquipoEstado, string> = {
  DISPONIBLE: 'Disponible',
  ASIGNADO: 'Asignado',
  AVERIADO: 'Averiado',
  EN_MANTENIMIENTO: 'En mantenimiento',
  FUERA_SERVICIO: 'Fuera de servicio',
  DE_BAJA: 'De baja'
};

const ESTADO_TONES: Record<EquipoEstado, ChipTone> = {
  DISPONIBLE: 'ok',
  ASIGNADO: 'teal',
  AVERIADO: 'bad',
  EN_MANTENIMIENTO: 'warn',
  FUERA_SERVICIO: 'bad',
  DE_BAJA: 'neutral'
};

const PROPIEDAD_LABELS: Record<EquipoPropiedad, string> = {
  PROPIO: 'Propio',
  ALQUILADO_A_TERCERO: 'Alquilado a tercero',
  ALQUILADO_DE_TERCERO: 'Alquilado de tercero'
};

const MODALIDAD_LABELS: Record<string, string> = {
  INTERNA: 'Interna',
  ALQUILER_TERCERO: 'Alquiler a tercero',
  ALQUILER_RECIBIDO: 'Alquiler recibido'
};

function dateToday(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

function monthStart(): string {
  const date = new Date();
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-01`;
}

function monthEnd(): string {
  const date = new Date();
  const end = new Date(date.getFullYear(), date.getMonth() + 1, 0);
  return `${end.getFullYear()}-${String(end.getMonth() + 1).padStart(2, '0')}-${String(end.getDate()).padStart(2, '0')}`;
}

@Component({
  selector: 'app-maquinaria-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './maquinaria-list.component.html',
  styleUrl: './maquinaria-list.component.scss'
})
export class MaquinariaListComponent implements OnInit {
  private readonly service = inject(MaquinariaService);
  private readonly auth = inject(AuthService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly router = inject(Router);
  private readonly snack = inject(MatSnackBar);

  readonly isLoading = signal(true);
  readonly dataWarning = signal<string | null>(null);
  readonly busy = signal<string | null>(null);
  readonly activeTab = signal<Tab>('flota');
  readonly search = signal('');
  readonly filter = signal<Filter>('todos');

  readonly flota = signal<FlotaResumen[]>([]);
  readonly calendario = signal<CalendarioEquipo[]>([]);
  readonly facturables = signal<AlquilerFacturable[]>([]);
  readonly valorizaciones = signal<ValorizacionAlquiler[]>([]);
  readonly facturas = signal<FacturaAlquiler[]>([]);
  readonly clientes = signal<ClienteRef[]>([]);
  readonly alertasDocumentos = signal<DocumentoAlerta[]>([]);
  readonly alertasMantenimiento = signal<MantenimientoAlerta[]>([]);

  readonly showCreate = signal(false);
  readonly showValorizacion = signal(false);
  readonly showFactura = signal(false);
  readonly online = this.connectivity.online;

  readonly canManage = computed(() =>
    this.auth.can('maquinaria.crear') || this.auth.can('maquinaria.editar') || this.auth.roles().includes('GER')
  );
  readonly canAlquiler = computed(() =>
    this.auth.can('maquinaria.editar') || this.auth.can('finanzas.crear') || this.auth.can('finanzas.editar')
  );
  readonly canSetPrices = computed(() => this.auth.roles().includes('GER'));

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'flota', label: 'Flota', icon: 'precision_manufacturing' },
    { key: 'calendario', label: 'Disponibilidad', icon: 'calendar_month' },
    { key: 'alquileres', label: 'Alquileres', icon: 'payments' }
  ];

  readonly filters: { key: Filter; label: string }[] = [
    { key: 'todos', label: 'Toda la flota' },
    { key: 'disponible', label: 'Disponibles' },
    { key: 'asignado', label: 'Asignados' },
    { key: 'mantenimiento', label: 'Mantenimiento' },
    { key: 'alerta', label: 'Con alertas' }
  ];

  readonly estados = Object.keys(ESTADO_LABELS) as EquipoEstado[];
  readonly propiedades = Object.keys(PROPIEDAD_LABELS) as EquipoPropiedad[];
  readonly medidores: TipoMedidor[] = ['HOROMETRO', 'KILOMETRAJE', 'DIAS'];
  readonly tiposEquipo = [
    'EXCAVADORA', 'CARGADOR_FRONTAL', 'RETROEXCAVADORA', 'MOTONIVELADORA',
    'RODILLO_COMPACTADOR', 'MINICARGADOR', 'GRUA', 'CAMION', 'VOLQUETE',
    'CAMIONETA', 'FURGONETA', 'COMPRESORA', 'GENERADOR', 'MONTACARGA',
    'ANDAMIO', 'HERRAMIENTA', 'OTRO'
  ];
  readonly labels = ESTADO_LABELS;
  readonly propiedadLabels = PROPIEDAD_LABELS;
  readonly modalidadLabels = MODALIDAD_LABELS;

  equipoForm: EquipoDraft = this.emptyEquipo();
  valorizacionForm = { cliente_id: '', periodo_inicio: monthStart(), periodo_fin: monthEnd() };
  facturaForm = { valorizacion_id: '', serie: 'F001', numero: '' };

  readonly stats = computed(() => {
    const rows = this.flota();
    return {
      total: rows.length,
      disponibles: rows.filter(row => row.estado === 'DISPONIBLE').length,
      asignados: rows.filter(row => row.estado === 'ASIGNADO').length,
      mantenimiento: rows.filter(row => row.estado === 'EN_MANTENIMIENTO' || row.estado === 'AVERIADO').length,
      alertas: rows.filter(row => this.hasAlert(row)).length,
      horas: rows.reduce((sum, row) => sum + Number(row.horas_mes ?? 0), 0),
      costo: rows.reduce((sum, row) => sum + Number(row.costo_mes ?? 0), 0)
    };
  });

  readonly visible = computed(() => {
    const query = this.search().trim().toLowerCase();
    return this.flota().filter(row => {
      if (this.filter() === 'disponible' && row.estado !== 'DISPONIBLE') return false;
      if (this.filter() === 'asignado' && row.estado !== 'ASIGNADO') return false;
      if (this.filter() === 'mantenimiento' && row.estado !== 'EN_MANTENIMIENTO' && row.estado !== 'AVERIADO') return false;
      if (this.filter() === 'alerta' && !this.hasAlert(row)) return false;
      if (!query) return true;
      return [row.codigo_interno, row.codigo, row.nombre, row.marca, row.modelo, row.placa, row.obra_actual, row.cliente_actual]
        .some(value => (value ?? '').toLowerCase().includes(query));
    });
  });

  readonly proximasSalidas = computed(() => {
    const today = dateToday();
    return this.calendario()
      .filter(row => row.fecha_fin >= today && row.estado === 'ACTIVA')
      .slice(0, 12);
  });

  async ngOnInit(): Promise<void> {
    await this.load();
  }

  async load(): Promise<void> {
    this.isLoading.set(true);
    const results = await Promise.allSettled([
      this.service.listFlota(),
      this.service.listCalendario(),
      this.service.listAlquilerFacturable(),
      this.service.listValorizacionesAlquiler(),
      this.service.listFacturasAlquiler(),
      this.service.listClientes(),
      this.service.listDocumentoAlertas(),
      this.service.listMantenimientoAlertas()
    ]);
    const [flota, calendario, facturables, valorizaciones, facturas, clientes, docs, mant] = results;

    if (flota.status === 'fulfilled') this.flota.set(flota.value);
    if (calendario.status === 'fulfilled') this.calendario.set(calendario.value);
    if (facturables.status === 'fulfilled') this.facturables.set(facturables.value);
    if (valorizaciones.status === 'fulfilled') this.valorizaciones.set(valorizaciones.value);
    if (facturas.status === 'fulfilled') this.facturas.set(facturas.value);
    if (clientes.status === 'fulfilled') this.clientes.set(clientes.value);
    if (docs.status === 'fulfilled') this.alertasDocumentos.set(docs.value);
    if (mant.status === 'fulfilled') this.alertasMantenimiento.set(mant.value);

    const failed = results.filter(result => result.status === 'rejected');
    this.dataWarning.set(failed.length
      ? errorText((failed[0] as PromiseRejectedResult).reason, 'Algunas secciones no se pudieron cargar.')
      : null);
    this.isLoading.set(false);
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  label(estado: EquipoEstado | null | undefined): string {
    return estado ? ESTADO_LABELS[estado] : 'Sin estado';
  }

  tone(estado: EquipoEstado | null | undefined): ChipTone {
    return estado ? ESTADO_TONES[estado] : 'neutral';
  }

  hasAlert(row: FlotaResumen): boolean {
    return Number(row.documentos_vencidos ?? 0) > 0 || Number(row.ordenes_abiertas ?? 0) > 0;
  }

  alertText(row: FlotaResumen): string {
    const parts: string[] = [];
    if (Number(row.documentos_vencidos ?? 0) > 0) parts.push(`${row.documentos_vencidos} doc. vencido(s)`);
    if (Number(row.ordenes_abiertas ?? 0) > 0) parts.push(`${row.ordenes_abiertas} OT abierta(s)`);
    return parts.join(' · ');
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 0
    }).format(Number(value ?? 0));
  }

  number(value: number | null | undefined, digits = 1): string {
    return new Intl.NumberFormat('es-PE', { maximumFractionDigits: digits }).format(Number(value ?? 0));
  }

  clienteLabel(cliente: ClienteRef | null | undefined): string {
    return cliente?.company_name || cliente?.full_name || 'Cliente';
  }

  open(row: FlotaResumen): void {
    void this.router.navigate(['/maquinaria', row.id]);
  }

  openCreate(): void {
    this.equipoForm = this.emptyEquipo();
    this.showCreate.set(true);
  }

  async create(): Promise<void> {
    if (!this.canSetPrices()) {
      const priceKeys = [
        'tarifa_interna_hora', 'tarifa_comercial_hora', 'tarifa_comercial_dia',
        'costo_operador_hora', 'costo_combustible_hora',
        'costo_mantenimiento_hora', 'costo_depreciacion_hora'
      ] as const;
      const values = this.equipoForm as unknown as Record<string, unknown>;
      if (priceKeys.some(key => Number(values[key] ?? 0) > 0)) {
        this.snack.open('Solo Gerencia puede fijar tarifas y costos.', 'Cerrar', { duration: 4000 });
        return;
      }
    }
    if (!this.equipoForm.codigo.trim() || !this.equipoForm.nombre.trim()) {
      this.snack.open('Completa el código y el nombre del equipo.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('create');
    try {
      const equipo = await this.service.createEquipo(this.equipoForm);
      this.snack.open('Equipo registrado.', 'Cerrar', { duration: 4000 });
      this.showCreate.set(false);
      await this.router.navigate(['/maquinaria', equipo.id]);
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el equipo.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openValorizacion(): void {
    this.valorizacionForm = { cliente_id: '', periodo_inicio: monthStart(), periodo_fin: monthEnd() };
    this.showValorizacion.set(true);
  }

  async generarValorizacion(): Promise<void> {
    if (!this.valorizacionForm.cliente_id) {
      this.snack.open('Selecciona el cliente.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (!this.valorizacionForm.periodo_inicio || !this.valorizacionForm.periodo_fin
        || this.valorizacionForm.periodo_fin < this.valorizacionForm.periodo_inicio) {
      this.snack.open('El período de la valorización no es válido.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('valorizacion');
    try {
      const id = await this.service.generarValorizacionAlquiler(
        this.valorizacionForm.cliente_id,
        this.valorizacionForm.periodo_inicio,
        this.valorizacionForm.periodo_fin
      );
      this.snack.open(`Valorización generada (#${id}).`, 'Cerrar', { duration: 4000 });
      this.showValorizacion.set(false);
      await this.load();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo generar la valorización.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openFactura(row: ValorizacionAlquiler): void {
    this.facturaForm = { valorizacion_id: String(row.id), serie: 'F001', numero: '' };
    this.showFactura.set(true);
  }

  async emitirFactura(): Promise<void> {
    if (!this.facturaForm.serie.trim() || !this.facturaForm.numero.trim()) {
      this.snack.open('Completa la serie y el número de factura.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('factura');
    try {
      const id = await this.service.emitirFacturaAlquiler(
        Number(this.facturaForm.valorizacion_id),
        this.facturaForm.serie.trim(),
        this.facturaForm.numero.trim()
      );
      this.snack.open(`Factura emitida (${id.slice(0, 8)}).`, 'Cerrar', { duration: 4000 });
      this.showFactura.set(false);
      await this.load();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo emitir la factura.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  private emptyEquipo(): EquipoDraft {
    return {
      codigo: '',
      codigo_interno: '',
      nombre: '',
      tipo: '',
      clase: '',
      marca: '',
      modelo: '',
      anio: null,
      serie_chasis: '',
      placa: '',
      propiedad: 'PROPIO',
      proveedor_id: '',
      valor_adquisicion: 0,
      vida_util: null,
      tipo_medidor: 'HOROMETRO',
      lectura_actual: 0,
      tarifa_interna_hora: 0,
      tarifa_comercial_hora: 0,
      tarifa_comercial_dia: 0,
      costo_operador_hora: 0,
      costo_combustible_hora: 0,
      costo_mantenimiento_hora: 0,
      costo_depreciacion_hora: 0,
      estado: 'DISPONIBLE',
      activo: true
    };
  }
}
