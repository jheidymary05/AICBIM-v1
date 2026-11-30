import { DatePipe, DecimalPipe } from '@angular/common';
import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatDialog } from '@angular/material/dialog';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ObrasService } from '../../core/services/obras.service';
import { ComplementosService } from '../../core/services/complementos.service';
import { DocumentViewerService } from '../../core/services/document-viewer.service';
import { DocumentViewerComponent } from '../../shared/document-viewer.component';
import {
  ActaObra,
  LicenciaObra,
  LicenciaObraDraft,
  LiquidacionObra,
  LiquidacionObraDraft,
  ObservacionRecepcion,
  ProveedorRefComplemento,
  Subcontrato,
  SubcontratoDraft,
  SubcontratoPartidaDraft,
  SubcontratoValorizacion,
  SubcontratoValorizacionDraft
} from '../../core/models/complementos.model';
import {
  CharlaSsoma,
  Cronograma,
  CronogramaActividad,
  CronogramaDraft,
  CuadernoAsiento,
  CuadernoDraft,
  CuadernoTipo,
  DocumentoObra,
  DocumentoObraTipo,
  IncidenteSsoma,
  IncidenteSsomaGravedad,
  IncidenteSsomaTipo,
  InspeccionSsoma,
  NoConformidad,
  ObraDraft,
  ObraEstado,
  ObraResumen,
  ParteDiario,
  ParteDraft,
  PartePartidaDraft,
  PartidaImportada,
  Presupuesto,
  PresupuestoEstado,
  PresupuestoPartida,
  PresupuestoTipo,
  ProtocoloCalidad,
  Requerimiento,
  RequerimientoDraft,
  RequerimientoPrioridad,
  Valorizacion,
  ValorizacionDraft
} from '../../core/models/obras.model';
import { StaffProfile } from '../../core/models/staff.model';
import { ChipTone } from '../../core/ui/status';
import { clampPercent, errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { parsePresupuestoExcel } from './presupuesto-excel';

type Tab = 'resumen' | 'presupuesto' | 'cronograma' | 'cuaderno' | 'partes' | 'valorizaciones' | 'calidad' | 'ssoma' | 'requerimientos' | 'documentos' | 'subcontratos' | 'cierre';

interface SummaryForm {
  title: string;
  residente_id: string;
  supervisor_externo: string;
  fecha_inicio: string;
  fecha_fin: string;
  plazo_dias: number | null;
  monto_contrato: number | null;
  fecha_entrega_terreno: string;
  estado: ObraEstado;
}

const ESTADO_LABELS: Record<string, string> = {
  PLANIFICADO: 'Planificada',
  EN_EJECUCION: 'En ejecución',
  EN_REVISION: 'En revisión',
  PAUSADO: 'Pausada',
  CERRADO: 'Cerrada',
  CANCELADO: 'Cancelada',
  BORRADOR: 'Borrador',
  OBSERVADO: 'Observado',
  CONGELADO: 'Congelado',
  PUBLICADO: 'Publicado',
  ANULADO: 'Anulado',
  ENVIADO: 'Enviado',
  APROBADO: 'Aprobado',
  ATENDIDO: 'Atendido',
  ABIERTA: 'Abierta',
  ABIERTO: 'Abierto',
  EN_TRATAMIENTO: 'En tratamiento',
  INVESTIGACION: 'Investigación',
  CERRADA: 'Cerrada',
  CERRADO_CALIDAD: 'Cerrado',
  PENDIENTE: 'Pendiente',
  EN_PROCESO: 'En proceso',
  CONFORME: 'Conforme',
  NO_CONFORME: 'No conforme',
  BAJA: 'Baja',
  MEDIA: 'Media',
  ALTA: 'Alta',
  URGENTE: 'Urgente'
};

const ESTADO_TONES: Record<string, ChipTone> = {
  PLANIFICADO: 'neutral',
  EN_EJECUCION: 'teal',
  EN_REVISION: 'warn',
  PAUSADO: 'warn',
  CERRADO: 'ok',
  CANCELADO: 'bad',
  BORRADOR: 'neutral',
  OBSERVADO: 'warn',
  CONGELADO: 'navy',
  PUBLICADO: 'ok',
  ANULADO: 'bad',
  ENVIADO: 'warn',
  APROBADO: 'ok',
  ATENDIDO: 'ok',
  ABIERTA: 'bad',
  ABIERTO: 'bad',
  EN_TRATAMIENTO: 'warn',
  INVESTIGACION: 'warn',
  CERRADA: 'ok',
  PENDIENTE: 'neutral',
  EN_PROCESO: 'teal',
  CONFORME: 'ok',
  NO_CONFORME: 'bad',
  BAJA: 'neutral',
  MEDIA: 'warn',
  ALTA: 'bad',
  URGENTE: 'bad'
};

const CUADERNO_TIPOS: Record<CuadernoTipo, string> = {
  NOTA: 'Nota',
  INSTRUCCION: 'Instrucción',
  OCURRENCIA: 'Ocurrencia',
  LLUVIA: 'Lluvia',
  PARALIZACION: 'Paralización',
  OTRO: 'Otro'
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
  selector: 'app-obra-detail',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent, DecimalPipe, DatePipe],
  templateUrl: './obra-detail.component.html',
  styleUrl: './obra-detail.component.scss'
})
export class ObraDetailComponent implements OnInit {
  private readonly route = inject(ActivatedRoute);
  private readonly snack = inject(MatSnackBar);
  private readonly dialog = inject(MatDialog);
  private readonly auth = inject(AuthService);
  private readonly obrasService = inject(ObrasService);
  private readonly complementos = inject(ComplementosService);
  private readonly documentViewer = inject(DocumentViewerService);

