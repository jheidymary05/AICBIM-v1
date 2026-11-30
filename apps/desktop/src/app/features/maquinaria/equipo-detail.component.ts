import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { MaquinariaService } from '../../core/services/maquinaria.service';
import {
  AsignacionDraft,
  AsignacionEquipo,
  AsignacionModalidad,
  ClienteRef,
  CombustibleDraft,
  CombustibleMovimiento,
  CostoObra,
  DocumentoDraft,
  DocumentoEquipoTipo,
  Equipo,
  EquipoDocumento,
  EquipoDraft,
  EquipoEstado,
  EquipoPropiedad,
  MantenimientoTipo,
  ObraRef,
  Operador,
  OrdenDraft,
  OrdenTrabajo,
  ParteMaquinaria,
  ParteMaquinariaDraft,
  PlanDraft,
  PlanIntervalo,
  PlanMantenimiento,
  Proveedor,
  TipoMedidor
} from '../../core/models/maquinaria.model';
import { ChipTone } from '../../core/ui/status';
import { errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type Tab = 'ficha' | 'documentos' | 'asignaciones' | 'partes' | 'combustible' | 'mantenimiento' | 'costos';

const ESTADO_LABELS: Record<string, string> = {
  DISPONIBLE: 'Disponible',
  ASIGNADO: 'Asignado',
  AVERIADO: 'Averiado',
  EN_MANTENIMIENTO: 'En mantenimiento',
  FUERA_SERVICIO: 'Fuera de servicio',
  DE_BAJA: 'De baja',
  BORRADOR: 'Borrador',
  EN_REVISION: 'En revisión',
  OBSERVADO: 'Observado',
  APROBADO: 'Aprobado',
  ANULADO: 'Anulado',
  ACTIVA: 'Activa',
  FINALIZADA: 'Finalizada',
  CANCELADA: 'Cancelada',
  ABIERTA: 'Abierta',
  EN_PROCESO: 'En proceso',
  CERRADA: 'Cerrada'
};

const ESTADO_TONES: Record<string, ChipTone> = {
  DISPONIBLE: 'ok',
  ASIGNADO: 'teal',
  AVERIADO: 'bad',
  EN_MANTENIMIENTO: 'warn',
  FUERA_SERVICIO: 'bad',
  DE_BAJA: 'neutral',
  BORRADOR: 'neutral',
  EN_REVISION: 'warn',
  OBSERVADO: 'warn',
  APROBADO: 'ok',
  ANULADO: 'bad',
  ACTIVA: 'teal',
  FINALIZADA: 'neutral',
  CANCELADA: 'bad',
  ABIERTA: 'warn',
  EN_PROCESO: 'teal',
  CERRADA: 'ok'
};

const PROPIEDAD_LABELS: Record<EquipoPropiedad, string> = {
  PROPIO: 'Propio',
  ALQUILADO_A_TERCERO: 'Alquilado a tercero',
  ALQUILADO_DE_TERCERO: 'Alquilado de tercero'
};

const MODALIDAD_LABELS: Record<AsignacionModalidad, string> = {
  INTERNA: 'Interna',
  ALQUILER_TERCERO: 'Alquiler a tercero',
  ALQUILER_RECIBIDO: 'Alquiler recibido'
};

function dateToday(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

function nextMonth(): string {
  const date = new Date();
  date.setMonth(date.getMonth() + 1);
  return date.toISOString().slice(0, 10);
}

@Component({
  selector: 'app-equipo-detail',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './equipo-detail.component.html',
  styleUrl: './equipo-detail.component.scss'
})
export class EquipoDetailComponent implements OnInit {
  private readonly route = inject(ActivatedRoute);
  private readonly service = inject(MaquinariaService);
  private readonly auth = inject(AuthService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly snack = inject(MatSnackBar);

  readonly equipoId = this.route.snapshot.paramMap.get('id') ?? '';

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'ficha', label: 'Ficha', icon: 'dashboard' },
    { key: 'documentos', label: 'Documentos', icon: 'folder' },
    { key: 'asignaciones', label: 'Asignaciones', icon: 'assignment_ind' },
    { key: 'partes', label: 'Partes diarios', icon: 'assignment' },
    { key: 'combustible', label: 'Combustible', icon: 'local_gas_station' },
    { key: 'mantenimiento', label: 'Mantenimiento', icon: 'build' },
    { key: 'costos', label: 'Costos', icon: 'payments' }
  ];

  readonly isLoading = signal(true);
  readonly loadingError = signal<string | null>(null);
  readonly dataWarning = signal<string | null>(null);
  readonly busy = signal<string | null>(null);
  readonly activeTab = signal<Tab>('ficha');
  readonly online = this.connectivity.online;

  readonly equipo = signal<Equipo | null>(null);
  readonly documentos = signal<EquipoDocumento[]>([]);
  readonly asignaciones = signal<AsignacionEquipo[]>([]);
  readonly partes = signal<ParteMaquinaria[]>([]);
  readonly combustible = signal<CombustibleMovimiento[]>([]);
  readonly planes = signal<PlanMantenimiento[]>([]);
  readonly ordenes = signal<OrdenTrabajo[]>([]);
  readonly costos = signal<CostoObra[]>([]);
  readonly operadores = signal<Operador[]>([]);
  readonly obras = signal<ObraRef[]>([]);
  readonly proveedores = signal<Proveedor[]>([]);
  readonly clientes = signal<ClienteRef[]>([]);

  readonly isGerente = computed(() => this.auth.roles().includes('GER'));
  readonly canManage = computed(() =>
    this.auth.can('maquinaria.editar') || this.auth.can('maquinaria.crear') || this.isGerente()
  );
  readonly canParte = computed(() =>
    this.auth.can('parte_maquinaria.crear') || this.auth.can('parte_maquinaria.editar')
  );
  readonly canMant = computed(() =>
    this.auth.can('mantenimiento.crear') || this.auth.can('mantenimiento.editar')
  );

  readonly labels = ESTADO_LABELS;
  readonly propiedadLabels = PROPIEDAD_LABELS;
  readonly modalidadLabels = MODALIDAD_LABELS;
  readonly propiedades = Object.keys(PROPIEDAD_LABELS) as EquipoPropiedad[];
  readonly equipoEstados: EquipoEstado[] = ['DISPONIBLE', 'ASIGNADO', 'AVERIADO', 'EN_MANTENIMIENTO', 'FUERA_SERVICIO', 'DE_BAJA'];
  readonly medidores: TipoMedidor[] = ['HOROMETRO', 'KILOMETRAJE', 'DIAS'];
  readonly tiposEquipo = [
    'EXCAVADORA', 'CARGADOR_FRONTAL', 'RETROEXCAVADORA', 'MOTONIVELADORA',
    'RODILLO_COMPACTADOR', 'MINICARGADOR', 'GRUA', 'CAMION', 'VOLQUETE',
    'CAMIONETA', 'FURGONETA', 'COMPRESORA', 'GENERADOR', 'MONTACARGA',
    'ANDAMIO', 'HERRAMIENTA', 'OTRO'
  ];
  readonly modalidades: AsignacionModalidad[] = ['INTERNA', 'ALQUILER_TERCERO', 'ALQUILER_RECIBIDO'];
  readonly documentoTipos: DocumentoEquipoTipo[] = ['SOAT', 'REVISION_TECNICA', 'TARJETA_PROPIEDAD', 'CERTIFICADO', 'SEGURO', 'POLIZA', 'PERMISO', 'CONTRATO', 'CALIBRACION', 'CERTIFICADO_OPERATIVIDAD', 'OTRO'];
  readonly mantenimientoTipos: MantenimientoTipo[] = ['PREVENTIVO', 'CORRECTIVO', 'INSPECCION'];
  readonly planIntervalos: PlanIntervalo[] = ['HORAS', 'KILOMETROS', 'DIAS'];

  readonly asignacionActiva = computed(() =>
    this.asignaciones().find(row => row.estado === 'ACTIVA') ?? null
  );
  readonly documentosVencidos = computed(() =>
    this.documentos().filter(row => !!row.fecha_vencimiento && row.fecha_vencimiento < dateToday()).length
  );
  readonly ordenesAbiertas = computed(() =>
    this.ordenes().filter(row => ['ABIERTA', 'EN_PROCESO'].includes(row.estado)).length
  );

  equipoForm: EquipoDraft = this.emptyEquipo();
  docForm: DocumentoDraft = this.emptyDoc();
  asigForm: AsignacionDraft = this.emptyAsignacion();
  parteForm: ParteMaquinariaDraft = this.emptyParte();
  combForm: CombustibleDraft = this.emptyCombustible();
  planForm: PlanDraft = this.emptyPlan();
  ordenForm: OrdenDraft = this.emptyOrden();

  showDocForm = signal(false);
  showAsigForm = signal(false);
  showParteForm = signal(false);
  showCombForm = signal(false);
  showPlanForm = signal(false);
  showOrdenForm = signal(false);

  docFile: File | null = null;
  parteFoto: File | null = null;

  async ngOnInit(): Promise<void> {
    const tab = this.route.snapshot.queryParamMap.get('tab');
    if (tab && this.tabs.some(item => item.key === tab)) {
      this.activeTab.set(tab as Tab);
    }
    await this.load();
  }

  async load(): Promise<void> {
    this.isLoading.set(true);
    this.loadingError.set(null);
    const results = await Promise.allSettled([
      this.service.getEquipo(this.equipoId),
      this.service.listDocumentos(this.equipoId),
      this.service.listAsignaciones(this.equipoId),
      this.service.listPartes(this.equipoId),
      this.service.listCombustible(this.equipoId),
      this.service.listPlanes(this.equipoId),
      this.service.listOrdenes(this.equipoId),
      this.service.listCostos(this.equipoId),
      this.service.listOperadores(),
      this.service.listObras(),
      this.service.listProveedores(),
      this.service.listClientes()
    ]);
    const [equipo, documentos, asignaciones, partes, combustible, planes, ordenes, costos, operadores, obras, proveedores, clientes] = results;

    if (equipo.status === 'rejected') {
      this.loadingError.set(errorText(equipo.reason, 'No se pudo cargar el equipo.'));
      this.isLoading.set(false);
      return;
    }

    this.equipo.set(equipo.value);
    this.equipoForm = this.toDraft(equipo.value);
    if (documentos.status === 'fulfilled') this.documentos.set(documentos.value);
    if (asignaciones.status === 'fulfilled') this.asignaciones.set(asignaciones.value);
    if (partes.status === 'fulfilled') this.partes.set(partes.value);
    if (combustible.status === 'fulfilled') this.combustible.set(combustible.value);
    if (planes.status === 'fulfilled') this.planes.set(planes.value);
    if (ordenes.status === 'fulfilled') this.ordenes.set(ordenes.value);
    if (costos.status === 'fulfilled') this.costos.set(costos.value);
    if (operadores.status === 'fulfilled') this.operadores.set(operadores.value);
    if (obras.status === 'fulfilled') this.obras.set(obras.value);
    if (proveedores.status === 'fulfilled') this.proveedores.set(proveedores.value);
    if (clientes.status === 'fulfilled') this.clientes.set(clientes.value);

    const failed = results.filter(result => result.status === 'rejected');
    this.dataWarning.set(failed.length
      ? errorText((failed[0] as PromiseRejectedResult).reason, 'Algunas secciones no se pudieron cargar.')
      : null);
    this.isLoading.set(false);
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  label(value: string | null | undefined): string {
    return value ? (ESTADO_LABELS[value] ?? value) : 'Sin estado';
  }

  tone(value: string | null | undefined): ChipTone {
    return value ? (ESTADO_TONES[value] ?? 'neutral') : 'neutral';
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 2
    }).format(Number(value ?? 0));
  }

  number(value: number | null | undefined, digits = 1): string {
    return new Intl.NumberFormat('es-PE', { maximumFractionDigits: digits }).format(Number(value ?? 0));
  }

  clienteLabel(cliente: ClienteRef | null | undefined): string {
    return cliente?.company_name || cliente?.full_name || 'Cliente';
  }

  obraLabel(obra: ObraRef | null | undefined): string {
    return obra?.project_code ? `${obra.project_code} · ${obra.title}` : (obra?.title ?? 'Obra');
  }

  isVencido(value: string | null): boolean {
    return !!value && value < dateToday();
  }

  async saveEquipo(): Promise<void> {
    if (!this.isGerente()) {
      const precioKeys = [
        'tarifa_interna_hora', 'tarifa_comercial_hora', 'tarifa_comercial_dia',
        'costo_operador_hora', 'costo_combustible_hora',
        'costo_mantenimiento_hora', 'costo_depreciacion_hora'
      ] as const;
      const formValues = this.equipoForm as unknown as Record<string, unknown>;
      const equipoValues = (this.equipo() ?? {}) as unknown as Record<string, unknown>;
      const precioCambio = precioKeys.some(key =>
        Number(formValues[key] ?? 0) !== Number(equipoValues[key] ?? 0)
      );
      if (precioCambio) {
        this.snack.open('Solo Gerencia puede fijar tarifas y costos.', 'Cerrar', { duration: 4000 });
        return;
      }
    }
    if (!this.equipoForm.codigo.trim() || !this.equipoForm.nombre.trim()) {
      this.snack.open('Completa el código y el nombre del equipo.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('equipo');
    try {
      await this.service.updateEquipo(this.equipoId, this.equipoForm);
      const updated = await this.service.getEquipo(this.equipoId);
      this.equipo.set(updated);
      this.equipoForm = this.toDraft(updated);
      this.snack.open('Ficha actualizada.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar la ficha.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  onDocFile(event: Event): void {
    this.docFile = (event.target as HTMLInputElement).files?.[0] ?? null;
  }

  onParteFoto(event: Event): void {
    this.parteFoto = (event.target as HTMLInputElement).files?.[0] ?? null;
  }

  openDocForm(): void {
    this.docForm = this.emptyDoc();
    this.docFile = null;
    this.showDocForm.set(true);
  }

  async createDocumento(): Promise<void> {
    if (!this.docForm.nombre.trim()) {
      this.snack.open('Indica el nombre del documento.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.docForm.fecha_emision && this.docForm.fecha_vencimiento
        && this.docForm.fecha_vencimiento < this.docForm.fecha_emision) {
      this.snack.open('El vencimiento no puede ser anterior a la emisión.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('documento');
    try {
      let path: string | null = null;
      if (this.docFile) {
        if (!this.online()) throw new Error('Subir archivos requiere conexión.');
        path = await this.service.uploadArchivo(this.equipoId, 'documentos', this.docFile);
      }
      await this.service.createDocumento(this.equipoId, this.docForm, path);
      this.documentos.set(await this.service.listDocumentos(this.equipoId));
      this.showDocForm.set(false);
      this.docFile = null;
      this.snack.open('Documento registrado.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el documento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async deleteDocumento(row: EquipoDocumento): Promise<void> {
    this.busy.set(`doc-${row.id}`);
    try {
      await this.service.deleteDocumento(row);
      this.documentos.set(await this.service.listDocumentos(this.equipoId));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo eliminar el documento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openDocumento(row: EquipoDocumento): Promise<void> {
    if (!row.storage_path) return;
    this.busy.set(`open-${row.id}`);
    try {
      const url = await this.service.signedUrl(row.storage_path);
      window.open(url, '_blank', 'noopener');
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo abrir el documento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openAsignacionForm(): void {
    this.asigForm = this.emptyAsignacion();
    this.showAsigForm.set(true);
  }

  async createAsignacion(): Promise<void> {
    if (this.asigForm.fecha_fin_prevista < this.asigForm.fecha_inicio) {
      this.snack.open('La fecha fin prevista no puede ser anterior al inicio.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.asigForm.modalidad !== 'ALQUILER_TERCERO' && !this.asigForm.obra_id) {
      this.snack.open('Selecciona la obra de la asignación.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.asigForm.modalidad === 'ALQUILER_TERCERO' && !this.asigForm.cliente_id) {
      this.snack.open('Selecciona el cliente para el alquiler a tercero.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.asigForm.modalidad === 'ALQUILER_RECIBIDO' && !this.asigForm.proveedor_id) {
      this.snack.open('Selecciona el proveedor del alquiler recibido.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.asigForm.forzado_por_gerencia && !this.asigForm.motivo_forzado.trim()) {
      this.snack.open('Indica el motivo de la autorización excepcional.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('asignacion');
    try {
      await this.service.createAsignacion(this.equipoId, this.asigForm);
      this.asignaciones.set(await this.service.listAsignaciones(this.equipoId));
      this.showAsigForm.set(false);
      this.snack.open('Asignación registrada.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la asignación.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async closeAsignacion(row: AsignacionEquipo): Promise<void> {
    this.busy.set(`asig-${row.id}`);
    try {
      await this.service.closeAsignacion(row);
      this.asignaciones.set(await this.service.listAsignaciones(this.equipoId));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cerrar la asignación.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openParteForm(): void {
    this.activeTab.set('partes');
    const active = this.asignacionActiva();
    this.parteForm = this.emptyParte();
    this.parteForm.asignacion_id = active?.id ?? '';
    this.parteForm.obra_id = active?.obra_id ? String(active.obra_id) : '';
    this.parteForm.operador_id = active?.operador_id ?? '';
    this.parteFoto = null;
    this.showParteForm.set(true);
  }

  onParteAsignacionChange(): void {
    const selected = this.asignaciones().find(row => row.id === this.parteForm.asignacion_id);
    if (!selected) return;
    this.parteForm.obra_id = selected.obra_id ? String(selected.obra_id) : '';
    this.parteForm.operador_id = selected.operador_id ?? '';
  }

  async createParte(): Promise<void> {
    const equipo = this.equipo();
    if (!equipo) return;
    const asignacion = this.asignaciones().find(row => row.id === this.parteForm.asignacion_id) ?? null;
    if (!asignacion && !this.parteForm.obra_id) {
      this.snack.open('Selecciona una asignación o una obra.', 'Cerrar', { duration: 4000 });
      return;
    }
    const inicial = Number(this.parteForm.horometro_inicial ?? 0);
    const final = Number(this.parteForm.horometro_final ?? 0);
    if (final <= inicial) {
      this.snack.open('La lectura final debe ser mayor que la inicial.', 'Cerrar', { duration: 4000 });
      return;
    }
    const diferencia = final - inicial;
    const horas = equipo.tipo_medidor === 'KILOMETRAJE'
      ? Number(this.parteForm.horas_trabajadas || 0) || diferencia
      : diferencia;
    if (horas <= 0 || horas > 24) {
      this.snack.open('Las horas trabajadas deben ser mayores a 0 y no superar 24.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (horas + Number(this.parteForm.horas_espera ?? 0) + Number(this.parteForm.horas_paradas_falla ?? 0) > 24) {
      this.snack.open('La suma de horas trabajadas, espera y falla no puede superar 24.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (this.partes().some(row => row.fecha === this.parteForm.fecha)) {
      this.snack.open('Ya existe un parte para esa fecha.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('parte');
    try {
      if (this.parteFoto) {
        if (!this.online()) throw new Error('Adjuntar la foto del horómetro requiere conexión.');
        this.parteForm.foto_horometro_path = await this.service.uploadArchivo(this.equipoId, 'partes', this.parteFoto);
      }
      await this.service.createParte(equipo, this.parteForm, asignacion);
      this.partes.set(await this.service.listPartes(this.equipoId));
      const updated = await this.service.getEquipo(this.equipoId);
      this.equipo.set(updated);
      this.showParteForm.set(false);
      this.parteFoto = null;
      this.snack.open('Parte diario registrado.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el parte.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  canSendParte(row: ParteMaquinaria): boolean {
    return this.online()
      && (this.auth.can('parte_maquinaria.enviar') || this.auth.roles().includes('GER'))
      && ['BORRADOR', 'OBSERVADO'].includes(row.estado);
  }

  async enviarParte(row: ParteMaquinaria): Promise<void> {
    this.busy.set(`parte-${row.id}`);
    try {
      await this.service.enviarParte(this.equipoId, row.id);
      this.partes.set(await this.service.listPartes(this.equipoId));
      this.snack.open('Parte enviado a aprobación.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar el parte.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openCombForm(): void {
    this.combForm = this.emptyCombustible();
    this.showCombForm.set(true);
  }

  async createCombustible(): Promise<void> {
    if (Number(this.combForm.galones ?? 0) <= 0) {
      this.snack.open('Ingresa los galones despachados.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('combustible');
    try {
      await this.service.createCombustible(this.equipoId, this.combForm);
      this.combustible.set(await this.service.listCombustible(this.equipoId));
      this.showCombForm.set(false);
      this.snack.open('Movimiento de combustible registrado.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el combustible.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openPlanForm(): void {
    this.planForm = this.emptyPlan();
    this.showPlanForm.set(true);
  }

  async savePlan(): Promise<void> {
    if (!this.planForm.nombre.trim() || Number(this.planForm.intervalo_valor ?? 0) <= 0) {
      this.snack.open('Completa el nombre y el intervalo del plan.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('plan');
    try {
      await this.service.savePlan(this.equipoId, this.planForm);
      this.planes.set(await this.service.listPlanes(this.equipoId));
      this.showPlanForm.set(false);
      this.snack.open('Plan de mantenimiento guardado.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar el plan.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openOrdenForm(): void {
    this.ordenForm = this.emptyOrden();
    this.showOrdenForm.set(true);
  }

  async createOrden(): Promise<void> {
    if (!this.ordenForm.descripcion.trim()) {
      this.snack.open('Describe el trabajo a realizar.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('orden');
    try {
      await this.service.createOrden(this.equipoId, this.ordenForm);
      this.ordenes.set(await this.service.listOrdenes(this.equipoId));
      this.showOrdenForm.set(false);
      this.snack.open('Orden de trabajo creada.', 'Cerrar', { duration: 4000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear la orden.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async closeOrden(row: OrdenTrabajo): Promise<void> {
    this.busy.set(`orden-${row.id}`);
    try {
      await this.service.closeOrden(this.equipoId, row.id);
      this.ordenes.set(await this.service.listOrdenes(this.equipoId));
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cerrar la orden.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  private toDraft(equipo: Equipo): EquipoDraft {
    return {
      codigo: equipo.codigo,
      codigo_interno: equipo.codigo_interno ?? '',
      nombre: equipo.nombre,
      tipo: equipo.tipo ?? '',
      clase: equipo.clase ?? '',
      marca: equipo.marca ?? '',
      modelo: equipo.modelo ?? '',
      anio: equipo.anio,
      serie_chasis: equipo.serie_chasis ?? '',
      placa: equipo.placa ?? '',
      propiedad: equipo.propiedad,
      proveedor_id: equipo.proveedor_id ?? '',
      valor_adquisicion: equipo.valor_adquisicion,
      vida_util: equipo.vida_util,
      tipo_medidor: equipo.tipo_medidor,
      lectura_actual: equipo.lectura_actual,
      tarifa_interna_hora: equipo.tarifa_interna_hora,
      tarifa_comercial_hora: equipo.tarifa_comercial_hora,
      tarifa_comercial_dia: equipo.tarifa_comercial_dia,
      costo_operador_hora: equipo.costo_operador_hora,
      costo_combustible_hora: equipo.costo_combustible_hora,
      costo_mantenimiento_hora: equipo.costo_mantenimiento_hora,
      costo_depreciacion_hora: equipo.costo_depreciacion_hora,
      estado: equipo.estado,
      activo: equipo.activo
    };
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

  private emptyDoc(): DocumentoDraft {
    return {
      tipo: 'SOAT',
      nombre: '',
      numero_documento: '',
      entidad_emisora: '',
      fecha_emision: '',
      fecha_vencimiento: '',
      obligatorio: true,
      observacion: ''
    };
  }

  private emptyAsignacion(): AsignacionDraft {
    return {
      modalidad: 'INTERNA',
      obra_id: '',
      cliente_id: '',
      proveedor_id: '',
      operador_id: '',
      fecha_inicio: dateToday(),
      fecha_fin_prevista: nextMonth(),
      tarifa_unidad: 0,
      con_operador: true,
      con_combustible: false,
      forzado_por_gerencia: false,
      motivo_forzado: '',
      observacion: ''
    };
  }

  private emptyParte(): ParteMaquinariaDraft {
    const equipo = this.equipo();
    return {
      fecha: dateToday(),
      asignacion_id: '',
      operador_id: '',
      obra_id: '',
      partida_id: '',
      frente_trabajo: '',
      horometro_inicial: equipo?.lectura_actual ?? 0,
      horometro_final: equipo?.lectura_actual ?? 0,
      horas_trabajadas: 0,
      horas_espera: 0,
      horas_paradas_falla: 0,
      combustible_galones: 0,
      actividades: '',
      firma_operador_path: '',
      firma_residente_path: '',
      foto_horometro_path: ''
    };
  }

  private emptyCombustible(): CombustibleDraft {
    return {
      tipo: 'DESPACHO',
      fecha: dateToday(),
      galones: 0,
      precio_unitario: 0,
      lectura_medidor: this.equipo()?.lectura_actual ?? null,
      proveedor_id: '',
      obra_id: '',
      observacion: ''
    };
  }

  private emptyPlan(): PlanDraft {
    return {
      nombre: '',
      tipo_intervalo: 'HORAS',
      intervalo_valor: 250,
      alerta_antes: 20,
      observacion: ''
    };
  }

  private emptyOrden(): OrdenDraft {
    return {
      tipo: 'PREVENTIVO',
      plan_id: '',
      obra_id: '',
      proveedor_id: '',
      responsable_id: '',
      fecha_apertura: dateToday(),
      descripcion: '',
      reporte_falla: '',
      observacion: ''
    };
  }
}
