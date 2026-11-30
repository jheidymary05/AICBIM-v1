import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatDialog } from '@angular/material/dialog';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ApprovalService } from '../../core/services/approval.service';
import { ConsultoriaService } from '../../core/services/consultoria.service';
import { ProjectsService } from '../../core/services/projects.service';
import { ComplementosService } from '../../core/services/complementos.service';
import { QuotationsService } from '../../core/services/quotations.service';
import { CierreProyecto } from '../../core/models/complementos.model';
import { Project } from '../../core/models/project.model';
import { Quotation } from '../../core/models/quotation.model';
import { unidadLabel } from '../../core/data/precios-mercado-peru-2026';
import { MercadoService } from '../../core/services/mercado.service';
import { StaffProfile } from '../../core/models/staff.model';
import {
  ConsultaRfi,
  Entregable,
  EntregableDraft,
  EntregableRevision,
  EspecialidadBim,
  EstadoProyecto,
  FormatoEntregable,
  HorasDraft,
  IncidenciaBim,
  IncidenciaDraft,
  ProyectoDocumento,
  ProyectoMiembro,
  RegistroHoras,
  RfiDraft,
  RolProyecto,
  TareaDraft,
  TareaEntregable,
  TipoProyecto
} from '../../core/models/consultoria.model';
import { ApprovalRow, APPROVAL_STATE_LABELS } from '../../core/models/approval.model';
import { ChipTone } from '../../core/ui/status';
import { clampPercent, errorText, initialsOf } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { ProjectEditDialogComponent } from './project-edit-dialog.component';

type Tab = 'resumen' | 'comercial' | 'entregables' | 'tareas' | 'horas' | 'consultas' | 'documentos' | 'costos';

interface SummaryForm {
  tipo: TipoProyecto;
  estado: EstadoProyecto;
  ubicacion: string;
  ubigeo: string;
  latitud: number | null;
  longitud: number | null;
  responsable_id: string;
  fecha_inicio: string;
  fecha_fin: string;
}

const ESTADO_PROYECTO_LABELS: Record<EstadoProyecto, string> = {
  PLANIFICADO: 'Planificado',
  EN_EJECUCION: 'En ejecución',
  EN_REVISION: 'En revisión',
  PAUSADO: 'Pausado',
  CERRADO: 'Cerrado',
  CANCELADO: 'Cancelado'
};

const ESTADO_PROYECTO_TONE: Record<EstadoProyecto, ChipTone> = {
  PLANIFICADO: 'neutral',
  EN_EJECUCION: 'teal',
  EN_REVISION: 'warn',
  PAUSADO: 'warn',
  CERRADO: 'ok',
  CANCELADO: 'bad'
};

const ESPECIALIDAD_LABELS: Record<EspecialidadBim, string> = {
  ARQUITECTURA: 'Arquitectura',
  ESTRUCTURAS: 'Estructuras',
  MEP: 'MEP',
  COORDINACION: 'Coordinación',
  MODELADO: 'Modelado',
  OTRO: 'Otro'
};

const TAREA_ESTADO_LABELS: Record<string, string> = {
  PENDIENTE: 'Pendiente',
  EN_PROCESO: 'En proceso',
  BLOQUEADA: 'Bloqueada',
  HECHA: 'Hecha'
};

const RFI_ESTADO_LABELS: Record<string, string> = {
  BORRADOR: 'Borrador',
  ENVIADA: 'Enviada',
  RESPONDIDA: 'Respondida',
  CERRADA: 'Cerrada'
};

const INCIDENCIA_ESTADO_LABELS: Record<string, string> = {
  ABIERTA: 'Abierta',
  EN_REVISION: 'En revisión',
  RESUELTA: 'Resuelta',
  CERRADA: 'Cerrada'
};

const CLIENTE_REVISION_LABELS: Record<string, string> = {
  PENDIENTE: 'Sin respuesta',
  CONFORME: 'Conforme',
  OBSERVADO: 'Observado'
};

@Component({
  selector: 'app-project-detail',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './project-detail.component.html'
})
export class ProjectDetailComponent implements OnInit {
  private readonly route = inject(ActivatedRoute);
  private readonly dialog = inject(MatDialog);
  private readonly snack = inject(MatSnackBar);
  private readonly auth = inject(AuthService);
  private readonly approvals = inject(ApprovalService);
  private readonly consultoria = inject(ConsultoriaService);
  private readonly projectsService = inject(ProjectsService);
  private readonly complementos = inject(ComplementosService);
  private readonly quotations = inject(QuotationsService);
  readonly mercado = inject(MercadoService);

