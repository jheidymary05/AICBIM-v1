import { Component, ElementRef, HostListener, OnInit, ViewChild, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatDialog } from '@angular/material/dialog';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ContractsService, contractErrorText, contractPdfErrorText } from '../../core/services/contracts.service';
import { ComplementosService } from '../../core/services/complementos.service';
import { displayNameOf } from '../../core/services/clients.service';
import { DesktopService } from '../../core/services/desktop.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { DocumentViewerComponent } from '../../shared/document-viewer.component';
import { CartaFianza, EstadoCartaFianza, TipoCartaFianza } from '../../core/models/complementos.model';
import {
  Contract,
  ContractClient,
  ContractDocumentRef,
  ContractDraft,
  ContractLineaNegocio,
  ContractModalidad,
  ContractProjectRef,
  ContractServiceLine,
  ContractStatus
} from '../../core/models/contract.model';
import { contractStatus, projectStatus, serviceLine } from '../../core/ui/status';
import { clampPercent, errorText, initialsOf, relativeDate } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type StatusFilter = ContractStatus | 'todos';
type LineFilter = ContractServiceLine | 'todas';

interface ContractForm {
  client_id: string;
  contract_number: string;
  service_line: ContractServiceLine;
  linea_negocio: ContractLineaNegocio;
  modalidad: ContractModalidad;
  title: string;
  signed_date: string;
  total_amount: string;
  status: ContractStatus;
}

const EMPTY_FORM: ContractForm = {
  client_id: '',
  contract_number: '',
  service_line: 'consultoria',
  linea_negocio: 'BIM',
  modalidad: 'POR_HORAS',
  title: '',
  signed_date: '',
  total_amount: '',
  status: 'activo'
};

function comercialDefaults(serviceLine: ContractServiceLine): {
  linea_negocio: ContractLineaNegocio;
  modalidad: ContractModalidad;
} {
  switch (serviceLine) {
    case 'obra': return { linea_negocio: 'OBRA', modalidad: 'PRECIOS_UNITARIOS' };
    case 'alquiler': return { linea_negocio: 'ALQUILER', modalidad: 'ALQUILER' };
    case 'mixto': return { linea_negocio: 'MIXTO', modalidad: 'PRECIOS_UNITARIOS' };
    default: return { linea_negocio: 'BIM', modalidad: 'POR_HORAS' };
  }
}

@Component({
  selector: 'app-contracts-list',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './contracts-list.component.html'
})
export class ContractsListComponent implements OnInit {
  private contractsService = inject(ContractsService);
  private complementos = inject(ComplementosService);
  private dialog = inject(MatDialog);
  private desktop = inject(DesktopService);
  private connectivity = inject(ConnectivityService);
  private snack = inject(MatSnackBar);
  private route = inject(ActivatedRoute);

  readonly nameOf = displayNameOf;
  readonly statusOf = contractStatus;
  readonly projectStatusOf = projectStatus;
  readonly lineOf = serviceLine;
  readonly initials = initialsOf;
  readonly ago = relativeDate;

  @ViewChild('pdfInput') pdfInput?: ElementRef<HTMLInputElement>;

  readonly statusFilters: { key: StatusFilter; label: string }[] = [
    { key: 'todos', label: 'Todos' },
    { key: 'activo', label: 'Activos' },
    { key: 'finalizado', label: 'Finalizados' },
    { key: 'suspendido', label: 'Suspendidos' }
  ];

  isLoading = signal(true);
  contracts = signal<Contract[]>([]);
  clients = signal<ContractClient[]>([]);
  projects = signal<ContractProjectRef[]>([]);
  documents = signal<ContractDocumentRef[]>([]);
  pdfReady = signal(true);

  statusFilter = signal<StatusFilter>('todos');
  lineFilter = signal<LineFilter>('todas');
  unassignedOnly = signal(false);
  clientFilter = signal<string | null>(null);
  search = signal('');
  expandedId = signal<string | null>(null);

  showForm = signal(false);
  editingId = signal<string | null>(null);
  isSaving = signal(false);
  formError = signal<string | null>(null);
  form: ContractForm = { ...EMPTY_FORM };

