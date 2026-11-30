import { Component, HostListener, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { QuotationsService, quotationErrorText } from '../../core/services/quotations.service';
import { ServiciosService } from '../../core/services/servicios.service';
import { ServicioCatalogoRow } from '../../core/models/complementos.model';
import { displayNameOf } from '../../core/services/clients.service';
import {
  Quotation,
  QuotationClient,
  QuotationDraft,
  QuotationStatus,
  QuotationTipo,
  ServiceLine
} from '../../core/models/quotation.model';
import { quotationCommercialStatus, quotationStatus, serviceLine } from '../../core/ui/status';
import { errorText, initialsOf, relativeDate } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { PrecioMercadoPeruRow, unidadLabel } from '../../core/data/precios-mercado-peru-2026';
import { MercadoService } from '../../core/services/mercado.service';

type FilterKey = QuotationStatus | 'todas';
type LineFilter = QuotationTipo | 'todas';
type ActionMode = 'aprobar' | 'rechazar' | null;

function isPendingQuote(q: Quotation): boolean {
  return q.status === 'en_revision' || q.status === 'pendiente_contrato';
}

interface QuotationForm {
  client_id: string;
  tipo: QuotationTipo;
  title: string;
  discipline: string;
  estimated_area: string;
  description: string;
  servicio_id: string;
  servicio_codigo: string;
  servicio_nombre: string;
  servicio_unidad: string;
  servicio_precio_referencial: number | null;
  servicio_detraccion_id: string | null;
  precio_unitario: string;
  cantidad: string;
  moneda: string;
}

const EMPTY_FORM: QuotationForm = {
  client_id: '',
  tipo: 'BIM',
  title: '',
  discipline: '',
  estimated_area: '',
  description: '',
  servicio_id: '',
  servicio_codigo: '',
  servicio_nombre: '',
  servicio_unidad: '',
  servicio_precio_referencial: null,
  servicio_detraccion_id: null,
  precio_unitario: '',
  cantidad: '1',
  moneda: 'PEN'
};

@Component({
  selector: 'app-quotes-list',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './quotes-list.component.html'
})
export class QuotesListComponent implements OnInit {
  private quotationsService = inject(QuotationsService);
  private serviciosService = inject(ServiciosService);
  private snack = inject(MatSnackBar);
  private auth = inject(AuthService);
  private connectivity = inject(ConnectivityService);
  private route = inject(ActivatedRoute);

  readonly nameOf = displayNameOf;
  readonly statusOf = quotationStatus;
  readonly commercialOf = quotationCommercialStatus;
  readonly isPending = isPendingQuote;
  readonly lineOf = serviceLine;
  readonly initials = initialsOf;
  readonly ago = relativeDate;
  readonly unidadLabel = unidadLabel;
  readonly mercado = inject(MercadoService);
  readonly zonas = this.mercado.zonas;

  setZona(value: string): void {
    if (value !== 'LIMA' && value !== 'AYACUCHO') return;
    this.mercado.setZona(value);
    this.loadServicios();
  }

  readonly canCreate = computed(() => this.auth.can('cotizacion.crear'));
  readonly canEditQuote = computed(() => this.auth.can('cotizacion.editar'));
  readonly canDelete = computed(() => this.auth.can('cotizacion.anular'));
  readonly canApproveQuote = computed(() => this.auth.canApprove('cotizacion'));
  readonly canAct = computed(() => this.canEditQuote() || this.canApproveQuote());

  readonly filters: { key: FilterKey; label: string }[] = [
    { key: 'en_revision', label: 'Pendientes' },
    { key: 'aprobada', label: 'Aprobadas' },
    { key: 'rechazada', label: 'Rechazadas' },
    { key: 'todas', label: 'Todas' }
  ];

  form: QuotationForm = { ...EMPTY_FORM };
  isLoading = signal(true);
  quotations = signal<Quotation[]>([]);
  clients = signal<QuotationClient[]>([]);
  servicios = signal<ServicioCatalogoRow[]>([]);
  filter = signal<FilterKey>('en_revision');
  lineFilter = signal<LineFilter>('todas');
  search = signal('');
  expandedId = signal<string | null>(null);
  actionMode = signal<ActionMode>(null);
  deleteTarget = signal<string | null>(null);

  showForm = signal(false);
  editingId = signal<string | null>(null);
  isSaving = signal(false);
  isBusy = signal(false);
  formError = signal<string | null>(null);

  contractNumber = '';
  coordinatorName = '';
  coordinatorPhone = '';
  rejectReason = '';

  readonly clientOptions = computed(() =>
    [...this.clients()].sort((a, b) => this.nameOf(a).localeCompare(this.nameOf(b), 'es'))
  );

  readonly counts = computed<Record<FilterKey, number>>(() => {
    const all = this.quotations();
    return {
      en_revision: all.filter(isPendingQuote).length,
      pendiente_contrato: all.filter(q => q.status === 'pendiente_contrato').length,
      aprobada: all.filter(q => q.status === 'aprobada').length,
      rechazada: all.filter(q => q.status === 'rechazada').length,
      todas: all.length
    };
  });

  readonly pendingArea = computed(() =>
    this.quotations()
      .filter(isPendingQuote)
      .reduce((sum, q) => sum + (q.estimated_area ?? 0), 0)
  );

  readonly pendingTotal = computed(() =>
    this.quotations()
      .filter(isPendingQuote)
      .reduce((sum, q) => sum + (Number(q.total) || 0), 0)
  );

  readonly preview = computed(() => {
    const price = Number(this.form.precio_unitario.replace(',', '.')) || 0;
    const quantity = Number(this.form.cantidad.replace(',', '.')) || 0;
    const subtotal = Math.round(price * quantity * 100) / 100;
    const igv = Math.round(subtotal * 0.18 * 100) / 100;
    return { subtotal, igv, total: Math.round((subtotal + igv) * 100) / 100 };
  });

  readonly referenciaSeleccionada = computed<PrecioMercadoPeruRow | null>(() =>
    this.mercado.precioPorCodigo(this.form.servicio_codigo)
  );

  readonly visible = computed(() => {
    const status = this.filter();
    const line = this.lineFilter();
    const text = this.search().trim().toLowerCase();

    return this.quotations().filter(item => {
      if (status === 'en_revision') {
        if (!isPendingQuote(item)) return false;
      } else if (status !== 'todas' && item.status !== status) return false;
      if (line !== 'todas' && this.tipoOf(item) !== line) return false;
      if (!text) return true;

      const haystack = [
        item.title,
        item.discipline,
        item.description,
        this.nameOf(item.client),
        item.client?.full_name,
        item.client?.company_name,
        item.client?.document_number,
        item.client?.email,
        item.client?.phone,
        item.contract?.contract_number
      ];
      return haystack.some(value => (value ?? '').toLowerCase().includes(text));
    });
  });

  async ngOnInit(): Promise<void> {
    await Promise.all([this.reload(), this.loadClients(), this.loadServicios()]);
    this.applyListQuery();
  }

  private applyListQuery(): void {
    const quoteId = this.route.snapshot.queryParamMap.get('cotizacion');
    if (quoteId) {
      this.filter.set('todas');
      this.expandedId.set(quoteId);
    }
    const estado = this.route.snapshot.queryParamMap.get('estado');
    if (estado && this.filters.some(item => item.key === estado)) {
      this.filter.set(estado as FilterKey);
    }
    this.openFromClientQuery();
  }

  private async loadServicios(): Promise<void> {
    let catalogo: ServicioCatalogoRow[] = [];
    try {
      catalogo = await this.serviciosService.list();
    } catch {
      catalogo = [];
    }
    if (catalogo.length === 0) {
      catalogo = [...this.mercado.precios()];
    }
    this.servicios.set(catalogo);
  }

  onServicioChange(): void {
    const servicio = this.servicios().find(row => row.id === this.form.servicio_id);
    if (!servicio) {
      this.form.servicio_codigo = '';
      this.form.servicio_nombre = '';
      this.form.servicio_unidad = '';
      this.form.servicio_precio_referencial = null;
      this.form.servicio_detraccion_id = null;
      this.form.precio_unitario = '';
      return;
    }
    this.form.tipo = String(servicio.linea_negocio) === 'MAQUINARIA'
      ? 'ALQUILER'
      : servicio.linea_negocio;
    this.form.servicio_codigo = servicio.codigo;
    this.form.servicio_nombre = servicio.nombre;
    this.form.servicio_unidad = servicio.unidad;
    this.form.servicio_precio_referencial = servicio.precio_referencial;
    const idDetra = servicio.tipo_detraccion_id ?? null;
    this.form.servicio_detraccion_id = idDetra?.startsWith('ref-') ? null : idDetra;
    this.form.precio_unitario = String(servicio.precio_referencial || 0);
    if (!this.form.title.trim()) this.form.title = servicio.nombre;
    if (!this.form.description.trim() && servicio.descripcion_para_cotizacion) {
      this.form.description = servicio.descripcion_para_cotizacion;
    }
  }

  private openFromClientQuery(): void {
    const clientId = this.route.snapshot.queryParamMap.get('cliente');
    if (!clientId || !this.canCreate()) return;
    if (!this.clientOptions().some(c => c.id === clientId)) return;
    this.openNew();
    this.form.client_id = clientId;
  }

  @HostListener('document:keydown.escape')
  onEscape(): void {
    if (this.showForm()) this.closeForm();
    else if (this.actionMode()) this.cancelAction();
    else if (this.expandedId()) this.closeDetail();
  }

  async reload(): Promise<void> {
    this.isLoading.set(true);
    try {
      this.quotations.set(await this.quotationsService.list());
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudieron cargar las cotizaciones.'), 'Cerrar', { duration: 4000 });
    } finally {
      this.isLoading.set(false);
    }
  }

  private async loadClients(): Promise<void> {
    if (!this.canCreate()) return;
    try {
      this.clients.set(await this.quotationsService.listClients());
    } catch {
      this.clients.set([]);
    }
  }

  toggle(q: Quotation): void {
    if (this.expandedId() === q.id) {
      this.closeDetail();
      return;
    }
    this.expandedId.set(q.id);
    this.actionMode.set(null);
    this.deleteTarget.set(null);
    this.formError.set(null);
    this.contractNumber = isPendingQuote(q) ? this.suggestContractNumber(q) : '';
    this.coordinatorName = '';
    this.coordinatorPhone = '';
    this.rejectReason = '';
  }

  closeDetail(): void {
    this.expandedId.set(null);
    this.actionMode.set(null);
    this.deleteTarget.set(null);
    this.formError.set(null);
  }

  setAction(mode: Exclude<ActionMode, null>): void {
    this.actionMode.set(mode);
    this.deleteTarget.set(null);
    this.formError.set(null);
    if (mode === 'rechazar') this.rejectReason = '';
  }

  cancelAction(): void {
    this.actionMode.set(null);
    this.formError.set(null);
  }

  openNew(): void {
    if (!this.canCreate()) return;
    this.editingId.set(null);
    this.form = {
      ...EMPTY_FORM,
      client_id: this.clientOptions()[0]?.id ?? ''
    };
    this.formError.set(null);
    this.showForm.set(true);
    this.closeDetail();
  }

  openEdit(q: Quotation): void {
    if (!this.canEditQuote() || q.status !== 'en_revision') return;
    this.editingId.set(q.id);
    this.form = {
      client_id: q.client_id,
      tipo: this.tipoOf(q),
      title: q.title,
      discipline: q.discipline ?? '',
      estimated_area: q.estimated_area == null ? '' : String(q.estimated_area),
      description: q.description ?? '',
      servicio_id: q.servicio_id ?? '',
      servicio_codigo: q.servicio_codigo ?? '',
      servicio_nombre: q.servicio_nombre ?? '',
      servicio_unidad: q.servicio_unidad ?? '',
      servicio_precio_referencial: q.servicio_precio_referencial ?? null,
      servicio_detraccion_id: q.servicio_detraccion_id ?? null,
      precio_unitario: q.servicio_precio_referencial != null
        ? String(q.servicio_precio_referencial)
        : q.total && q.estimated_area
          ? String(Math.round((q.total / 1.18 / q.estimated_area) * 100) / 100)
          : '',
      cantidad: q.estimated_area ? String(q.estimated_area) : '1',
      moneda: q.moneda ?? 'PEN'
    };
    this.formError.set(null);
    this.showForm.set(true);
    this.closeDetail();
  }

  closeForm(): void {
    this.showForm.set(false);
    this.formError.set(null);
  }

  async save(): Promise<void> {
    if (this.editingId() ? !this.canEditQuote() : !this.canCreate()) return;
    const problem = this.validateForm();
    if (problem) {
      this.formError.set(problem);
      return;
    }

    const area = this.form.estimated_area.trim().replace(',', '.');
    const quantity = Number(this.form.cantidad.replace(',', '.')) || 0;
    const unitPrice = Number(this.form.precio_unitario.replace(',', '.')) || 0;
    const subtotal = Math.round(unitPrice * quantity * 100) / 100;
    const igv = Math.round(subtotal * 0.18 * 100) / 100;
    const draft: QuotationDraft = {
      client_id: this.form.client_id,
      tipo: this.form.tipo,
      service_line: this.legacyLine(this.form.tipo),
      title: this.form.title.trim(),
      discipline: this.form.discipline.trim() || null,
      estimated_area: area
        ? Number(area)
        : (this.form.servicio_unidad === 'm2' ? quantity : null),
      description: this.form.description.trim() || null,
      moneda: this.form.moneda || 'PEN',
      subtotal,
      igv,
      total: Math.round((subtotal + igv) * 100) / 100,
      servicio_id: this.form.servicio_id.startsWith('ref-') ? null : this.form.servicio_id || null,
      servicio_codigo: this.form.servicio_codigo || null,
      servicio_nombre: this.form.servicio_nombre || null,
      servicio_unidad: this.form.servicio_unidad || null,
      servicio_precio_referencial: unitPrice,
      servicio_detraccion_id: this.form.servicio_detraccion_id?.startsWith('ref-')
        ? null
        : this.form.servicio_detraccion_id
    };

    const id = this.editingId();
    this.isSaving.set(true);
    try {
      if (id) {
        await this.quotationsService.update(id, draft);
      } else {
        await this.quotationsService.create(draft);
      }
      if (this.connectivity.online()) {
        this.snack.open(id ? 'Cotización actualizada.' : 'Cotización registrada.', 'Cerrar', { duration: 3000 });
      } else {
        this.snack.open('Guardado en este equipo. Se sincronizará al volver la conexión.', 'Cerrar', { duration: 4500 });
      }
      this.closeForm();
      await this.reload();
    } catch (e) {
      this.formError.set(quotationErrorText(e, 'No se pudo guardar la cotización.'));
    } finally {
      this.isSaving.set(false);
    }
  }

  async approve(q: Quotation): Promise<void> {
    if (!this.canApproveQuote()) return;
    if (!isPendingQuote(q)) {
      this.formError.set('Esta cotización ya no está pendiente de contrato.');
      return;
    }
    const contract = this.contractNumber.trim();
    const phone = this.coordinatorPhone.trim();

    if (!/^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$/.test(contract)) {
      this.formError.set('El N° de contrato debe tener entre 4 y 30 caracteres (letras, números y guiones).');
      return;
    }
    if (phone && !/^\+?[0-9 ]{7,15}$/.test(phone)) {
      this.formError.set('El teléfono del coordinador no es válido.');
      return;
    }
    if (this.coordinatorName.trim().length > 120) {
      this.formError.set('El nombre del coordinador es demasiado largo.');
      return;
    }

    this.formError.set(null);
    this.isBusy.set(true);
    try {
      await this.quotationsService.approve(q.id, contract, this.coordinatorName.trim(), phone);
      this.snack.open(`Cotización aprobada. Se creó el contrato ${contract} y su proyecto.`, 'Cerrar', { duration: 4500 });
      this.closeDetail();
      await this.reload();
    } catch (e) {
      this.formError.set(quotationErrorText(e, 'No se pudo aprobar la cotización.'));
    } finally {
      this.isBusy.set(false);
    }
  }

  async reject(q: Quotation): Promise<void> {
    if (!this.canApproveQuote()) return;
    if (q.status !== 'en_revision') {
      this.formError.set('Esta cotización ya fue aceptada por el cliente y no se puede rechazar aquí.');
      return;
    }
    const reason = this.rejectReason.trim();
    if (reason.length < 5) {
      this.formError.set('Escribe el motivo del rechazo (mínimo 5 caracteres).');
      return;
    }
    if (reason.length > 500) {
      this.formError.set('El motivo del rechazo no puede superar los 500 caracteres.');
      return;
    }

    this.formError.set(null);
    this.isBusy.set(true);
    try {
      await this.quotationsService.reject(q.id, reason);
      this.snack.open('Cotización rechazada.', 'Cerrar', { duration: 3000 });
      this.closeDetail();
      await this.reload();
    } catch (e) {
      this.formError.set(quotationErrorText(e, 'No se pudo rechazar la cotización.'));
    } finally {
      this.isBusy.set(false);
    }
  }

  askDelete(q: Quotation): void {
    this.deleteTarget.set(q.id);
    this.actionMode.set(null);
    this.formError.set(null);
  }

  cancelDelete(): void {
    this.deleteTarget.set(null);
  }

  async confirmDelete(q: Quotation): Promise<void> {
    if (!this.canDelete()) return;
    this.isBusy.set(true);
    this.formError.set(null);
    try {
      await this.quotationsService.remove(q.id);
      this.snack.open(
        this.connectivity.online() ? 'Cotización eliminada.' : 'Eliminación guardada. Se sincronizará al volver la conexión.',
        'Cerrar',
        { duration: this.connectivity.online() ? 3000 : 4500 }
      );
      this.closeDetail();
      await this.reload();
    } catch (e) {
      const message = quotationErrorText(e, 'No se pudo eliminar la cotización.');
      this.formError.set(message);
      this.snack.open(message, 'Cerrar', { duration: 4000 });
      this.deleteTarget.set(null);
    } finally {
      this.isBusy.set(false);
    }
  }

  clearFilters(): void {
    this.filter.set('todas');
    this.lineFilter.set('todas');
    this.search.set('');
  }

  dateOf(iso?: string | null): string {
    if (!iso) return '—';
    return new Date(iso).toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  moneyOf(value?: number | null, currency = 'PEN'): string {
    if (value == null) return '—';
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: currency || 'PEN',
      maximumFractionDigits: 2
    }).format(Number(value) || 0);
  }

  private validateForm(): string | null {
    if (!this.form.client_id) return 'Selecciona el cliente que solicita la cotización.';
    if (this.form.title.trim().length < 5) return 'Escribe un título de al menos 5 caracteres.';
    if (this.form.title.trim().length > 120) return 'El título no puede superar los 120 caracteres.';
    if (this.form.discipline.trim().length > 120) return 'Las disciplinas no pueden superar los 120 caracteres.';
    if (this.form.description.trim().length > 2000) return 'La descripción no puede superar los 2000 caracteres.';

    const area = this.form.estimated_area.trim().replace(',', '.');
    if (area) {
      const value = Number(area);
      if (!Number.isFinite(value) || value <= 0 || value > 99_999_999) {
        return 'El área estimada debe ser un número mayor que cero.';
      }
    }

    const quantity = Number(this.form.cantidad.replace(',', '.'));
    if (!Number.isFinite(quantity) || quantity <= 0) {
      return 'La cantidad a cotizar debe ser mayor que cero.';
    }
    const unitPrice = Number(this.form.precio_unitario.replace(',', '.'));
    if (!Number.isFinite(unitPrice) || unitPrice <= 0) {
      return 'Ingresa el precio unitario. Si elegiste un servicio del catálogo, verifica que tenga precio vigente.';
    }
    return null;
  }

  private tipoOf(q: Quotation): QuotationTipo {
    if (String(q.tipo) === 'MAQUINARIA') return 'ALQUILER';
    if (q.tipo) return q.tipo;
    switch (q.service_line) {
      case 'obra': return 'OBRA';
      case 'alquiler': return 'ALQUILER';
      case 'mixto': return 'MIXTO';
      default: return 'BIM';
    }
  }

  private legacyLine(tipo: QuotationTipo): ServiceLine {
    switch (tipo) {
      case 'OBRA': return 'obra';
      case 'ALQUILER': return 'alquiler';
      case 'MIXTO': return 'mixto';
      default: return 'consultoria';
    }
  }

  private suggestContractNumber(q: Quotation): string {
    const prefix = this.tipoOf(q) === 'OBRA' ? 'OBR' : this.tipoOf(q) === 'ALQUILER' ? 'ALQ' : this.tipoOf(q) === 'MIXTO' ? 'MIX' : 'BIM';
    const date = new Date();
    const ymd = `${date.getFullYear()}${String(date.getMonth() + 1).padStart(2, '0')}${String(date.getDate()).padStart(2, '0')}`;
    const suffix = Math.floor(Math.random() * 900 + 100);
    return `CTR-${prefix}-${ymd}-${suffix}`;
  }

}