  readonly projectId = Number(this.route.snapshot.paramMap.get('id'));

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'resumen', label: 'Resumen', icon: 'dashboard' },
    { key: 'comercial', label: 'Comercial', icon: 'receipt_long' },
    { key: 'entregables', label: 'Entregables', icon: 'folder_copy' },
    { key: 'tareas', label: 'Tareas', icon: 'task_alt' },
    { key: 'horas', label: 'Horas', icon: 'schedule' },
    { key: 'consultas', label: 'Consultas', icon: 'forum' },
    { key: 'documentos', label: 'Documentos', icon: 'description' },
    { key: 'costos', label: 'Costos', icon: 'payments' }
  ];

  readonly especialidades = Object.keys(ESPECIALIDAD_LABELS) as EspecialidadBim[];
  readonly tiposProyecto: TipoProyecto[] = ['CONSULTORIA', 'OBRA', 'MIXTO'];
  readonly estadosProyecto = Object.keys(ESTADO_PROYECTO_LABELS) as EstadoProyecto[];
  readonly formatos: FormatoEntregable[] = ['RVT', 'IFC', 'DWG', 'PDF', 'XLSX'];
  readonly rolesProyecto: RolProyecto[] = ['RESPONSABLE', 'COORDINADOR', 'INGENIERO', 'ARQUITECTO', 'REVISOR', 'MIEMBRO'];
  readonly tareasEstados = ['PENDIENTE', 'EN_PROCESO', 'BLOQUEADA', 'HECHA'] as const;
  readonly incidenciasEstados = ['ABIERTA', 'EN_REVISION', 'RESUELTA', 'CERRADA'] as const;
  readonly permission = {
    canEdit: computed(() => this.auth.can('proyecto.editar')),
    canApprove: computed(() => this.auth.can('aprobacion.aprobar')),
    canPublish: computed(() => this.auth.canPublish('entregable'))
  };

  readonly labels = {
    estadoProyecto: ESTADO_PROYECTO_LABELS,
    estadoProyectoTone: ESTADO_PROYECTO_TONE,
    especialidad: ESPECIALIDAD_LABELS,
    tarea: TAREA_ESTADO_LABELS,
    rfi: RFI_ESTADO_LABELS,
    incidencia: INCIDENCIA_ESTADO_LABELS,
    clienteRevision: CLIENTE_REVISION_LABELS,
    aprobacion: APPROVAL_STATE_LABELS
  };

  readonly approvalState = APPROVAL_STATE_LABELS;
  readonly initials = initialsOf;

  isLoading = signal(true);
  loadingError = signal<string | null>(null);
  dataWarning = signal<string | null>(null);
  busy = signal<string | null>(null);
  activeTab = signal<Tab>('resumen');

  project = signal<Project | null>(null);
  quotation = signal<Quotation | null>(null);
  members = signal<ProyectoMiembro[]>([]);
  staff = signal<StaffProfile[]>([]);
  deliverables = signal<Entregable[]>([]);
  tasks = signal<TareaEntregable[]>([]);
  hours = signal<RegistroHoras[]>([]);
  rfis = signal<ConsultaRfi[]>([]);
  incidents = signal<IncidenciaBim[]>([]);
  documents = signal<ProyectoDocumento[]>([]);
  cierres = signal<CierreProyecto[]>([]);
  showCierreForm = signal(false);
  cierreObservacion = '';
  readonly canClose = computed(() => this.auth.can('cierre.crear'));

  summary: SummaryForm = this.emptySummary();
  memberUserId = '';
  memberRole: RolProyecto = 'MIEMBRO';

  showDeliverableForm = signal(false);
  deliverableForm: EntregableDraft = this.emptyDeliverable();

  revisionTarget = signal<Entregable | null>(null);
  revisionFile = signal<File | null>(null);
  revisionNotas = '';

  showTaskForm = signal(false);
  taskForm: TareaDraft = this.emptyTask();

  showHoursForm = signal(false);
  hoursForm: HorasDraft = this.emptyHours();

  showRfiForm = signal(false);
  rfiForm: RfiDraft = this.emptyRfi();
  rfiAnsweringId = signal<string | null>(null);
  rfiAnswerText = '';

  showIncidentForm = signal(false);
  incidentForm: IncidenciaDraft = this.emptyIncident();

  readonly visibleMembers = computed(() =>
    this.members().filter(member => member.staff)
  );

  readonly availableStaff = computed(() => {
    const selected = new Set(this.members().map(member => member.usuario_id));
    return this.staff().filter(person => !selected.has(person.id));
  });

  readonly currentStaff = computed(() => this.auth.currentStaff());

  readonly totalHoras = computed(() =>
    this.hours().reduce((sum, row) => sum + Number(row.horas || 0), 0)
  );

  readonly totalCosto = computed(() =>
    this.hours().reduce((sum, row) => sum + Number(row.costo || 0), 0)
  );

  readonly presupuestoHoras = computed(() =>
    this.deliverables().reduce((sum, row) => sum + Number(row.horas_presupuestadas || 0), 0)
  );

  readonly costoEntregable = computed(() => {
    const map = new Map<string, { horas: number; costo: number }>();
    for (const row of this.hours()) {
      if (!row.entregable_id) continue;
      const current = map.get(row.entregable_id) ?? { horas: 0, costo: 0 };
      current.horas += Number(row.horas || 0);
      current.costo += Number(row.costo || 0);
      map.set(row.entregable_id, current);
    }
    return map;
  });

  readonly costoPersona = computed(() => {
    const map = new Map<string, { nombre: string; horas: number; costo: number; tarifa: number }>();
    for (const row of this.hours()) {
      const current = map.get(row.usuario_id) ?? {
        nombre: row.usuario?.full_name ?? 'Sin nombre',
        horas: 0,
        costo: 0,
        tarifa: Number(row.tarifa_hora || 0)
      };
      current.horas += Number(row.horas || 0);
      current.costo += Number(row.costo || 0);
      map.set(row.usuario_id, current);
    }
    return map;
  });

  readonly costoPersonaRows = computed(() => [...this.costoPersona().values()]);

  readonly taskCounts = computed(() => {
    const all = this.tasks();
    return {
      PENDIENTE: all.filter(t => t.estado === 'PENDIENTE').length,
      EN_PROCESO: all.filter(t => t.estado === 'EN_PROCESO').length,
      BLOQUEADA: all.filter(t => t.estado === 'BLOQUEADA').length,
      HECHA: all.filter(t => t.estado === 'HECHA').length
    };
  });

  readonly pendingRevisions = computed(() =>
    this.deliverables().reduce(
      (sum, entregable) => sum + (entregable.revisiones ?? []).filter(r => this.isPendingApproval(r)).length,
      0
    )
  );

  readonly openIncidents = computed(() => this.incidents().filter(i => i.estado !== 'CERRADA' && i.estado !== 'RESUELTA').length);

  readonly clientName = computed(() => {
    const client = this.project()?.client;
    return client?.company_name || client?.full_name || 'Cliente sin ficha';
  });

  readonly progressPct = computed(() => clampPercent(this.project()?.progress));

  readonly montoContratado = computed(() => {
    const project = this.project();
    return Number(project?.contract?.total_amount ?? project?.monto_contrato ?? 0);
  });

  readonly monedaOperacion = computed(() => this.quotation()?.moneda || 'PEN');

  readonly precioReferencia = computed(() => {
    const quote = this.quotation();
    return this.mercado.precioPorCodigo(quote?.servicio_codigo)
      ?? this.mercado.precioPorLinea(this.project()?.linea_negocio ?? this.project()?.contract?.linea_negocio);
  });

  readonly detalleComercial = computed(() => {
    const quote = this.quotation();
    const reference = this.precioReferencia();
    const total = Number(quote?.total ?? quote?.contract?.total_amount ?? this.montoContratado() ?? 0);
    const detraccionPct = reference?.detraccion_porcentaje ?? 0;
    return {
      precioUnitario: Number(quote?.servicio_precio_referencial ?? reference?.precio_referencial ?? 0),
      unidad: unidadLabel(quote?.servicio_unidad ?? reference?.unidad ?? 'glb'),
      cantidad: Number(quote?.estimated_area ?? 0),
      subtotal: Number(quote?.subtotal ?? 0),
      igv: Number(quote?.igv ?? 0),
      total,
      detraccionCodigo: reference?.detraccion_codigo ?? '—',
      detraccionPorcentaje: detraccionPct,
      detraccionMonto: Math.round(total * detraccionPct * 100) / 100,
      rango: reference ? `${reference.rango_min ?? '—'} – ${reference.rango_max ?? '—'}` : '—',
      nota: reference?.nota ?? 'Sin precio referencial cargado.'
    };
  });

  async ngOnInit(): Promise<void> {
    if (!Number.isFinite(this.projectId) || this.projectId <= 0) {
      this.loadingError.set('El proyecto solicitado no es válido.');
      this.isLoading.set(false);
      return;
    }
    const tab = this.route.snapshot.queryParamMap.get('tab');
    if (tab && this.tabs.some(item => item.key === tab)) this.activeTab.set(tab as Tab);
    await this.load();
  }

  async load(): Promise<void> {
    this.isLoading.set(true);
    this.loadingError.set(null);
    this.dataWarning.set(null);

    try {
      const project = await this.consultoria.getProject(this.projectId);
      this.project.set(project);
      this.quotation.set(null);
      this.fillSummary(project);
      this.hoursForm.usuario_id = this.auth.currentStaff()?.id ?? '';

      const results = await Promise.allSettled([
        this.consultoria.listMembers(this.projectId),
        this.consultoria.listStaff(),
        this.consultoria.listEntregables(this.projectId),
        this.consultoria.listTareas(this.projectId),
        this.consultoria.listHoras(this.projectId),
        this.consultoria.listRfis(this.projectId),
        this.consultoria.listIncidencias(this.projectId),
        this.consultoria.listDocuments(this.projectId),
        this.complementos.listCierres(this.projectId),
        project.contract_id
          ? this.quotations.latestByContract(project.contract_id)
          : Promise.resolve(null)
      ]);

      const [members, staff, deliverables, tasks, hours, rfis, incidents, documents, cierres, cotizacion] = results;

      if (members.status === 'fulfilled') this.members.set(members.value);
      if (staff.status === 'fulfilled') this.staff.set(staff.value);
      if (deliverables.status === 'fulfilled') this.deliverables.set(deliverables.value);
      if (tasks.status === 'fulfilled') this.tasks.set(tasks.value);
      if (hours.status === 'fulfilled') this.hours.set(hours.value);
      if (rfis.status === 'fulfilled') this.rfis.set(rfis.value);
      if (incidents.status === 'fulfilled') this.incidents.set(incidents.value);
      if (documents.status === 'fulfilled') this.documents.set(documents.value);
      if (cierres.status === 'fulfilled') this.cierres.set(cierres.value);
      if (cotizacion.status === 'fulfilled') this.quotation.set(cotizacion.value);

      const failed = results.filter((result): result is PromiseRejectedResult => result.status === 'rejected');
      if (failed.length > 0) {
        this.dataWarning.set(errorText(failed[0].reason, 'Algunos datos de Consultoría BIM aún no están disponibles.'));
      }
    } catch (error) {
      this.loadingError.set(errorText(error, 'No se pudo cargar la ficha del proyecto.'));
    } finally {
      this.isLoading.set(false);
    }
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  async confirmCerrarProyecto(): Promise<void> {
    if (!window.confirm('¿Cerrar el proyecto? Se congelará la rentabilidad y no podrá seguir editándose.')) return;
    this.busy.set('cierre');
    try {
      await this.complementos.cerrarProyecto(this.projectId);
      this.showCierreForm.set(false);
      this.snack.open('Proyecto cerrado correctamente.', 'Cerrar', { duration: 4000 });
      await this.load();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cerrar el proyecto.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private fillSummary(project: Project): void {
    this.summary = {
      tipo: project.tipo ?? (project.service_line === 'obra' ? 'OBRA' : 'CONSULTORIA'),
      estado: project.estado ?? this.estadoFromStatus(project.status),
      ubicacion: project.ubicacion ?? '',
      ubigeo: project.ubigeo ?? '',
      latitud: project.latitud ?? null,
      longitud: project.longitud ?? null,
      responsable_id: project.responsable_id ?? '',
      fecha_inicio: project.fecha_inicio ?? '',
      fecha_fin: project.fecha_fin ?? ''
    };
  }

  private estadoFromStatus(status: string): EstadoProyecto {
    switch (status) {
      case 'En revisión': return 'PLANIFICADO';
      case 'Completado': return 'CERRADO';
      case 'Suspendido': return 'PAUSADO';
      default: return 'EN_EJECUCION';
    }
  }

  private statusFromEstado(estado: EstadoProyecto): string {
    switch (estado) {
      case 'PLANIFICADO': return 'En revisión';
      case 'PAUSADO': return 'Suspendido';
      case 'CERRADO':
      case 'CANCELADO': return 'Completado';
      default: return 'En progreso';
    }
  }

  async saveSummary(): Promise<void> {
    if (!this.permission.canEdit() || !this.project()) return;
    const ubigeo = this.summary.ubigeo.trim();
    if (ubigeo && !/^\d{6}$/.test(ubigeo)) {
      this.snack.open('El ubigeo debe tener 6 dígitos.', 'Cerrar', { duration: 3500 });
      return;
    }
    if (this.summary.latitud != null && (this.summary.latitud < -90 || this.summary.latitud > 90)) {
      this.snack.open('La latitud debe estar entre -90 y 90.', 'Cerrar', { duration: 3500 });
      return;
    }
    if (this.summary.longitud != null && (this.summary.longitud < -180 || this.summary.longitud > 180)) {
      this.snack.open('La longitud debe estar entre -180 y 180.', 'Cerrar', { duration: 3500 });
      return;
    }

    this.busy.set('summary');
    try {
      const changes: Partial<Project> = {
        tipo: this.summary.tipo,
        estado: this.summary.estado,
        status: this.statusFromEstado(this.summary.estado),
        ubicacion: this.summary.ubicacion.trim() || null,
        ubigeo: ubigeo || null,
        latitud: this.summary.latitud,
        longitud: this.summary.longitud,
        responsable_id: this.summary.responsable_id || null,
        fecha_inicio: this.summary.fecha_inicio || null,
        fecha_fin: this.summary.fecha_fin || null
      };
      await this.projectsService.updateProject(this.projectId, changes);
      this.project.update(current => current ? { ...current, ...changes } : current);
      this.snack.open('Datos del proyecto actualizados.', 'Cerrar', { duration: 2500 });
      await this.reloadMembers();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudieron guardar los datos del proyecto.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  openQuickEdit(): void {
    const project = this.project();
    if (!project) return;
    const ref = this.dialog.open(ProjectEditDialogComponent, {
      data: { project, clientName: this.clientName() },
      width: '580px',
      maxWidth: '94vw',
      autoFocus: 'first-tabbable'
    });
    ref.afterClosed().subscribe((changes?: Partial<Project>) => {
      if (!changes) return;
      this.project.update(current => {
        if (!current) return current;
        const merged = { ...current, ...changes };
        if (changes.status && !changes.estado) merged.estado = this.estadoFromStatus(changes.status);
        return merged;
      });
      const updated = this.project();
      if (updated) this.fillSummary(updated);
    });
  }

  async addMember(): Promise<void> {
    if (!this.memberUserId) return;
    this.busy.set('member');
    try {
      await this.consultoria.addMember(this.projectId, this.memberUserId, this.memberRole);
      this.memberUserId = '';
      this.memberRole = 'MIEMBRO';
      await this.reloadMembers();
      this.snack.open('Miembro agregado al proyecto.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo agregar el miembro.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async removeMember(member: ProyectoMiembro): Promise<void> {
    if (!window.confirm(`¿Retirar a ${member.staff?.full_name ?? 'este miembro'} del proyecto?`)) return;
    this.busy.set(`member-${member.id}`);
    try {
      await this.consultoria.removeMember(member.id);
      await this.reloadMembers();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo retirar el miembro.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async changeMemberRole(member: ProyectoMiembro, rol: RolProyecto): Promise<void> {
    this.busy.set(`member-${member.id}`);
    try {
      await this.consultoria.updateMemberRole(member.id, rol);
      this.members.update(list => list.map(row => row.id === member.id ? { ...row, rol_proyecto: rol } : row));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cambiar el rol del miembro.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async saveTarifa(member: ProyectoMiembro, value: string): Promise<void> {
    if (!member.staff) return;
    const tarifa = Number(value);
    if (!Number.isFinite(tarifa) || tarifa < 0) {
      this.snack.open('La tarifa debe ser un número mayor o igual a 0.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set(`tarifa-${member.id}`);
    try {
      await this.consultoria.updateTarifa(member.usuario_id, tarifa);
      this.members.update(list => list.map(row => row.id === member.id
        ? { ...row, staff: row.staff ? { ...row.staff, tarifa_hora: tarifa } : row.staff }
        : row));
      this.staff.update(list => list.map(person => person.id === member.usuario_id ? { ...person, tarifa_hora: tarifa } : person));
      this.snack.open('Tarifa actualizada.', 'Cerrar', { duration: 2200 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo actualizar la tarifa.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  private async reloadMembers(): Promise<void> {
    this.members.set(await this.consultoria.listMembers(this.projectId));
  }

  private async reloadDeliverables(): Promise<void> {
    this.deliverables.set(await this.consultoria.listEntregables(this.projectId));
  }

  private async reloadTasks(): Promise<void> {
    this.tasks.set(await this.consultoria.listTareas(this.projectId));
  }

  private async reloadHours(): Promise<void> {
    this.hours.set(await this.consultoria.listHoras(this.projectId));
  }

  private async reloadRfis(): Promise<void> {
    this.rfis.set(await this.consultoria.listRfis(this.projectId));
  }

  private async reloadIncidents(): Promise<void> {
    this.incidents.set(await this.consultoria.listIncidencias(this.projectId));
  }

  openDeliverableForm(): void {
    this.deliverableForm = this.emptyDeliverable();
    this.showDeliverableForm.set(true);
  }

  async createDeliverable(): Promise<void> {
    if (!this.deliverableForm.nombre.trim()) {
      this.snack.open('Escribe el nombre del entregable.', 'Cerrar', { duration: 3500 });
      return;
    }
    if (!Number.isFinite(Number(this.deliverableForm.horas_presupuestadas)) || Number(this.deliverableForm.horas_presupuestadas) < 0) {
      this.snack.open('Las horas presupuestadas deben ser mayores o iguales a 0.', 'Cerrar', { duration: 3500 });
      return;
    }

    this.busy.set('deliverable');
    try {
      await this.consultoria.createEntregable(this.projectId, {
        ...this.deliverableForm,
        horas_presupuestadas: Number(this.deliverableForm.horas_presupuestadas)
      });
      this.showDeliverableForm.set(false);
      await this.reloadDeliverables();
      this.snack.open('Entregable creado.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear el entregable.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  beginRevision(entregable: Entregable): void {
    this.revisionTarget.set(entregable);
    this.revisionFile.set(null);
    this.revisionNotas = '';
  }

  cancelRevision(): void {
    this.revisionTarget.set(null);
    this.revisionFile.set(null);
    this.revisionNotas = '';
  }

  onRevisionFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.revisionFile.set(input.files?.[0] ?? null);
  }

  async submitRevision(): Promise<void> {
    const entregable = this.revisionTarget();
    const file = this.revisionFile();
    if (!entregable || !file) {
      this.snack.open('Selecciona el archivo de la revisión.', 'Cerrar', { duration: 3500 });
      return;
    }

    this.busy.set(`revision-${entregable.id}`);
    try {
      await this.consultoria.uploadRevision(this.projectId, entregable, file, this.revisionNotas);
      this.cancelRevision();
      await this.reloadDeliverables();
      this.snack.open('Revisión cargada y enviada a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cargar la revisión.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  latestRevision(entregable: Entregable): EntregableRevision | null {
    return (entregable.revisiones ?? [])[0] ?? null;
  }

  isPendingApproval(revision: EntregableRevision): boolean {
    return revision.aprobacion?.estado === 'EN_REVISION';
  }

  isApprovedRevision(revision: EntregableRevision): boolean {
    return revision.aprobacion?.estado === 'APROBADO';
  }

  isPublishedRevision(revision: EntregableRevision): boolean {
    return revision.aprobacion?.estado === 'PUBLICADO' || !!revision.publicada_en;
  }

  canApproveRevision(revision: EntregableRevision): boolean {
    return revision.aprobacion?.estado === 'EN_REVISION'
      && this.auth.canApprove('entregable', revision.aprobacion.solicitado_por);
  }

  canPublishRevision(revision: EntregableRevision): boolean {
    return revision.aprobacion?.estado === 'APROBADO' && this.auth.canPublish('entregable');
  }

  revisionRow(entregable: Entregable, revision: EntregableRevision): ApprovalRow | null {
    const approval = revision.aprobacion;
    if (!approval) return null;
    return {
      id: approval.id,
      entidad: 'entregable',
      entidad_id: revision.id,
      version: approval.version,
      estado: approval.estado,
      titulo: `${entregable.nombre} · ${revision.version_label}`,
      obra_id: this.projectId,
      solicitado_por: approval.solicitado_por,
      solicitado_en: approval.solicitado_en ?? null,
      comentario: approval.comentario ?? null
    };
  }

  async approveRevision(entregable: Entregable, revision: EntregableRevision): Promise<void> {
    const row = this.revisionRow(entregable, revision);
    if (!row) return;
    this.busy.set(`revision-${revision.id}`);
    try {
      const state = await this.approvals.approve(row);
      await this.reloadDeliverables();
      this.snack.open(
        state === 'PUBLICADO' ? 'Revisión aprobada y publicada.' : 'Revisión aprobada. Ya puedes publicarla.',
        'Cerrar',
        { duration: 4000 }
      );
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo aprobar la revisión.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async observeRevision(entregable: Entregable, revision: EntregableRevision): Promise<void> {
    const row = this.revisionRow(entregable, revision);
    if (!row) return;
    const comment = window.prompt(`Observación para ${entregable.nombre} · ${revision.version_label}:`);
    if (comment == null) return;
    if (comment.trim().length < 5) {
      this.snack.open('La observación debe tener al menos 5 caracteres.', 'Cerrar', { duration: 3500 });
      return;
    }

    this.busy.set(`revision-${revision.id}`);
    try {
      await this.approvals.observe(row, comment.trim(), [{ seccion_o_campo: 'Entregable', texto: comment.trim() }]);
      await this.reloadDeliverables();
      this.snack.open('Revisión observada. El autor debe corregir y subir una nueva revisión.', 'Cerrar', { duration: 4500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo observar la revisión.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async publishRevision(entregable: Entregable, revision: EntregableRevision): Promise<void> {
    const row = this.revisionRow(entregable, revision);
    if (!row) return;
    if (!window.confirm(`¿Publicar ${entregable.nombre} · ${revision.version_label} para el cliente? La revisión anterior dejará de estar vigente.`)) return;

    this.busy.set(`revision-${revision.id}`);
    try {
      await this.approvals.publish(row);
      await this.reloadDeliverables();
      this.snack.open('Revisión publicada en el portal del cliente.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo publicar la revisión.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openRevisionFile(revision: EntregableRevision): Promise<void> {
    if (!revision.archivo_path) return;
    try {
      const url = await this.consultoria.signedUrl(revision.archivo_path);
      window.open(url, '_blank', 'noopener,noreferrer');
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo abrir el archivo.'), 'Cerrar', { duration: 5000 });
    }
  }

  openTaskForm(): void {
    this.taskForm = this.emptyTask();
    this.showTaskForm.set(true);
  }

  async createTask(): Promise<void> {
    if (!this.taskForm.titulo.trim()) {
      this.snack.open('Escribe el título de la tarea.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set('task');
    try {
      await this.consultoria.createTarea(this.projectId, this.taskForm);
      this.showTaskForm.set(false);
      await this.reloadTasks();
      this.snack.open('Tarea creada.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear la tarea.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async updateTaskStatus(task: TareaEntregable, estado: string): Promise<void> {
    this.busy.set(`task-${task.id}`);
    try {
      await this.consultoria.updateTarea(task.id, { estado: estado as TareaEntregable['estado'] });
      this.tasks.update(list => list.map(row => row.id === task.id ? { ...row, estado: estado as TareaEntregable['estado'] } : row));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cambiar el estado de la tarea.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async deleteTask(task: TareaEntregable): Promise<void> {
    if (!window.confirm(`¿Eliminar la tarea «${task.titulo}»?`)) return;
    this.busy.set(`task-${task.id}`);
    try {
      await this.consultoria.deleteTarea(task.id);
      await this.reloadTasks();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo eliminar la tarea.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  openHoursForm(): void {
    this.hoursForm = this.emptyHours();
    this.hoursForm.usuario_id = this.auth.currentStaff()?.id ?? '';
    this.showHoursForm.set(true);
  }

  async createHours(): Promise<void> {
    const horas = Number(this.hoursForm.horas);
    if (!this.hoursForm.usuario_id) {
      this.snack.open('No se identificó al usuario que registra las horas.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (!Number.isFinite(horas) || horas <= 0 || horas > 24) {
      this.snack.open('Las horas deben ser mayores a 0 y como máximo 24 por día.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set('hours');
    try {
      await this.consultoria.createHoras(this.projectId, {
        ...this.hoursForm,
        horas,
        fecha: this.hoursForm.fecha || this.todayIso()
      });
      this.showHoursForm.set(false);
      await this.reloadHours();
      this.snack.open('Horas registradas y costo calculado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudieron registrar las horas.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async deleteHours(row: RegistroHoras): Promise<void> {
    if (!window.confirm(`¿Eliminar el registro de ${row.horas} h del ${this.dateLabel(row.fecha)}?`)) return;
    this.busy.set(`hours-${row.id}`);
    try {
      await this.consultoria.deleteHoras(row.id);
      await this.reloadHours();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo eliminar el registro de horas.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  openRfiForm(): void {
    this.rfiForm = this.emptyRfi();
    this.showRfiForm.set(true);
  }

  async createRfi(): Promise<void> {
    if (!this.rfiForm.asunto.trim() || !this.rfiForm.pregunta.trim()) {
      this.snack.open('El asunto y la pregunta son obligatorios.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set('rfi');
    try {
      await this.consultoria.createRfi(this.projectId, {
        ...this.rfiForm,
        impacto_costo: Number(this.rfiForm.impacto_costo) || 0,
        impacto_plazo_dias: Number(this.rfiForm.impacto_plazo_dias) || 0
      });
      this.showRfiForm.set(false);
      await this.reloadRfis();
      this.snack.open('Consulta RFI registrada.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la consulta.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  startRfiAnswer(rfi: ConsultaRfi): void {
    this.rfiAnsweringId.set(rfi.id);
    this.rfiAnswerText = rfi.respuesta ?? '';
  }

  async answerRfi(rfi: ConsultaRfi): Promise<void> {
    if (this.rfiAnswerText.trim().length < 3) {
      this.snack.open('Escribe la respuesta de la consulta.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set(`rfi-${rfi.id}`);
    try {
      await this.consultoria.answerRfi(rfi.id, this.rfiAnswerText);
      this.rfiAnsweringId.set(null);
      await this.reloadRfis();
      this.snack.open('Consulta respondida.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo responder la consulta.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async publishRfi(rfi: ConsultaRfi): Promise<void> {
    this.busy.set(`rfi-${rfi.id}`);
    try {
      await this.consultoria.publishRfi(rfi.id);
      await this.reloadRfis();
      this.snack.open('Consulta publicada para el cliente.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo publicar la consulta.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async closeRfi(rfi: ConsultaRfi): Promise<void> {
    this.busy.set(`rfi-${rfi.id}`);
    try {
      await this.consultoria.setRfiEstado(rfi.id, 'CERRADA');
      await this.reloadRfis();
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cerrar la consulta.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  openIncidentForm(): void {
    this.incidentForm = this.emptyIncident();
    this.showIncidentForm.set(true);
  }

  async createIncident(): Promise<void> {
    if (!this.incidentForm.descripcion.trim()) {
      this.snack.open('Describe la incidencia BIM.', 'Cerrar', { duration: 3500 });
      return;
    }
    this.busy.set('incident');
    try {
      await this.consultoria.createIncidencia(this.projectId, this.incidentForm);
      this.showIncidentForm.set(false);
      await this.reloadIncidents();
      this.snack.open('Incidencia registrada.', 'Cerrar', { duration: 2500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la incidencia.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async updateIncidentStatus(incident: IncidenciaBim, estado: string): Promise<void> {
    this.busy.set(`incident-${incident.id}`);
    try {
      await this.consultoria.updateIncidencia(incident.id, estado as IncidenciaBim['estado']);
      this.incidents.update(list => list.map(row => row.id === incident.id ? { ...row, estado: estado as IncidenciaBim['estado'] } : row));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cambiar el estado de la incidencia.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openDocument(doc: ProyectoDocumento): Promise<void> {
    if (!doc.storage_path) return;
    try {
      const bucket = doc.storage_path.startsWith('entregables/') ? 'entregables' : 'contracts';
      const url = await this.consultoria.signedUrl(doc.storage_path, 3600, bucket);
      window.open(url, '_blank', 'noopener,noreferrer');
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo abrir el documento.'), 'Cerrar', { duration: 5000 });
    }
  }

  publishedCount(): number {
    return this.deliverables().filter(entregable =>
      (entregable.revisiones ?? []).some(revision => this.isPublishedRevision(revision))
    ).length;
  }

  tasksByEstado(estado: string): TareaEntregable[] {
    return this.tasks().filter(task => task.estado === estado);
  }

  approvalLabel(revision: EntregableRevision): string {
    return revision.aprobacion ? APPROVAL_STATE_LABELS[revision.aprobacion.estado] : 'Sin aprobación';
  }

  approvalTone(revision: EntregableRevision): ChipTone {
    switch (revision.aprobacion?.estado) {
      case 'EN_REVISION': return 'warn';
      case 'OBSERVADO': return 'bad';
      case 'APROBADO': return 'teal';
      case 'PUBLICADO': return 'ok';
      case 'ANULADO': return 'neutral';
      default: return 'neutral';
    }
  }

  clientRevisionTone(revision: EntregableRevision): ChipTone {
    switch (revision.cliente_estado) {
      case 'CONFORME': return 'ok';
      case 'OBSERVADO': return 'bad';
      default: return 'neutral';
    }
  }

  taskTone(estado: string): ChipTone {
    switch (estado) {
      case 'EN_PROCESO': return 'teal';
      case 'BLOQUEADA': return 'bad';
      case 'HECHA': return 'ok';
      default: return 'neutral';
    }
  }

  rfiTone(estado: string): ChipTone {
    switch (estado) {
      case 'ENVIADA': return 'warn';
      case 'RESPONDIDA': return 'teal';
      case 'CERRADA': return 'ok';
      default: return 'neutral';
    }
  }

  incidentTone(estado: string): ChipTone {
    switch (estado) {
      case 'EN_REVISION': return 'warn';
      case 'RESUELTA': return 'teal';
      case 'CERRADA': return 'ok';
      default: return 'bad';
    }
  }

  projectTone(): ChipTone {
    const estado = this.project()?.estado ?? 'PLANIFICADO';
    return ESTADO_PROYECTO_TONE[estado];
  }

  projectEstadoLabel(): string {
    const estado = this.project()?.estado ?? 'PLANIFICADO';
    return ESTADO_PROYECTO_LABELS[estado];
  }

  tipoLabel(): string {
    const linea = this.project()?.linea_negocio ?? this.project()?.contract?.linea_negocio;
    if (linea === 'OBRA') return 'Obra civil';
    if (linea === 'ALQUILER') return 'Alquiler de maquinaria';
    if (linea === 'MIXTO') return 'Consultoría + obra';
    switch (this.project()?.tipo) {
      case 'OBRA': return 'Obra civil';
      case 'MIXTO': return 'Consultoría + obra';
      default: return 'Consultoría BIM';
    }
  }

  lineaLabel(): string {
    const linea = this.project()?.linea_negocio ?? this.project()?.contract?.linea_negocio;
    return linea === 'MAQUINARIA' ? 'ALQUILER' : String(linea ?? this.project()?.tipo ?? '—');
  }

  unidadLabel(unidad?: string | null): string {
    return unidadLabel(unidad ?? 'glb');
  }

  entregableName(id?: string | null): string {
    if (!id) return 'Sin entregable';
    const row = this.deliverables().find(item => item.id === id);
    return row ? (row.codigo ? `${row.codigo} · ${row.nombre}` : row.nombre) : 'Entregable';
  }

  personName(id?: string | null): string {
    if (!id) return 'Sin asignar';
    return this.staff().find(person => person.id === id)?.full_name ?? 'Sin asignar';
  }

  money(value: number, currency = this.monedaOperacion()): string {
    const formatted = Number(value || 0).toLocaleString('es-PE', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    return currency === 'PEN' ? `S/ ${formatted}` : `${currency} ${formatted}`;
  }

  number(value: number, decimals = 1): string {
    return Number(value || 0).toLocaleString('es-PE', { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
  }

  pctOf(value: number, total: number): number {
    if (!total) return 0;
    return Math.min(100, Math.round((value / total) * 100));
  }

  dateLabel(value?: string | null): string {
    if (!value) return '—';
    const date = new Date(value.length <= 10 ? `${value}T00:00:00` : value);
    if (Number.isNaN(date.getTime())) return value;
    return date.toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  bytesLabel(value?: number | null): string {
    if (!value) return '—';
    if (value < 1024) return `${value} B`;
    if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
    return `${(value / (1024 * 1024)).toFixed(1)} MB`;
  }

  daysLabel(value?: string | null): string {
    if (!value) return '—';
    const target = new Date(`${value}T00:00:00`);
    if (Number.isNaN(target.getTime())) return value;
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    const days = Math.round((target.getTime() - today.getTime()) / 86400000);
    if (days < 0) return `${Math.abs(days)} d. vencido`;
    if (days === 0) return 'Hoy';
    return `En ${days} d.`;
  }

  isOverdue(value?: string | null): boolean {
    if (!value) return false;
    const target = new Date(`${value}T00:00:00`);
    if (Number.isNaN(target.getTime())) return false;
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    return target.getTime() < today.getTime();
  }

  todayIso(): string {
    const date = new Date();
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    return `${date.getFullYear()}-${month}-${day}`;
  }

  private emptySummary(): SummaryForm {
    return {
      tipo: 'CONSULTORIA',
      estado: 'EN_EJECUCION',
      ubicacion: '',
      ubigeo: '',
      latitud: null,
      longitud: null,
      responsable_id: '',
      fecha_inicio: '',
      fecha_fin: ''
    };
  }

  private emptyDeliverable(): EntregableDraft {
    return {
      codigo: '',
      nombre: '',
      especialidad: 'ARQUITECTURA',
      formato: 'RVT',
      fecha_comprometida: '',
      responsable_id: '',
      horas_presupuestadas: 0
    };
  }

  private emptyTask(): TareaDraft {
    return {
      titulo: '',
      descripcion: '',
      entregable_id: '',
      responsable_id: '',
      fecha_limite: ''
    };
  }

  private emptyHours(): HorasDraft {
    return {
      usuario_id: '',
      entregable_id: '',
      tarea_id: '',
      fecha: this.todayIso(),
      horas: 1,
      notas: ''
    };
  }

  private emptyRfi(): RfiDraft {
    return {
      asunto: '',
      pregunta: '',
      fecha_limite: '',
      impacto_plazo_dias: 0,
      impacto_costo: 0
    };
  }

  private emptyIncident(): IncidenciaDraft {
    return {
      especialidad: 'COORDINACION',
      descripcion: ''
    };
  }
}