  assigningId = signal<string | null>(null);
  assignProjectId = signal<number | null>(null);
  isAssigning = signal(false);
  actionError = signal<string | null>(null);

  deleteTarget = signal<string | null>(null);
  isDeleting = signal(false);
  garantias = signal<CartaFianza[]>([]);
  loadingGarantias = signal(false);

  uploadTargetId = signal<string | null>(null);
  uploadingId = signal<string | null>(null);
  pdfViewerUrl = signal<string | null>(null);
  pdfViewerName = signal('');
  pdfViewerLoading = signal(false);

  readonly clientOptions = computed(() =>
    [...this.clients()].sort((a, b) => this.nameOf(a).localeCompare(this.nameOf(b), 'es'))
  );

  readonly counts = computed(() => {
    const all = this.contracts();
    return {
      todos: all.length,
      activo: all.filter(c => c.status === 'activo').length,
      finalizado: all.filter(c => c.status === 'finalizado').length,
      suspendido: all.filter(c => c.status === 'suspendido').length,
      porAsignar: all.filter(c => !this.hasProject(c)).length
    };
  });

  readonly totalAmount = computed(() =>
    this.contracts().reduce((sum, c) => sum + (c.total_amount ?? 0), 0)
  );

  readonly clientFilterName = computed(() => {
    const id = this.clientFilter();
    if (!id) return '';
    const client = this.clients().find(c => c.id === id);
    return client ? this.nameOf(client) : 'Cliente seleccionado';
  });

  readonly selectedContract = computed(() => {
    const id = this.expandedId();
    return id ? this.contracts().find(c => c.id === id) ?? null : null;
  });

  readonly visible = computed(() => {
    const status = this.statusFilter();
    const line = this.lineFilter();
    const text = this.search().trim().toLowerCase();

    return this.contracts().filter(item => {
      if (status !== 'todos' && item.status !== status) return false;
      if (line !== 'todas' && item.service_line !== line) return false;
      if (this.unassignedOnly() && this.hasProject(item)) return false;
      if (this.clientFilter() && item.client_id !== this.clientFilter()) return false;
      if (!text) return true;

      const project = this.projectOf(item);
      const haystack = [
        item.contract_number,
        item.title,
        this.nameOf(item.client),
        item.client?.document_number,
        item.client?.email,
        item.client?.phone,
        project?.project_code,
        project?.title
      ];
      return haystack.some(value => (value ?? '').toLowerCase().includes(text));
    });
  });

  async ngOnInit(): Promise<void> {
    await Promise.all([this.reloadContracts(), this.loadClients(), this.loadProjects()]);
    const clientId = this.route.snapshot.queryParamMap.get('cliente');
    if (clientId) this.clientFilter.set(clientId);
    const contratoId = this.route.snapshot.queryParamMap.get('contrato');
    if (contratoId && this.contracts().some(item => item.id === contratoId)) {
      this.search.set('');
      this.statusFilter.set('todos');
      this.lineFilter.set('todas');
      this.expandedId.set(contratoId);
    }
  }

  @HostListener('document:keydown.escape')
  onEscape(): void {
    if (this.pdfViewerUrl()) this.closePdf();
    else if (this.showForm()) this.closeForm();
    else if (this.deleteTarget()) this.cancelDelete();
    else if (this.assigningId()) this.cancelAssign();
    else if (this.expandedId()) this.expandedId.set(null);
  }

  async reloadContracts(): Promise<void> {
    this.isLoading.set(true);
    try {
      this.contracts.set(await this.contractsService.list());
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudieron cargar los contratos.'), 'Cerrar', { duration: 4000 });
    } finally {
      this.isLoading.set(false);
    }
    await this.loadDocuments();
  }

  private async loadDocuments(): Promise<void> {
    try {
      this.documents.set(await this.contractsService.listDocuments());
      this.pdfReady.set(true);
    } catch {
      this.documents.set([]);
      this.pdfReady.set(false);
    }
  }

  private async loadClients(): Promise<void> {
    try {
      this.clients.set(await this.contractsService.listClients());
    } catch {
      this.clients.set([]);
    }
  }

  private async loadProjects(): Promise<void> {
    try {
      this.projects.set(await this.contractsService.listProjects());
    } catch {
      this.projects.set([]);
    }
  }