  readonly obraId = Number(this.route.snapshot.paramMap.get('id'));

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'resumen', label: 'Resumen', icon: 'dashboard' },
    { key: 'presupuesto', label: 'Presupuesto', icon: 'calculate' },
    { key: 'cronograma', label: 'Cronograma', icon: 'timeline' },
    { key: 'cuaderno', label: 'Cuaderno', icon: 'menu_book' },
    { key: 'partes', label: 'Partes diarios', icon: 'assignment' },
    { key: 'valorizaciones', label: 'Valorizaciones', icon: 'payments' },
    { key: 'calidad', label: 'Calidad', icon: 'verified' },
    { key: 'ssoma', label: 'SSOMA', icon: 'health_and_safety' },
    { key: 'requerimientos', label: 'Requerimientos', icon: 'inventory_2' },
    { key: 'documentos', label: 'Documentos', icon: 'folder' },
    { key: 'subcontratos', label: 'Subcontratos', icon: 'handshake' },
    { key: 'cierre', label: 'Cierre', icon: 'task_alt' }
  ];

  readonly estados = ['PLANIFICADO', 'EN_EJECUCION', 'EN_REVISION', 'PAUSADO', 'CERRADO', 'CANCELADO'] as ObraEstado[];
  readonly cuadernoTipos = Object.keys(CUADERNO_TIPOS) as CuadernoTipo[];
  readonly prioridades: RequerimientoPrioridad[] = ['BAJA', 'MEDIA', 'ALTA', 'URGENTE'];
  readonly documentoTipos: DocumentoObraTipo[] = ['PLANO', 'CONTRATO', 'CERTIFICADO', 'INFORME', 'ACTA', 'OTRO'];
  readonly incidenteTipos: IncidenteSsomaTipo[] = ['ACCIDENTE', 'INCIDENTE', 'CASI_ACCIDENTE'];
  readonly gravedades: IncidenteSsomaGravedad[] = ['LEVE', 'MODERADA', 'GRAVE', 'FATAL'];
  readonly labels = ESTADO_LABELS;
  readonly cuadernoLabels = CUADERNO_TIPOS;

  readonly permission = {
    canEdit: computed(() => this.auth.can('ejecucion.editar') || this.auth.can('ejecucion.crear')),
    canBudget: computed(() => this.auth.can('presupuesto.editar')),
    canValorizar: computed(() => this.auth.can('valorizacion.crear') || this.auth.can('valorizacion.editar')),
    canCalidad: computed(() =>
      this.auth.can('ejecucion.crear') || this.auth.can('ejecucion.editar')
      || this.auth.can('presupuesto.editar') || this.auth.can('personal.editar')
    ),
    canSsoma: computed(() =>
      this.auth.can('ejecucion.crear') || this.auth.can('ejecucion.editar')
      || this.auth.can('personal.crear') || this.auth.can('personal.editar')
    ),
    canRequerimiento: computed(() =>
      this.auth.can('logistica.crear') || this.auth.can('ejecucion.crear') || this.auth.can('presupuesto.editar')
    )
  };

  readonly isLoading = signal(true);
  readonly loadingError = signal<string | null>(null);
  readonly dataWarning = signal<string | null>(null);
  readonly busy = signal<string | null>(null);
  readonly activeTab = signal<Tab>('resumen');

  readonly obra = signal<ObraResumen | null>(null);
  readonly staff = signal<StaffProfile[]>([]);
  readonly presupuestos = signal<Presupuesto[]>([]);
  readonly selectedPresupuestoId = signal<string | null>(null);
  readonly partidas = signal<PresupuestoPartida[]>([]);
  readonly cronogramas = signal<Cronograma[]>([]);
  readonly selectedCronogramaId = signal<string | null>(null);
  readonly actividades = signal<CronogramaActividad[]>([]);
  readonly asientos = signal<CuadernoAsiento[]>([]);
  readonly partes = signal<ParteDiario[]>([]);
  readonly selectedParteId = signal<string | null>(null);
  readonly valorizaciones = signal<Valorizacion[]>([]);
  readonly selectedValorizacionId = signal<number | null>(null);
  readonly protocolos = signal<ProtocoloCalidad[]>([]);
  readonly noConformidades = signal<NoConformidad[]>([]);
  readonly charlas = signal<CharlaSsoma[]>([]);
  readonly inspecciones = signal<InspeccionSsoma[]>([]);
  readonly incidentes = signal<IncidenteSsoma[]>([]);
  readonly requerimientos = signal<Requerimiento[]>([]);
  readonly documentos = signal<DocumentoObra[]>([]);
  readonly licencias = signal<LicenciaObra[]>([]);
  readonly subcontratos = signal<Subcontrato[]>([]);
  readonly proveedores = signal<ProveedorRefComplemento[]>([]);
  readonly actas = signal<ActaObra[]>([]);
  readonly liquidacion = signal<LiquidacionObra | null>(null);

  readonly selectedSubcontratoId = signal<string | null>(null);
  readonly selectedValorizacionSubId = signal<number | null>(null);
  readonly selectedSubcontrato = computed(() =>
    this.subcontratos().find(row => row.id === this.selectedSubcontratoId()) ?? this.subcontratos()[0] ?? null
  );
  readonly selectedValorizacionSub = computed(() =>
    this.selectedSubcontrato()?.valorizaciones?.find(row => row.id === this.selectedValorizacionSubId())
    ?? this.selectedSubcontrato()?.valorizaciones?.[0]
    ?? null
  );
  readonly showLicenciaForm = signal(false);
  readonly showSubcontratoForm = signal(false);
  readonly showValorizacionSubForm = signal(false);
  readonly showPartidaSubForm = signal(false);
  readonly showActaForm = signal(false);
  readonly showObservacionForm = signal(false);
  readonly showLiquidacionForm = signal(false);

  readonly canManageLicencias = computed(() => this.auth.can('licencia.crear') || this.auth.can('licencia.editar'));
  readonly canManageSubcontratos = computed(() => this.auth.can('subcontrato.crear') || this.auth.can('subcontrato.editar'));
  readonly canManageCierre = computed(() => this.auth.can('cierre.crear') || this.auth.can('cierre.editar'));
  readonly canApprove = computed(() => this.auth.roles().includes('GER'));

  summary: SummaryForm = this.emptySummary();

  readonly activePresupuesto = computed(() => {
    const selected = this.selectedPresupuestoId();
    const rows = this.presupuestos();
    return rows.find(row => row.id === selected) ?? rows[0] ?? null;
  });

  readonly activePresupuestoId = computed(() => this.activePresupuesto()?.id ?? null);

  readonly activeCronograma = computed(() =>
    this.cronogramas().find(row => row.id === this.selectedCronogramaId()) ?? this.cronogramas()[0] ?? null
  );

  readonly activeCronogramaNombre = computed(() => this.activeCronograma()?.nombre ?? '');

  readonly activeParte = computed(() =>
    this.partes().find(row => row.id === this.selectedParteId()) ?? this.partes()[0] ?? null
  );

  readonly partidasDisponibles = computed(() => this.partidas().filter(row => !row.es_titulo));

  readonly avanceFisico = computed(() => clampPercent(this.obra()?.progress));

  readonly ejecutado = computed(() => {
    const total = Number(this.obra()?.presupuesto_total ?? 0);
    const valorizado = Number(this.obra()?.monto_valorizado ?? 0);
    return total > 0 ? Math.round(Math.min(100, Math.max(0, valorizado / total * 100))) : 0;
  });

  readonly costoDirecto = computed(() =>
    this.partidas().reduce((sum, row) => sum + Number(row.parcial ?? 0), 0)
  );

  readonly metradoParte = computed(() =>
    (this.activeParte()?.partidas ?? []).reduce((sum, row) => sum + Number(row.metrado_ejecutado ?? 0), 0)
  );

  // Formularios
  readonly showAsientoForm = signal(false);
  readonly showParteForm = signal(false);
  readonly showCronogramaForm = signal(false);
  readonly showValorizacionForm = signal(false);
  readonly showProtocoloForm = signal(false);
  readonly showNcForm = signal(false);
  readonly showCharlaForm = signal(false);
  readonly showInspeccionForm = signal(false);
  readonly showIncidenteForm = signal(false);
  readonly showReqForm = signal(false);

  readonly importFileName = signal('');
  readonly importRows = signal<PartidaImportada[]>([]);
  readonly importing = signal(false);
  budgetTipo: PresupuestoTipo = 'CONTRACTUAL';
  budgetGg = 10;
  budgetUtilidad = 10;
  budgetIgv = 18;

  cronogramaForm: CronogramaDraft = this.emptyCronograma();
  asientoForm: CuadernoDraft = this.emptyAsiento();
  parteForm: ParteDraft = this.emptyParte();
  partePartidaForm: PartePartidaDraft = this.emptyPartePartida();
  valorizacionForm: ValorizacionDraft = this.emptyValorizacion();
  protocoloForm = { codigo: '', nombre: '', fecha: dateToday(), estado: 'PENDIENTE', observacion: '' };
  ncForm = { descripcion: '', fecha: dateToday(), estado: 'ABIERTA', accion_correctiva: '' };
  charlaForm = { fecha: dateToday(), tema: '', expositor: '', duracion_min: 5, observacion: '' };
  inspeccionForm = { fecha: dateToday(), tipo: 'INSPECCION', area: '', hallazgos: '', estado: 'ABIERTA', responsable: '' };
  incidenteForm = { fecha: dateToday(), tipo: 'INCIDENTE', descripcion: '', gravedad: 'LEVE', estado: 'ABIERTO', accion_correctiva: '' };
  reqForm: RequerimientoDraft = this.emptyRequerimiento();
  licenciaForm: LicenciaObraDraft = this.emptyLicencia();
  subcontratoForm: SubcontratoDraft = this.emptySubcontrato();
  partidaSubForm: SubcontratoPartidaDraft = { partida_id: null, descripcion: '', unidad: '', metrado: 0, precio_unitario: 0, orden: 1 };
  valorizacionSubForm: SubcontratoValorizacionDraft = this.emptyValorizacionSub();
  valorizacionPartidaForm = { subcontrato_partida_id: '', metrado_periodo: 0 };
  actaForm = { tipo: 'ACTA_TERMINACION' as ActaObra['tipo'], fecha: dateToday(), descripcion: '', file: null as File | null };
  observacionForm = { descripcion: '', ubicacion: '', responsable_id: '', fecha_compromiso: '' };
  liquidacionForm: LiquidacionObraDraft = this.emptyLiquidacion();
  licenciaFile: File | null = null;

  documentTipo: DocumentoObraTipo = 'OTRO';
  documentNombre = '';
  documentDescripcion = '';
  documentFile = signal<File | null>(null);
  uploading = signal(false);

  async ngOnInit(): Promise<void> {
    if (!Number.isFinite(this.obraId) || this.obraId <= 0) {
      this.loadingError.set('La obra solicitada no es válida.');
      this.isLoading.set(false);
      return;
    }
    const tab = this.route.snapshot.queryParamMap.get('tab');
    if (tab && this.tabs.some(item => item.key === tab)) this.activeTab.set(tab as Tab);

    try {
      const obra = await this.obrasService.getObra(this.obraId);
      this.obra.set(obra);
      this.summary = this.summaryFrom(obra);
    } catch (error) {
      this.loadingError.set(errorText(error, 'No se pudo cargar la obra.'));
      this.isLoading.set(false);
      return;
    }

    const results = await Promise.allSettled([
      this.obrasService.listStaff(),
      this.obrasService.listPresupuestos(this.obraId),
      this.obrasService.listCronogramas(this.obraId),
      this.obrasService.listCuaderno(this.obraId),
      this.obrasService.listPartes(this.obraId),
      this.obrasService.listValorizaciones(this.obraId),
      this.obrasService.listProtocolos(this.obraId),
      this.obrasService.listNoConformidades(this.obraId),
      this.obrasService.listCharlas(this.obraId),
      this.obrasService.listInspecciones(this.obraId),
      this.obrasService.listIncidentes(this.obraId),
      this.obrasService.listRequerimientos(this.obraId),
      this.obrasService.listDocumentos(this.obraId)
    ]);

    const [staff, presupuestos, cronogramas, asientos, partes, valorizaciones, protocolos, nc, charlas, inspecciones, incidentes, requerimientos, documentos] = results;
    if (staff.status === 'fulfilled') this.staff.set(staff.value);
    if (presupuestos.status === 'fulfilled') {
      this.presupuestos.set(presupuestos.value);
      this.selectedPresupuestoId.set(presupuestos.value[0]?.id ?? null);
    }
    if (cronogramas.status === 'fulfilled') {
      this.cronogramas.set(cronogramas.value);
      this.selectedCronogramaId.set(cronogramas.value[0]?.id ?? null);
      if (cronogramas.value[0]) void this.loadActividades(cronogramas.value[0].id);
    }
    if (asientos.status === 'fulfilled') this.asientos.set(asientos.value);
    if (partes.status === 'fulfilled') {
      this.partes.set(partes.value);
      this.selectedParteId.set(partes.value[0]?.id ?? null);
    }
    if (valorizaciones.status === 'fulfilled') this.valorizaciones.set(valorizaciones.value);
    if (protocolos.status === 'fulfilled') this.protocolos.set(protocolos.value);
    if (nc.status === 'fulfilled') this.noConformidades.set(nc.value);
    if (charlas.status === 'fulfilled') this.charlas.set(charlas.value);
    if (inspecciones.status === 'fulfilled') this.inspecciones.set(inspecciones.value);
    if (incidentes.status === 'fulfilled') this.incidentes.set(incidentes.value);
    if (requerimientos.status === 'fulfilled') this.requerimientos.set(requerimientos.value);
    if (documentos.status === 'fulfilled') this.documentos.set(documentos.value);

    if (results.some(result => result.status === 'rejected')) {
      this.dataWarning.set('Algunas secciones no se pudieron cargar. Revisa la conexión o vuelve a intentarlo.');
    }

    const presupuesto = this.activePresupuesto();
    this.syncBudgetPercentages(presupuesto);
    if (presupuesto) await this.loadPartidas(presupuesto.id);
    await this.loadComplementos();
    this.isLoading.set(false);
  }

  private async loadComplementos(): Promise<void> {
    const [licencias, subcontratos, proveedores, actas, liquidacion] = await Promise.allSettled([
      this.complementos.listLicencias(this.obraId),
      this.complementos.listSubcontratos(this.obraId),
      this.complementos.listProveedores(),
      this.complementos.listActas(this.obraId),
      this.complementos.getLiquidacion(this.obraId)
    ]);
    if (licencias.status === 'fulfilled') this.licencias.set(licencias.value);
    if (subcontratos.status === 'fulfilled') {
      this.subcontratos.set(subcontratos.value);
      if (!this.selectedSubcontratoId() && subcontratos.value[0]) this.selectedSubcontratoId.set(subcontratos.value[0].id);
    }
    if (proveedores.status === 'fulfilled') this.proveedores.set(proveedores.value);
    if (actas.status === 'fulfilled') this.actas.set(actas.value);
    if (liquidacion.status === 'fulfilled') {
      this.liquidacion.set(liquidacion.value);
      if (liquidacion.value) this.liquidacionForm = this.liquidacionFrom(liquidacion.value);
    }
  }

  // ---------------------------------------------------------------------------
  // Navegación y permisos
  // ---------------------------------------------------------------------------

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  label(value: string | null | undefined): string {
    if (!value) return 'Sin estado';
    return ESTADO_LABELS[value] ?? value;
  }

  tone(value: string | null | undefined): ChipTone {
    if (!value) return 'neutral';
    return ESTADO_TONES[value] ?? 'neutral';
  }

  number(value: number | string | null | undefined): string {
    return Number(value ?? 0).toLocaleString('es-PE', { maximumFractionDigits: 2 });
  }

  money(value: number | string | null | undefined, currency = 'PEN'): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency,
      maximumFractionDigits: 2
    }).format(Number(value ?? 0));
  }

  pct(value: number | string | null | undefined): number {
    return clampPercent(Number(value ?? 0));
  }

  // ---------------------------------------------------------------------------
  // Resumen
  // ---------------------------------------------------------------------------

  async saveSummary(): Promise<void> {
    if (!this.obra()) return;
    if (!this.summary.title.trim()) {
      this.snack.open('El nombre de la obra es obligatorio.', 'Cerrar', { duration: 4000 });
      return;
    }

    this.busy.set('summary');
    try {
      const draft: Partial<ObraDraft> = {
        title: this.summary.title.trim(),
        residente_id: this.summary.residente_id || null,
        supervisor_externo: this.summary.supervisor_externo.trim() || null,
        fecha_inicio: this.summary.fecha_inicio || null,
        fecha_fin: this.summary.fecha_fin || null,
        plazo_dias: this.summary.plazo_dias,
        monto_contrato: this.summary.monto_contrato,
        fecha_entrega_terreno: this.summary.fecha_entrega_terreno || null,
        estado: this.summary.estado
      };
      await this.obrasService.updateObra(this.obraId, draft);
      const refreshed = await this.obrasService.getObra(this.obraId);
      this.obra.set(refreshed);
      this.summary = this.summaryFrom(refreshed);
      this.snack.open('Ficha de obra actualizada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar la ficha.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  // ---------------------------------------------------------------------------
  // Presupuesto
  // ---------------------------------------------------------------------------

  async selectPresupuesto(presupuesto: Presupuesto): Promise<void> {
    this.selectedPresupuestoId.set(presupuesto.id);
    this.syncBudgetPercentages(presupuesto);
    await this.loadPartidas(presupuesto.id);
  }

  async onBudgetFile(event: Event): Promise<void> {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    if (!file) return;

    this.importFileName.set(file.name);
    this.importRows.set([]);
    try {
      const rows = await parsePresupuestoExcel(file);
      this.importRows.set(rows);
      this.snack.open(`${rows.length} partida(s) detectada(s).`, 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo leer el Excel.'), 'Cerrar', { duration: 6000 });
    }
  }

  async importBudget(): Promise<void> {
    if (!this.permission.canBudget()) return;
    const rows = this.importRows();
    if (rows.length === 0) {
      this.snack.open('Selecciona un Excel con partidas.', 'Cerrar', { duration: 4000 });
      return;
    }

    this.importing.set(true);
    try {
      const id = await this.obrasService.importPresupuesto(this.obraId, rows, {
        tipo: this.budgetTipo,
        gg: Number(this.budgetGg) || 0,
        utilidad: Number(this.budgetUtilidad) || 0,
        igv: Number(this.budgetIgv) || 0
      });
      this.importRows.set([]);
      this.importFileName.set('');
      await this.reloadPresupuestos(id);
      await this.refreshObra();
      this.snack.open('Presupuesto importado y recalculado.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo importar el presupuesto.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.importing.set(false);
    }
  }

  async sendBudget(): Promise<void> {
    const presupuesto = this.activePresupuesto();
    if (!presupuesto) return;
    this.busy.set('send-budget');
    try {
      await this.obrasService.enviarPresupuesto(presupuesto.id, this.obraId);
      await this.reloadPresupuestos(presupuesto.id);
      this.snack.open('Presupuesto enviado a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar el presupuesto.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async updateBudgetTotals(): Promise<void> {
    const presupuesto = this.activePresupuesto();
    if (!presupuesto) return;
    this.busy.set('budget-totals');
    try {
      await this.obrasService.updatePresupuestoTotales(
        presupuesto.id,
        this.obraId,
        Number(this.budgetGg) || 0,
        Number(this.budgetUtilidad) || 0,
        Number(this.budgetIgv) || 0
      );
      await this.reloadPresupuestos(presupuesto.id);
      this.snack.open('Totales del presupuesto recalculados.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudieron actualizar los totales.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async loadPartidas(presupuestoId: string): Promise<void> {
    try {
      this.partidas.set(await this.obrasService.listPartidas(presupuestoId));
    } catch {
      this.partidas.set([]);
    }
  }

  private async reloadPresupuestos(selectId?: string): Promise<void> {
    const rows = await this.obrasService.listPresupuestos(this.obraId);
    this.presupuestos.set(rows);
    const selected = selectId ?? this.selectedPresupuestoId();
    const target = rows.find(row => row.id === selected) ?? rows[0] ?? null;
    this.selectedPresupuestoId.set(target?.id ?? null);
    this.syncBudgetPercentages(target);
    if (target) await this.loadPartidas(target.id);
  }

  private syncBudgetPercentages(presupuesto: Presupuesto | null): void {
    if (!presupuesto) return;
    this.budgetGg = Number(presupuesto.gastos_generales_pct ?? this.budgetGg);
    this.budgetUtilidad = Number(presupuesto.utilidad_pct ?? this.budgetUtilidad);
    this.budgetIgv = Number(presupuesto.igv_pct ?? this.budgetIgv);
  }

  // ---------------------------------------------------------------------------
  // Cronograma
  // ---------------------------------------------------------------------------

  async selectCronograma(cronograma: Cronograma): Promise<void> {
    this.selectedCronogramaId.set(cronograma.id);
    this.showCronogramaForm.set(false);
    await this.loadActividades(cronograma.id);
  }

  async createCronograma(): Promise<void> {
    if (!this.cronogramaForm.fecha_inicio || !this.cronogramaForm.fecha_fin) {
      this.snack.open('Indica el inicio y fin del cronograma.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.cronogramaForm.fecha_fin < this.cronogramaForm.fecha_inicio) {
      this.snack.open('El fin no puede ser anterior al inicio.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('cronograma');
    try {
      const revision = Math.max(0, ...this.cronogramas().map(row => Number(row.revision))) + 1;
      const cronograma = await this.obrasService.createCronograma(this.obraId, this.cronogramaForm, revision);
      await this.reloadCronogramas(cronograma.id);
      this.cronogramaForm = this.emptyCronograma();
      this.showCronogramaForm.set(false);
      this.snack.open('Cronograma creado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear el cronograma.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async loadActividades(cronogramaId: string): Promise<void> {
    try {
      this.actividades.set(await this.obrasService.listActividades(cronogramaId));
    } catch {
      this.actividades.set([]);
    }
  }

  private async reloadCronogramas(selectId?: string): Promise<void> {
    const rows = await this.obrasService.listCronogramas(this.obraId);
    this.cronogramas.set(rows);
    const target = rows.find(row => row.id === selectId) ?? rows[0] ?? null;
    this.selectedCronogramaId.set(target?.id ?? null);
    if (target) await this.loadActividades(target.id);
    else this.actividades.set([]);
  }

  // ---------------------------------------------------------------------------
  // Cuaderno
  // ---------------------------------------------------------------------------

  async createAsiento(): Promise<void> {
    if (!this.asientoForm.descripcion.trim()) {
      this.snack.open('Describe el asiento del cuaderno.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('asiento');
    try {
      const nextNumber = Math.max(0, ...this.asientos().map(row => Number(row.numero))) + 1;
      await this.obrasService.createAsiento(this.obraId, this.asientoForm, nextNumber);
      await this.reloadAsientos();
      this.asientoForm = this.emptyAsiento();
      this.showAsientoForm.set(false);
      this.snack.open('Asiento registrado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el asiento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async approveAsiento(asiento: CuadernoAsiento): Promise<void> {
    this.busy.set(`asiento-${asiento.id}`);
    try {
      await this.obrasService.aprobarAsiento(asiento.id, this.obraId);
      await this.reloadAsientos();
      this.snack.open('Asiento aprobado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo aprobar el asiento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async reloadAsientos(): Promise<void> {
    this.asientos.set(await this.obrasService.listCuaderno(this.obraId));
  }

  // ---------------------------------------------------------------------------
  // Partes diarios
  // ---------------------------------------------------------------------------

  selectParte(parte: ParteDiario): void {
    this.selectedParteId.set(parte.id);
    this.partePartidaForm = this.emptyPartePartida();
  }

  async createParte(): Promise<void> {
    if (!this.parteForm.fecha) {
      this.snack.open('Indica la fecha del parte.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.partes().some(row => row.fecha === this.parteForm.fecha)) {
      this.snack.open('Ya existe un parte para esa fecha.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('parte');
    try {
      const parte = await this.obrasService.createParte(this.obraId, this.parteForm);
      await this.reloadPartes(parte.id);
      this.parteForm = this.emptyParte();
      this.showParteForm.set(false);
      this.snack.open('Parte diario creado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear el parte.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async addPartePartida(): Promise<void> {
    const parte = this.activeParte();
    if (!parte) {
      this.snack.open('Primero crea o selecciona un parte diario.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (!this.partePartidaForm.partida_id || Number(this.partePartidaForm.metrado_ejecutado) <= 0) {
      this.snack.open('Selecciona una partida e ingresa un metrado mayor a cero.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('parte-partida');
    try {
      await this.obrasService.addPartePartida(parte, this.partePartidaForm);
      await this.reloadPartes(parte.id);
      this.partePartidaForm = this.emptyPartePartida();
      this.snack.open('Metrado agregado al parte.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo agregar el metrado.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async changeParteEstado(parte: ParteDiario, estado: ParteDiario['estado']): Promise<void> {
    this.busy.set(`parte-${parte.id}`);
    try {
      await this.obrasService.updateParteEstado(parte, estado);
      await this.reloadPartes(parte.id);
      this.snack.open('Estado del parte actualizado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo actualizar el parte.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async reloadPartes(selectId?: string): Promise<void> {
    const rows = await this.obrasService.listPartes(this.obraId);
    this.partes.set(rows);
    const target = rows.find(row => row.id === selectId) ?? rows[0] ?? null;
    this.selectedParteId.set(target?.id ?? null);
  }

  // ---------------------------------------------------------------------------
  // Valorizaciones
  // ---------------------------------------------------------------------------

  toggleValorizacion(valorizacion: Valorizacion): void {
    this.selectedValorizacionId.set(
      this.selectedValorizacionId() === valorizacion.id ? null : valorizacion.id
    );
  }

  async generateValorizacion(): Promise<void> {
    if (!this.valorizacionForm.periodo_inicio || !this.valorizacionForm.periodo_fin) {
      this.snack.open('Indica el periodo de la valorización.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.valorizacionForm.periodo_fin < this.valorizacionForm.periodo_inicio) {
      this.snack.open('El fin del periodo no puede ser anterior al inicio.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('valorizacion');
    try {
      await this.obrasService.generarValorizacion(this.obraId, this.valorizacionForm);
      await this.reloadValorizaciones();
      await this.refreshObra();
      this.showValorizacionForm.set(false);
      this.valorizacionForm = this.emptyValorizacion();
      this.snack.open('Valorización generada desde los metrados.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo generar la valorización.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async sendValorizacion(valorizacion: Valorizacion): Promise<void> {
    this.busy.set(`valorizacion-${valorizacion.id}`);
    try {
      await this.obrasService.enviarValorizacion(valorizacion.id, this.obraId);
      await this.reloadValorizaciones();
      this.snack.open('Valorización enviada a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar la valorización.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async reloadValorizaciones(): Promise<void> {
    this.valorizaciones.set(await this.obrasService.listValorizaciones(this.obraId));
  }

  // ---------------------------------------------------------------------------
  // Calidad
  // ---------------------------------------------------------------------------

  async createProtocolo(): Promise<void> {
    if (!this.protocoloForm.nombre.trim()) {
      this.snack.open('Indica el nombre del protocolo.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('protocolo');
    try {
      await this.obrasService.createProtocolo(this.obraId, {
        codigo: this.protocoloForm.codigo.trim(),
        nombre: this.protocoloForm.nombre.trim(),
        fecha: this.protocoloForm.fecha,
        estado: this.protocoloForm.estado as ProtocoloCalidad['estado'],
        observacion: this.protocoloForm.observacion.trim()
      });
      this.protocolos.set(await this.obrasService.listProtocolos(this.obraId));
      this.protocoloForm = { codigo: '', nombre: '', fecha: dateToday(), estado: 'PENDIENTE', observacion: '' };
      this.showProtocoloForm.set(false);
      this.snack.open('Protocolo registrado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el protocolo.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async createNoConformidad(): Promise<void> {
    if (!this.ncForm.descripcion.trim()) {
      this.snack.open('Describe la no conformidad.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('nc');
    try {
      await this.obrasService.createNoConformidad(this.obraId, {
        descripcion: this.ncForm.descripcion.trim(),
        fecha: this.ncForm.fecha,
        estado: this.ncForm.estado as NoConformidad['estado'],
        accion_correctiva: this.ncForm.accion_correctiva.trim()
      });
      this.noConformidades.set(await this.obrasService.listNoConformidades(this.obraId));
      this.ncForm = { descripcion: '', fecha: dateToday(), estado: 'ABIERTA', accion_correctiva: '' };
      this.showNcForm.set(false);
      this.snack.open('No conformidad registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la no conformidad.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  // ---------------------------------------------------------------------------
  // SSOMA
  // ---------------------------------------------------------------------------

  async createCharla(): Promise<void> {
    if (!this.charlaForm.tema.trim()) {
      this.snack.open('Indica el tema de la charla.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('charla');
    try {
      await this.obrasService.createCharla(this.obraId, {
        fecha: this.charlaForm.fecha,
        tema: this.charlaForm.tema.trim(),
        expositor: this.charlaForm.expositor.trim(),
        duracion_min: Number(this.charlaForm.duracion_min) || 0,
        observacion: this.charlaForm.observacion.trim()
      });
      this.charlas.set(await this.obrasService.listCharlas(this.obraId));
      this.charlaForm = { fecha: dateToday(), tema: '', expositor: '', duracion_min: 5, observacion: '' };
      this.showCharlaForm.set(false);
      this.snack.open('Charla registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la charla.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async createInspeccion(): Promise<void> {
    if (!this.inspeccionForm.tipo.trim()) {
      this.snack.open('Indica el tipo de inspección.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('inspeccion');
    try {
      await this.obrasService.createInspeccion(this.obraId, {
        fecha: this.inspeccionForm.fecha,
        tipo: this.inspeccionForm.tipo.trim(),
        area: this.inspeccionForm.area.trim(),
        hallazgos: this.inspeccionForm.hallazgos.trim(),
        estado: this.inspeccionForm.estado as InspeccionSsoma['estado'],
        responsable: this.inspeccionForm.responsable.trim()
      });
      this.inspecciones.set(await this.obrasService.listInspecciones(this.obraId));
      this.inspeccionForm = { fecha: dateToday(), tipo: 'INSPECCION', area: '', hallazgos: '', estado: 'ABIERTA', responsable: '' };
      this.showInspeccionForm.set(false);
      this.snack.open('Inspección registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la inspección.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async createIncidente(): Promise<void> {
    if (!this.incidenteForm.descripcion.trim()) {
      this.snack.open('Describe el incidente.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('incidente');
    try {
      await this.obrasService.createIncidente(this.obraId, {
        fecha: this.incidenteForm.fecha,
        tipo: this.incidenteForm.tipo as IncidenteSsomaTipo,
        descripcion: this.incidenteForm.descripcion.trim(),
        gravedad: this.incidenteForm.gravedad as IncidenteSsomaGravedad,
        estado: this.incidenteForm.estado as IncidenteSsoma['estado'],
        accion_correctiva: this.incidenteForm.accion_correctiva.trim()
      });
      this.incidentes.set(await this.obrasService.listIncidentes(this.obraId));
      this.incidenteForm = { fecha: dateToday(), tipo: 'INCIDENTE', descripcion: '', gravedad: 'LEVE', estado: 'ABIERTO', accion_correctiva: '' };
      this.showIncidenteForm.set(false);
      this.snack.open('Incidente registrado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el incidente.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  // ---------------------------------------------------------------------------
  // Requerimientos y documentos
  // ---------------------------------------------------------------------------

  async createRequerimiento(): Promise<void> {
    if (!this.reqForm.descripcion.trim()) {
      this.snack.open('Describe el requerimiento.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('requerimiento');
    try {
      await this.obrasService.createRequerimiento(this.obraId, this.reqForm, this.nextRequerimientoCode());
      this.requerimientos.set(await this.obrasService.listRequerimientos(this.obraId));
      await this.refreshObra();
      this.reqForm = this.emptyRequerimiento();
      this.showReqForm.set(false);
      this.snack.open('Requerimiento registrado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el requerimiento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  onDocumentFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.documentFile.set(input.files?.[0] ?? null);
    if (!this.documentNombre.trim() && input.files?.[0]) this.documentNombre = input.files[0].name;
  }

  async uploadDocumento(): Promise<void> {
    const file = this.documentFile();
    if (!file) {
      this.snack.open('Selecciona un archivo.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.uploading.set(true);
    try {
      await this.obrasService.uploadDocumento(
        this.obraId,
        file,
        this.documentTipo,
        this.documentNombre,
        this.documentDescripcion
      );
      this.documentos.set(await this.obrasService.listDocumentos(this.obraId));
      this.documentFile.set(null);
      this.documentNombre = '';
      this.documentDescripcion = '';
      this.documentTipo = 'OTRO';
      this.snack.open('Documento subido.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo subir el documento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.uploading.set(false);
    }
  }

  openDocumento(documento: DocumentoObra): void {
    this.dialog.open(DocumentViewerComponent, {
      width: 'min(1100px, 96vw)',
      maxWidth: '96vw',
      data: {
        bucket: 'obras',
        path: documento.storage_path,
        fileName: documento.nombre
      }
    });
  }

  async deleteDocumento(documento: DocumentoObra): Promise<void> {
    if (!window.confirm(`¿Eliminar el documento “${documento.nombre}”?`)) return;
    this.busy.set(`documento-${documento.id}`);
    try {
      await this.obrasService.deleteDocumento(documento);
      this.documentos.set(await this.obrasService.listDocumentos(this.obraId));
      this.snack.open('Documento eliminado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo eliminar el documento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  // ---------------------------------------------------------------------------
  // Licencias
  // ---------------------------------------------------------------------------

  openLicenciaForm(): void {
    this.licenciaForm = this.emptyLicencia();
    this.licenciaFile = null;
    this.showLicenciaForm.set(true);
  }

  onLicenciaFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.licenciaFile = input.files?.[0] ?? null;
  }

  async saveLicencia(): Promise<void> {
    if (!this.licenciaForm.tipo.trim() || !this.licenciaForm.entidad.trim()) {
      this.snack.open('Tipo y entidad son obligatorios.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('licencia');
    try {
      let storagePath = this.licenciaForm.storage_path;
      if (this.licenciaFile) {
        storagePath = await this.documentViewer.upload('obras', `licencias/${this.obraId}`, this.licenciaFile);
      }
      await this.complementos.createLicencia({
        ...this.licenciaForm,
        obra_id: this.obraId,
        storage_path: storagePath
      });
      this.licencias.set(await this.complementos.listLicencias(this.obraId));
      this.showLicenciaForm.set(false);
      this.licenciaFile = null;
      this.snack.open('Licencia registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la licencia.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async deleteLicencia(row: LicenciaObra): Promise<void> {
    if (!window.confirm(`¿Eliminar la licencia ${row.tipo}?`)) return;
    try {
      await this.complementos.deleteLicencia(row);
      this.licencias.set(await this.complementos.listLicencias(this.obraId));
      this.snack.open('Licencia eliminada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo eliminar la licencia.'), 'Cerrar', { duration: 5000 });
    }
  }

  openLicencia(row: LicenciaObra): void {
    if (!row.storage_path) {
      this.snack.open('La licencia no tiene archivo adjunto.', 'Cerrar', { duration: 3000 });
      return;
    }
    this.dialog.open(DocumentViewerComponent, {
      width: 'min(1100px, 96vw)',
      maxWidth: '96vw',
      data: { bucket: 'obras', path: row.storage_path, fileName: `Licencia ${row.tipo}` }
    });
  }

  // ---------------------------------------------------------------------------
  // Subcontratos
  // ---------------------------------------------------------------------------

  openSubcontratoForm(): void {
    this.subcontratoForm = this.emptySubcontrato();
    this.showSubcontratoForm.set(true);
  }

  async createSubcontrato(): Promise<void> {
    if (!this.subcontratoForm.codigo.trim() || !this.subcontratoForm.proveedor_id || !this.subcontratoForm.descripcion.trim()) {
      this.snack.open('Código, proveedor y descripción son obligatorios.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('subcontrato');
    try {
      await this.complementos.createSubcontrato({ ...this.subcontratoForm, obra_id: this.obraId });
      const rows = await this.complementos.listSubcontratos(this.obraId);
      this.subcontratos.set(rows);
      this.selectedSubcontratoId.set(rows[0]?.id ?? null);
      this.showSubcontratoForm.set(false);
      this.snack.open('Subcontrato registrado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el subcontrato.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  selectSubcontrato(row: Subcontrato): void {
    this.selectedSubcontratoId.set(row.id);
    this.selectedValorizacionSubId.set(row.valorizaciones?.[0]?.id ?? null);
    this.showPartidaSubForm.set(false);
    this.showValorizacionSubForm.set(false);
  }

  async addPartidaSubcontrato(): Promise<void> {
    const sub = this.selectedSubcontrato();
    if (!sub) return;
    if (!this.partidaSubForm.descripcion.trim() || Number(this.partidaSubForm.metrado) <= 0) {
      this.snack.open('Describe la partida e indica un metrado mayor a cero.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('partida-sub');
    try {
      await this.complementos.addPartida(sub.id, this.partidaSubForm);
      await this.reloadSubcontrato(sub.id);
      this.partidaSubForm = { partida_id: null, descripcion: '', unidad: '', metrado: 0, precio_unitario: 0, orden: (sub.partidas?.length ?? 0) + 1 };
      this.showPartidaSubForm.set(false);
      this.snack.open('Partida agregada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo agregar la partida.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async createValorizacionSub(): Promise<void> {
    const sub = this.selectedSubcontrato();
    if (!sub) return;
    if (!this.valorizacionSubForm.periodo_inicio || !this.valorizacionSubForm.periodo_fin) {
      this.snack.open('Indica el periodo de la valorización.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('valorizacion-sub');
    try {
      const id = await this.complementos.createValorizacion(sub, this.valorizacionSubForm);
      await this.reloadSubcontrato(sub.id);
      this.selectedValorizacionSubId.set(id);
      this.valorizacionSubForm = this.emptyValorizacionSub();
      this.showValorizacionSubForm.set(false);
      this.snack.open('Valorización creada. Agrega los metrados del periodo.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear la valorización.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async addValorizacionPartida(): Promise<void> {
    const sub = this.selectedSubcontrato();
    const valorizacionId = this.selectedValorizacionSubId();
    if (!sub || !valorizacionId) return;
    const partida = sub.partidas?.find(row => row.id === this.valorizacionPartidaForm.subcontrato_partida_id);
    if (!partida || Number(this.valorizacionPartidaForm.metrado_periodo) <= 0) {
      this.snack.open('Selecciona una partida e indica el metrado del periodo.', 'Cerrar', { duration: 4000 });
      return;
    }
    const valorizacion = sub.valorizaciones?.find(row => row.id === valorizacionId);
    const anterior = (valorizacion?.partidas ?? [])
      .filter(row => row.subcontrato_partida_id === partida.id)
      .reduce((sum, row) => sum + Number(row.metrado_periodo ?? 0), 0);
    const periodo = Number(this.valorizacionPartidaForm.metrado_periodo);
    this.busy.set('valorizacion-partida');
    try {
      await this.complementos.saveValorizacionPartida(valorizacionId, {
        subcontrato_partida_id: partida.id,
        descripcion: partida.descripcion,
        unidad: partida.unidad,
        metrado_anterior: anterior,
        metrado_periodo: periodo,
        metrado_acumulado: anterior + periodo,
        precio_unitario: partida.precio_unitario,
        monto_periodo: Math.round(periodo * partida.precio_unitario * 100) / 100,
        orden: (valorizacion?.partidas?.length ?? 0) + 1
      });
      await this.complementos.recalcularValorizacion(valorizacionId);
      await this.reloadSubcontrato(sub.id);
      this.valorizacionPartidaForm = { subcontrato_partida_id: '', metrado_periodo: 0 };
      this.snack.open('Metrado de valorización agregado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo agregar el metrado.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async sendValorizacionSub(row: SubcontratoValorizacion): Promise<void> {
    const sub = this.selectedSubcontrato();
    if (!sub) return;
    this.busy.set(`valorizacion-sub-${row.id}`);
    try {
      await this.complementos.submitValorizacion(row, sub);
      await this.reloadSubcontrato(sub.id);
      this.snack.open('Valorización enviada a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar la valorización.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async approveValorizacionSub(row: SubcontratoValorizacion): Promise<void> {
    const sub = this.selectedSubcontrato();
    if (!sub) return;
    this.busy.set(`valorizacion-sub-${row.id}`);
    try {
      await this.complementos.approveValorizacion(row, sub);
      await this.reloadSubcontrato(sub.id);
      this.snack.open('Valorización aprobada. Se generaron el costo y la cuenta por pagar.', 'Cerrar', { duration: 5000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo aprobar la valorización.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async observeValorizacionSub(row: SubcontratoValorizacion): Promise<void> {
    const sub = this.selectedSubcontrato();
    if (!sub) return;
    const comentario = window.prompt('Motivo de la observación:');
    if (!comentario?.trim()) return;
    this.busy.set(`valorizacion-sub-${row.id}`);
    try {
      await this.complementos.observeValorizacion(row, sub, comentario.trim());
      await this.reloadSubcontrato(sub.id);
      this.snack.open('Valorización observada.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo observar la valorización.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async reloadSubcontrato(id: string): Promise<void> {
    const row = await this.complementos.getSubcontrato(id);
    this.subcontratos.set(this.subcontratos().map(item => (item.id === id ? row : item)));
    if (!this.selectedValorizacionSubId() && row.valorizaciones?.[0]) {
      this.selectedValorizacionSubId.set(row.valorizaciones[0].id);
    }
  }

  // ---------------------------------------------------------------------------
  // Cierre de obra
  // ---------------------------------------------------------------------------

  openActaForm(): void {
    this.actaForm = { tipo: 'ACTA_TERMINACION', fecha: dateToday(), descripcion: '', file: null };
    this.showActaForm.set(true);
  }

  onActaFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.actaForm.file = input.files?.[0] ?? null;
  }

  async createActa(): Promise<void> {
    if (!this.actaForm.fecha) {
      this.snack.open('Indica la fecha del acta.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('acta');
    try {
      let storagePath: string | null = null;
      if (this.actaForm.file) {
        storagePath = await this.documentViewer.upload('obras', `actas/${this.obraId}`, this.actaForm.file);
      }
      await this.complementos.createActa(this.obraId, {
        tipo: this.actaForm.tipo,
        fecha: this.actaForm.fecha,
        descripcion: this.actaForm.descripcion || null,
        storage_path: storagePath
      });
      this.actas.set(await this.complementos.listActas(this.obraId));
      this.showActaForm.set(false);
      this.snack.open('Acta registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el acta.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async addObservacion(acta: ActaObra): Promise<void> {
    if (!this.observacionForm.descripcion.trim()) {
      this.snack.open('Describe la observación.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('observacion');
    try {
      await this.complementos.createObservacion(acta.id, {
        descripcion: this.observacionForm.descripcion.trim(),
        ubicacion: this.observacionForm.ubicacion || null,
        responsable_id: this.observacionForm.responsable_id || null,
        fecha_compromiso: this.observacionForm.fecha_compromiso || null
      });
      this.actas.set(await this.complementos.listActas(this.obraId));
      this.observacionForm = { descripcion: '', ubicacion: '', responsable_id: '', fecha_compromiso: '' };
      this.showObservacionForm.set(false);
      this.snack.open('Observación registrada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la observación.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async toggleObservacion(row: ObservacionRecepcion): Promise<void> {
    try {
      await this.complementos.toggleObservacion(row);
      this.actas.set(await this.complementos.listActas(this.obraId));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo actualizar la observación.'), 'Cerrar', { duration: 5000 });
    }
  }

  async saveLiquidacion(): Promise<void> {
    this.busy.set('liquidacion');
    try {
      const id = await this.complementos.saveLiquidacion(this.liquidacionForm, this.liquidacion()?.id ?? null);
      const row = await this.complementos.getLiquidacion(this.obraId);
      this.liquidacion.set(row);
      if (row) this.liquidacionForm = this.liquidacionFrom(row);
      this.showLiquidacionForm.set(false);
      this.snack.open(id ? 'Liquidación guardada.' : 'Liquidación creada.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar la liquidación.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async submitLiquidacion(): Promise<void> {
    const row = this.liquidacion();
    if (!row) return;
    this.busy.set('liquidacion-enviar');
    try {
      await this.complementos.submitLiquidacion(row);
      this.liquidacion.set(await this.complementos.getLiquidacion(this.obraId));
      this.snack.open('Liquidación enviada a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar la liquidación.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async cerrarObra(): Promise<void> {
    const row = this.liquidacion();
    if (!row) return;
    if (!window.confirm('¿Cerrar la obra? Se liberarán los equipos, se cerrará la caja chica y se congelará la rentabilidad.')) return;
    this.busy.set('cerrar-obra');
    try {
      await this.complementos.cerrarObra(this.obraId, row.id);
      await this.refreshObra();
      this.liquidacion.set(await this.complementos.getLiquidacion(this.obraId));
      this.snack.open('Obra cerrada correctamente.', 'Cerrar', { duration: 5000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cerrar la obra.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers de formularios
  // ---------------------------------------------------------------------------

  private async refreshObra(): Promise<void> {
    try {
      const obra = await this.obrasService.getObra(this.obraId);
      this.obra.set(obra);
      this.summary = this.summaryFrom(obra);
    } catch {
      // La ficha previa sigue visible.
    }
  }

  private summaryFrom(obra: ObraResumen): SummaryForm {
    return {
      title: obra.title,
      residente_id: obra.residente_id ?? '',
      supervisor_externo: obra.supervisor_externo ?? '',
      fecha_inicio: obra.fecha_inicio ?? '',
      fecha_fin: obra.fecha_fin ?? '',
      plazo_dias: obra.plazo_dias ?? null,
      monto_contrato: obra.monto_contrato ?? null,
      fecha_entrega_terreno: obra.fecha_entrega_terreno ?? '',
      estado: obra.estado ?? 'EN_EJECUCION'
    };
  }

  private nextRequerimientoCode(): string {
    const max = Math.max(0, ...this.requerimientos().map(row => {
      const match = /-(\d+)$/.exec(row.codigo ?? '');
      return match ? Number(match[1]) : 0;
    }));
    return `REQ-${String(max + 1).padStart(4, '0')}`;
  }

  private emptyLicencia(): LicenciaObraDraft {
    return {
      obra_id: this.obraId,
      tipo: '',
      entidad: '',
      numero: null,
      fecha_emision: null,
      fecha_vencimiento: null,
      estado: 'VIGENTE',
      storage_path: null,
      observacion: null
    };
  }

  private emptySubcontrato(): SubcontratoDraft {
    return {
      codigo: '',
      proveedor_id: '',
      obra_id: this.obraId,
      descripcion: '',
      monto_contrato: 0,
      moneda: 'PEN',
      plazo_dias: null,
      fecha_inicio: null,
      fecha_fin: null,
      adelanto_monto: 0,
      retencion_pct: 5,
      observacion: null
    };
  }

  private emptyValorizacionSub(): SubcontratoValorizacionDraft {
    return {
      periodo_inicio: monthStart(),
      periodo_fin: monthEnd(),
      fecha: dateToday(),
      moneda: 'PEN',
      igv_pct: 18,
      amortizacion_adelanto: 0,
      observacion: null
    };
  }

  private emptyLiquidacion(): LiquidacionObraDraft {
    return {
      obra_id: this.obraId,
      monto_contrato: Number(this.obra()?.monto_contrato ?? 0),
      monto_final: Number(this.obra()?.monto_contrato ?? 0),
      total_valorizado: Number(this.obra()?.monto_valorizado ?? 0),
      adelantos_amortizados: 0,
      penalidades: 0,
      fondo_garantia: 0,
      observacion: null
    };
  }

  private liquidacionFrom(row: LiquidacionObra): LiquidacionObraDraft {
    return {
      obra_id: row.obra_id,
      monto_contrato: row.monto_contrato,
      monto_final: row.monto_final,
      total_valorizado: row.total_valorizado,
      adelantos_amortizados: row.adelantos_amortizados,
      penalidades: row.penalidades,
      fondo_garantia: row.fondo_garantia,
      observacion: row.observacion
    };
  }

  private emptySummary(): SummaryForm {
    return {
      title: '',
      residente_id: '',
      supervisor_externo: '',
      fecha_inicio: dateToday(),
      fecha_fin: '',
      plazo_dias: null,
      monto_contrato: null,
      fecha_entrega_terreno: '',
      estado: 'EN_EJECUCION'
    };
  }

  private emptyCronograma(): CronogramaDraft {
    return { nombre: 'Cronograma contractual', fecha_inicio: dateToday(), fecha_fin: dateToday() };
  }

  private emptyAsiento(): CuadernoDraft {
    return { fecha: dateToday(), tipo: 'NOTA', titulo: '', descripcion: '' };
  }

  private emptyParte(): ParteDraft {
    return { fecha: dateToday(), clima: '', observaciones: '' };
  }

  private emptyPartePartida(): PartePartidaDraft {
    return { partida_id: '', metrado_ejecutado: 0, observacion: '' };
  }

  private emptyValorizacion(): ValorizacionDraft {
    return {
      periodo_inicio: monthStart(),
      periodo_fin: monthEnd(),
      adelanto_pct: 0,
      retencion_pct: 5,
      igv_pct: 18
    };
  }

  private emptyRequerimiento(): RequerimientoDraft {
    return {
      descripcion: '',
      material: '',
      unidad: '',
      cantidad: 1,
      fecha_requerida: dateToday(),
      prioridad: 'MEDIA'
    };
  }
}
