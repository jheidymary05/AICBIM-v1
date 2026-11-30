import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { LogisticaService } from '../../core/services/logistica.service';
import {
  Certificacion,
  CertificacionDraft,
  EppAlerta,
  EppDraft,
  EppEntrega,
  InsumoRefLog,
  LogCertificacionTipo,
  LogTrabajadorCategoria,
  LogTrabajadorTipo,
  ObraRefLog,
  PartidaRefLog,
  PersonalAlerta,
  TareoDetalle,
  TareoDetalleDraft,
  TareoDraft,
  TareoResumen,
  TrabajadorDraftLog,
  TrabajadorLog
} from '../../core/models/logistica.model';
import { ChipTone } from '../../core/ui/status';
import { errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type Tab = 'trabajadores' | 'tareo' | 'epp' | 'alertas';

const TAREO_LABELS: Record<string, string> = {
  BORRADOR: 'Borrador',
  EN_REVISION: 'En revisión',
  APROBADO: 'Aprobado',
  ANULADO: 'Anulado'
};

const TIPO_LABELS: Record<LogTrabajadorTipo, string> = {
  PLANILLA: 'Planilla',
  RECIBO_HONORARIOS: 'Recibo por honorarios',
  CONSTRUCCION_CIVIL: 'Construcción civil'
};

const CATEGORIA_LABELS: Record<LogTrabajadorCategoria, string> = {
  OPERARIO: 'Operario',
  OFICIAL: 'Oficial',
  PEON: 'Peón',
  OPERADOR_MAQUINARIA: 'Operador de maquinaria',
  CHOFER: 'Chofer',
  INGENIERO: 'Ingeniero',
  TECNICO: 'Técnico',
  ADMINISTRATIVO: 'Administrativo',
  OTRO: 'Otro'
};

const CERT_LABELS: Record<LogCertificacionTipo, string> = {
  TRABAJO_ALTURA: 'Trabajo en altura',
  OPERADOR_CERTIFICADO: 'Operador certificado',
  SOLDADOR: 'Soldador',
  PRIMEROS_AUXILIOS: 'Primeros auxilios',
  OTRO: 'Otro'
};

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

function emptyWorker(): TrabajadorDraftLog {
  return {
    documento: '',
    nombre: '',
    cargo: '',
    tipo: 'PLANILLA',
    categoria: 'OPERARIO',
    tarifa_diaria: 0,
    tarifa_horaria: 0,
    sctr_vencimiento: '',
    estado: 'ACTIVO',
    activo: true
  };
}

function emptyCert(trabajadorId = ''): CertificacionDraft {
  return {
    trabajador_id: trabajadorId,
    tipo: 'TRABAJO_ALTURA',
    nombre: '',
    entidad_emisora: '',
    fecha_emision: today(),
    fecha_vencimiento: '',
    observacion: ''
  };
}

function emptyTareoDetail(): TareoDetalleDraft {
  return {
    trabajador_id: '',
    partida_id: '',
    horas_normales: 8,
    horas_extra: 0,
    costo_hora: 0,
    observacion: ''
  };
}

function emptyTareo(): TareoDraft {
  return {
    obra_id: null,
    fecha: today(),
    observacion: '',
    detalles: [emptyTareoDetail()]
  };
}

function emptyEpp(): EppDraft {
  return {
    obra_id: null,
    trabajador_id: '',
    fecha: today(),
    epp: '',
    cantidad: 1,
    talla: '',
    observacion: '',
    fecha_reposicion: '',
    insumo_id: '',
    costo: 0
  };
}

@Component({
  selector: 'app-personal-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './personal-list.component.html',
  styleUrl: './personal-list.component.scss'
})
export class PersonalListComponent implements OnInit {
  private readonly service = inject(LogisticaService);
  private readonly auth = inject(AuthService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly snack = inject(MatSnackBar);

  readonly isLoading = signal(true);
  readonly dataWarning = signal<string | null>(null);
  readonly busy = signal<string | null>(null);
  readonly activeTab = signal<Tab>('trabajadores');
  readonly online = this.connectivity.online;

  readonly obras = signal<ObraRefLog[]>([]);
  readonly insumos = signal<InsumoRefLog[]>([]);
  readonly trabajadores = signal<TrabajadorLog[]>([]);
  readonly certificaciones = signal<Certificacion[]>([]);
  readonly alertas = signal<PersonalAlerta[]>([]);
  readonly epp = signal<EppEntrega[]>([]);
  readonly eppAlertas = signal<EppAlerta[]>([]);
  readonly tareos = signal<TareoResumen[]>([]);
  readonly tareoDetalle = signal<TareoDetalle[]>([]);
  readonly partidas = signal<PartidaRefLog[]>([]);

  readonly selectedTareo = signal<TareoResumen | null>(null);
  readonly selectedWorker = signal<TrabajadorLog | null>(null);
  readonly loadingDetail = signal(false);

  readonly showWorkerForm = signal(false);
  readonly showCertForm = signal(false);
  readonly showTareoForm = signal(false);
  readonly showEppForm = signal(false);

  readonly editingWorkerId = signal<string | null>(null);

  readonly canManagePersonal = computed(() =>
    this.auth.can('personal.crear') || this.auth.can('personal.editar') || this.auth.roles().includes('GER')
  );
  readonly canManageTareo = computed(() =>
    this.auth.can('tareo.crear') || this.auth.can('tareo.editar') || this.auth.roles().includes('GER')
  );
  readonly canApprove = computed(() => this.auth.canAccessApprovals());

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'trabajadores', label: 'Trabajadores', icon: 'groups' },
    { key: 'tareo', label: 'Tareas y jornadas', icon: 'today' },
    { key: 'epp', label: 'EPP', icon: 'health_and_safety' },
    { key: 'alertas', label: 'Alertas', icon: 'notification_important' }
  ];

  readonly tiposTrabajador = Object.keys(TIPO_LABELS) as LogTrabajadorTipo[];
  readonly categorias = Object.keys(CATEGORIA_LABELS) as LogTrabajadorCategoria[];
  readonly tiposCertificacion = Object.keys(CERT_LABELS) as LogCertificacionTipo[];
  readonly tipoLabels = TIPO_LABELS;
  readonly categoriaLabels = CATEGORIA_LABELS;
  readonly certLabels = CERT_LABELS;
  readonly tareoLabels = TAREO_LABELS;

  workerForm: TrabajadorDraftLog = emptyWorker();
  certForm: CertificacionDraft = emptyCert();
  tareoForm: TareoDraft = emptyTareo();
  eppForm: EppDraft = emptyEpp();

  readonly stats = computed(() => ({
    activos: this.trabajadores().filter(row => row.activo).length,
    operadores: this.trabajadores().filter(row => row.categoria === 'OPERADOR_MAQUINARIA' || row.es_operador).length,
    tareos: this.tareos().filter(row => row.estado === 'BORRADOR' || row.estado === 'EN_REVISION').length,
    alertas: this.alertas().filter(row => row.nivel_alerta !== 'VIGENTE').length + this.eppAlertas().filter(row => row.nivel_alerta !== 'VIGENTE').length
  }));

  async ngOnInit(): Promise<void> {
    await this.load();
  }

  async load(): Promise<void> {
    this.isLoading.set(true);
    const results = await Promise.allSettled([
      this.service.listObras(),
      this.service.listInsumos(),
      this.service.listTrabajadores(),
      this.service.listPersonalAlertas(),
      this.service.listEpp(),
      this.service.listEppAlertas(),
      this.service.listTareos()
    ]);
    const [obras, insumos, trabajadores, alertas, epp, eppAlertas, tareos] = results;

    if (obras.status === 'fulfilled') this.obras.set(obras.value);
    if (insumos.status === 'fulfilled') this.insumos.set(insumos.value);
    if (trabajadores.status === 'fulfilled') this.trabajadores.set(trabajadores.value);
    if (alertas.status === 'fulfilled') this.alertas.set(alertas.value);
    if (epp.status === 'fulfilled') this.epp.set(epp.value);
    if (eppAlertas.status === 'fulfilled') this.eppAlertas.set(eppAlertas.value);
    if (tareos.status === 'fulfilled') this.tareos.set(tareos.value);

    const failed = results.filter(result => result.status === 'rejected');
    this.dataWarning.set(failed.length
      ? errorText((failed[0] as PromiseRejectedResult).reason, 'Algunas secciones no se pudieron cargar.')
      : null);
    this.isLoading.set(false);
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  openWorkerForm(worker?: TrabajadorLog): void {
    if (worker) {
      this.editingWorkerId.set(worker.id);
      this.workerForm = {
        documento: worker.documento ?? '',
        nombre: worker.nombre,
        cargo: worker.cargo ?? '',
        tipo: worker.tipo,
        categoria: (worker.categoria ?? 'OPERARIO') as LogTrabajadorCategoria,
        tarifa_diaria: Number(worker.tarifa_diaria ?? 0),
        tarifa_horaria: Number(worker.tarifa_horaria ?? 0),
        sctr_vencimiento: worker.sctr_vencimiento ?? '',
        estado: worker.estado,
        activo: worker.activo
      };
    } else {
      this.editingWorkerId.set(null);
      this.workerForm = emptyWorker();
    }
    this.showWorkerForm.set(true);
  }

  async saveWorker(): Promise<void> {
    this.busy.set('worker-save');
    try {
      await this.service.saveTrabajador(this.workerForm, this.editingWorkerId() ?? undefined);
      this.showWorkerForm.set(false);
      await this.load();
      this.snack.open('Trabajador guardado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar el trabajador.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openWorker(worker: TrabajadorLog): Promise<void> {
    this.selectedWorker.set(worker);
    this.certForm = emptyCert(worker.id);
    this.loadingDetail.set(true);
    try {
      this.certificaciones.set(await this.service.listCertificaciones(worker.id));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudieron cargar las certificaciones.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.loadingDetail.set(false);
    }
  }

  openCertForm(): void {
    const worker = this.selectedWorker();
    if (!worker) return;
    this.certForm = emptyCert(worker.id);
    this.showCertForm.set(true);
  }

  async createCert(): Promise<void> {
    this.busy.set('cert-create');
    try {
      await this.service.createCertificacion(this.certForm);
      this.showCertForm.set(false);
      const worker = this.selectedWorker();
      if (worker) this.certificaciones.set(await this.service.listCertificaciones(worker.id));
      await this.load();
      this.snack.open('Certificación registrada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la certificación.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openTareoForm(): void {
    this.tareoForm = emptyTareo();
    this.tareoForm.obra_id = this.obras()[0]?.id ?? null;
    this.partidas.set([]);
    if (this.tareoForm.obra_id) void this.loadPartidas(this.tareoForm.obra_id);
    this.showTareoForm.set(true);
  }

  async loadPartidas(obraId: number): Promise<void> {
    try {
      this.partidas.set(await this.service.listPartidas(obraId));
    } catch {
      this.partidas.set([]);
    }
  }

  onTareoObraChange(): void {
    if (this.tareoForm.obra_id) void this.loadPartidas(this.tareoForm.obra_id);
    else this.partidas.set([]);
  }

  addTareoRow(): void {
    this.tareoForm.detalles = [...this.tareoForm.detalles, emptyTareoDetail()];
  }

  removeTareoRow(index: number): void {
    if (this.tareoForm.detalles.length === 1) return;
    this.tareoForm.detalles = this.tareoForm.detalles.filter((_, i) => i !== index);
  }

  async createTareo(): Promise<void> {
    this.busy.set('tareo-create');
    try {
      const id = await this.service.createTareo(this.tareoForm, this.trabajadores());
      this.showTareoForm.set(false);
      await this.load();
      const row = this.tareos().find(item => item.id === id);
      if (row) await this.openTareo(row);
      this.snack.open('Tarea guardada. Puedes enviarla a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar la tarea.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openTareo(row: TareoResumen): Promise<void> {
    this.selectedTareo.set(row);
    this.loadingDetail.set(true);
    try {
      this.tareoDetalle.set(await this.service.listTareoDetalle(row.id));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cargar el detalle de la tarea.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.loadingDetail.set(false);
    }
  }

  async enviarTareo(row: TareoResumen): Promise<void> {
    this.busy.set(`tareo-send-${row.id}`);
    try {
      await this.service.enviarTareo(row.id);
      await this.load();
      if (this.selectedTareo()?.id === row.id) await this.openTareo(row);
      this.snack.open('Tarea enviada a aprobación.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar la tarea.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async anularTareo(row: TareoResumen): Promise<void> {
    this.busy.set(`tareo-void-${row.id}`);
    try {
      await this.service.anularTareo(row);
      await this.load();
      this.snack.open('Tarea anulada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo anular la tarea.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openEppForm(): void {
    this.eppForm = emptyEpp();
    this.eppForm.obra_id = this.obras()[0]?.id ?? null;
    this.showEppForm.set(true);
  }

  async createEpp(): Promise<void> {
    this.busy.set('epp-create');
    try {
      await this.service.createEpp(this.eppForm);
      this.showEppForm.set(false);
      await this.load();
      this.snack.open('Entrega de EPP registrada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la entrega de EPP.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 2
    }).format(Number(value ?? 0));
  }

  number(value: number | null | undefined, digits = 2): string {
    return new Intl.NumberFormat('es-PE', { maximumFractionDigits: digits }).format(Number(value ?? 0));
  }

  date(value: string | null | undefined): string {
    if (!value) return '—';
    const parsed = new Date(`${value}T00:00:00`);
    return Number.isNaN(parsed.getTime()) ? value : parsed.toLocaleDateString('es-PE');
  }

  tareoTone(estado: string): ChipTone {
    switch (estado) {
      case 'APROBADO': return 'ok';
      case 'EN_REVISION': return 'warn';
      case 'ANULADO': return 'bad';
      default: return 'neutral';
    }
  }

  alertTone(nivel: string): ChipTone {
    if (nivel === 'VENCIDO' || nivel === 'CRITICO') return 'bad';
    if (nivel === 'ALTO' || nivel === 'MEDIO') return 'warn';
    return 'ok';
  }
}