  setServiceLine(serviceLine: ContractServiceLine): void {
    this.form.service_line = serviceLine;
    const defaults = comercialDefaults(serviceLine);
    this.form.linea_negocio = defaults.linea_negocio;
    this.form.modalidad = defaults.modalidad;
  }

  openEdit(contract: Contract): void {
    if (!contract.id) return;
    this.editingId.set(contract.id);
    const defaults = comercialDefaults(contract.service_line);
    this.form = {
      client_id: contract.client_id,
      contract_number: contract.contract_number,
      service_line: contract.service_line,
      linea_negocio: contract.linea_negocio ?? defaults.linea_negocio,
      modalidad: contract.modalidad ?? defaults.modalidad,
      title: contract.title,
      signed_date: contract.signed_date ?? '',
      total_amount: contract.total_amount == null ? '' : String(contract.total_amount),
      status: contract.status
    };
    this.formError.set(null);
    this.showForm.set(true);
    this.expandedId.set(null);
    this.assigningId.set(null);
  }

  closeForm(): void {
    this.showForm.set(false);
    this.formError.set(null);
  }

  toggle(contract: Contract): void {
    if (!contract.id) return;
    if (this.expandedId() === contract.id) {
      this.closeDetail();
      return;
    }
    this.expandedId.set(contract.id);
    this.assigningId.set(null);
    this.actionError.set(null);
    this.deleteTarget.set(null);
    void this.loadGarantias(contract.id);
  }

  closeDetail(): void {
    this.expandedId.set(null);
    this.assigningId.set(null);
    this.assignProjectId.set(null);
    this.deleteTarget.set(null);
    this.actionError.set(null);
    this.garantias.set([]);
  }

  private async loadGarantias(contratoId: string): Promise<void> {
    this.loadingGarantias.set(true);
    try {
      this.garantias.set(await this.complementos.listGarantias(contratoId));
    } catch {
      this.garantias.set([]);
    } finally {
      this.loadingGarantias.set(false);
    }
  }

  garantiaTipoLabel(value: TipoCartaFianza): string {
    switch (value) {
      case 'FIEL_CUMPLIMIENTO': return 'Fiel cumplimiento';
      case 'ADELANTO': return 'Adelanto';
      case 'GARANTIA': return 'Garantía';
      default: return 'Otra';
    }
  }

  garantiaEstadoLabel(value: EstadoCartaFianza): string {
    switch (value) {
      case 'VIGENTE': return 'Vigente';
      case 'RENOVADA': return 'Renovada';
      case 'DEVUELTA': return 'Devuelta';
      case 'EJECUTADA': return 'Ejecutada';
    }
  }

  openGarantiaPdf(row: CartaFianza): void {
    if (!row.storage_path) return;
    this.dialog.open(DocumentViewerComponent, {
      width: 'min(1100px, 96vw)',
      maxWidth: '96vw',
      data: { bucket: 'contracts', path: row.storage_path, fileName: `Carta fianza ${row.numero}` }
    });
  }

  beginAssign(contract: Contract): void {
    this.assigningId.set(contract.id ?? null);
    this.actionError.set(null);
    this.assignProjectId.set(this.availableProjects(contract)[0]?.id ?? null);
  }

  cancelAssign(): void {
    this.assigningId.set(null);
    this.assignProjectId.set(null);
    this.actionError.set(null);
  }

  async confirmAssign(contract: Contract): Promise<void> {
    const projectId = this.assignProjectId();
    if (!projectId) {
      this.actionError.set('Selecciona el proyecto al que se asignará el contrato.');
      return;
    }

    this.isAssigning.set(true);
    this.actionError.set(null);
    try {
      await this.contractsService.assignToProject(contract, projectId);
      this.snack.open(
        this.connectivity.online()
          ? `Contrato ${contract.contract_number} asignado al proyecto.`
          : 'Asignación guardada en este equipo. Se sincronizará al volver la conexión.',
        'Cerrar',
        { duration: this.connectivity.online() ? 3500 : 4500 }
      );
      this.cancelAssign();
      await Promise.all([this.reloadContracts(), this.loadProjects()]);
    } catch (e) {
      this.actionError.set(contractErrorText(e, 'No se pudo asignar el contrato al proyecto.'));
    } finally {
      this.isAssigning.set(false);
    }
  }

  askDelete(contract: Contract): void {
    this.deleteTarget.set(contract.id ?? null);
    this.actionError.set(null);
    this.assigningId.set(null);
  }

  cancelDelete(): void {
    this.deleteTarget.set(null);
    this.actionError.set(null);
  }

  async confirmDelete(contract: Contract): Promise<void> {
    if (!contract.id) return;
    this.isDeleting.set(true);
    this.actionError.set(null);
    try {
      await this.contractsService.remove(contract.id);
      this.snack.open(
        this.connectivity.online() ? 'Contrato eliminado.' : 'Eliminación guardada. Se sincronizará al volver la conexión.',
        'Cerrar',
        { duration: this.connectivity.online() ? 3000 : 4500 }
      );
      this.deleteTarget.set(null);
      this.expandedId.set(null);
      await this.reloadContracts();
    } catch (e) {
      this.actionError.set(contractErrorText(e, 'No se pudo eliminar el contrato.'));
    } finally {
      this.isDeleting.set(false);
    }
  }

  async save(): Promise<void> {
    const problem = this.validateForm();
    if (problem) {
      this.formError.set(problem);
      return;
    }

    const amountText = this.form.total_amount.trim().replace(',', '.');
    const draft: ContractDraft = {
      client_id: this.form.client_id,
      contract_number: this.form.contract_number.trim(),
      service_line: this.form.service_line,
      linea_negocio: this.form.linea_negocio,
      modalidad: this.form.modalidad,
      title: this.form.title.trim(),
      signed_date: this.form.signed_date || null,
      total_amount: amountText ? Number(amountText) : null,
      status: this.form.status
    };

    const id = this.editingId();
    if (!id) {
      this.formError.set('Los contratos se generan desde una solicitud aceptada o una cotización aprobada.');
      return;
    }
    this.isSaving.set(true);
    this.formError.set(null);
    try {
      const queued = !this.connectivity.online();
      await this.contractsService.update(id, draft);
      this.snack.open(
        queued ? 'Cambios guardados en este equipo. Se sincronizarán al volver la conexión.' : 'Contrato actualizado.',
        'Cerrar',
        { duration: queued ? 4500 : 3000 }
      );
      this.closeForm();
      await Promise.all([this.reloadContracts(), this.loadProjects()]);
    } catch (e) {
      this.formError.set(contractErrorText(e, 'No se pudo guardar el contrato.'));
    } finally {
      this.isSaving.set(false);
    }
  }

  toggleUnassigned(): void {
    const next = !this.unassignedOnly();
    this.unassignedOnly.set(next);
    if (next) {
      this.statusFilter.set('todos');
      this.lineFilter.set('todas');
    }
  }

  clearFilters(): void {
    this.statusFilter.set('todos');
    this.lineFilter.set('todas');
    this.unassignedOnly.set(false);
    this.clientFilter.set(null);
    this.search.set('');
  }

  hasProject(contract: Contract): boolean {
    return (contract.projects?.length ?? 0) > 0;
  }

  documentOf(contract: Contract): ContractDocumentRef | null {
    if (!contract.id) return null;
    return this.documents().find(doc => doc.contract_id === contract.id && doc.doc_type === 'contrato') ?? null;
  }

  async downloadDraft(contract: Contract): Promise<void> {
    try {
      await this.contractsService.downloadDraftPdf(contract);
      this.snack.open('Borrador descargado. Fírmalo y súbelo como contrato PDF.', 'Cerrar', { duration: 4000 });
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo generar el borrador del contrato.'), 'Cerrar', { duration: 5000 });
    }
  }

  startUpload(contract: Contract): void {
    if (!contract.id) return;
    this.uploadTargetId.set(contract.id);
    const input = this.pdfInput?.nativeElement;
    if (!input) return;
    input.value = '';
    input.click();
  }

  async onPdfSelected(event: Event): Promise<void> {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    const contractId = this.uploadTargetId();
    input.value = '';
    this.uploadTargetId.set(null);
    if (!file || !contractId) return;

    const contract = this.contracts().find(c => c.id === contractId);
    if (!contract) return;

    const isPdf = file.type === 'application/pdf' || file.name.toLowerCase().endsWith('.pdf');
    if (!isPdf) {
      this.snack.open('Solo se permiten archivos PDF.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (file.size > 15 * 1024 * 1024) {
      this.snack.open('El PDF supera el máximo permitido de 15 MB.', 'Cerrar', { duration: 4000 });
      return;
    }

    this.uploadingId.set(contractId);
    try {
      await this.contractsService.uploadPdf(contract, file);
      this.snack.open('Contrato PDF subido.', 'Cerrar', { duration: 3000 });
      await this.loadDocuments();
    } catch (e) {
      this.snack.open(contractPdfErrorText(e, 'No se pudo subir el PDF.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.uploadingId.set(null);
    }
  }

  async viewPdf(contract: Contract): Promise<void> {
    const doc = this.documentOf(contract);
    if (!doc) return;

    this.pdfViewerLoading.set(true);
    try {
      const url = await this.contractsService.signedPdfUrl(doc.storage_path);
      this.pdfViewerName.set(doc.description || `Contrato ${contract.contract_number}.pdf`);
      this.pdfViewerUrl.set(url);
    } catch (e) {
      this.snack.open(contractPdfErrorText(e, 'No se pudo abrir el PDF.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.pdfViewerLoading.set(false);
    }
  }

  closePdf(): void {
    this.pdfViewerUrl.set(null);
    this.pdfViewerName.set('');
  }

  async openPdfTab(): Promise<void> {
    const url = this.pdfViewerUrl();
    if (url) await this.desktop.openExternal(url);
  }

  async removePdf(contract: Contract): Promise<void> {
    const doc = this.documentOf(contract);
    if (!doc) return;
    if (!window.confirm(`¿Quitar el PDF del contrato ${contract.contract_number}?`)) return;

    try {
      await this.contractsService.removeDocument(doc);
      this.snack.open('PDF quitado.', 'Cerrar', { duration: 3000 });
      await this.loadDocuments();
    } catch (e) {
      this.snack.open(contractPdfErrorText(e, 'No se pudo quitar el PDF.'), 'Cerrar', { duration: 5000 });
    }
  }

  projectOf(contract: Contract): ContractProjectRef | null {
    return contract.projects?.[0] ?? null;
  }

  /** Proyectos del mismo cliente que todavía no tienen contrato. */
  availableProjects(contract: Contract): ContractProjectRef[] {
    return this.projects().filter(p => (p.client_id === contract.client_id || !p.client_id) && !p.contract_id);
  }

  canDelete(contract: Contract): boolean {
    return !this.hasProject(contract) && (contract.quotations?.length ?? 0) === 0;
  }

  dateOf(value?: string | null): string {
    if (!value) return '—';
    const d = value.length === 10 ? new Date(`${value}T00:00:00`) : new Date(value);
    if (Number.isNaN(d.getTime())) return '—';
    return d.toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  moneyOf(value?: number | null, currency = 'PEN'): string {
    if (value == null) return '—';
    return new Intl.NumberFormat('es-PE', { style: 'currency', currency }).format(value);
  }

  projectLabel(project: ContractProjectRef): string {
    return `${project.project_code} · ${project.title}`;
  }

  progressPct(project: ContractProjectRef): number {
    return clampPercent(project.progress);
  }

  private validateForm(): string | null {
    const f = this.form;
    if (!f.client_id) return 'Selecciona el cliente del contrato.';
    if (!/^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$/.test(f.contract_number.trim())) {
      return 'El N° de contrato debe tener entre 4 y 30 caracteres (letras, números y guiones).';
    }
    if (f.title.trim().length < 5) return 'Escribe un título de al menos 5 caracteres.';
    if (f.title.trim().length > 160) return 'El título no puede superar los 160 caracteres.';

    if (f.signed_date && Number.isNaN(new Date(`${f.signed_date}T00:00:00`).getTime())) {
      return 'La fecha de firma no es válida.';
    }

    const amount = f.total_amount.trim().replace(',', '.');
    if (amount) {
      const value = Number(amount);
      if (!Number.isFinite(value) || value < 0 || value > 99_999_999_999) {
        return 'El monto debe ser un número mayor o igual a cero.';
      }
    }
    return null;
  }
}
