import { Component, HostListener, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ActivatedRoute, Router } from '@angular/router';
import { AuthService } from '../../core/services/auth.service';
import { displayNameOf } from '../../core/services/clients.service';
import { SolicitudesServicioService } from '../../core/services/solicitudes-servicio.service';
import {
  SolicitudArchivo,
  SolicitudServicio,
  SolicitudServicioCliente,
  SolicitudServicioDraft,
  SolicitudServicioEstado,
  SolicitudServicioTipo,
  SolicitudServicioUnidad
} from '../../core/models/solicitud-servicio.model';
import { PermissionCode } from '../../core/auth/permissions';
import { errorText } from '../../core/ui/format';
import { ChipTone } from '../../core/ui/status';
import { StatusChipComponent } from '../../shared/status-chip.component';

type EstadoFilter = 'todos' | SolicitudServicioEstado;
type TipoFilter = 'todas' | SolicitudServicioTipo;

const PERM = {
  crear: 'solicitud.crear' as PermissionCode,
  leer: 'solicitud.leer' as PermissionCode,
  preciar: 'solicitud.preciar' as PermissionCode,
  publicar: 'solicitud.publicar' as PermissionCode
};

const TIPOS: { value: SolicitudServicioTipo; label: string }[] = [
  { value: 'BIM', label: 'Consultoría BIM' },
  { value: 'OBRA', label: 'Obra civil' },
  { value: 'ALQUILER', label: 'Alquiler de maquinaria' },
  { value: 'MIXTO', label: 'Servicio mixto' }
];

const UNIDADES: { value: SolicitudServicioUnidad; label: string }[] = [
  { value: 'glb', label: 'Global (glb)' },
  { value: 'm2', label: 'Metro cuadrado (m2)' },
  { value: 'hora', label: 'Hora' },
  { value: 'dia', label: 'Día' },
  { value: 'mes', label: 'Mes' },
  { value: 'entregable', label: 'Entregable' }
];

const ESTADOS: { value: EstadoFilter; label: string }[] = [
  { value: 'todos', label: 'Todos' },
  { value: 'PENDIENTE_PRECIO', label: 'Sin precio' },
  { value: 'COTIZADA', label: 'Propuesta de Ingeniería' },
  { value: 'APROBADA', label: 'Aprobada por Gerencia' },
  { value: 'PUBLICADA', label: 'Enviada al cliente' },
  { value: 'ACEPTADA', label: 'Aceptada por el cliente' },
  { value: 'RECHAZADA', label: 'Rechazada' }
];

function emptyDraft(clienteId = ''): SolicitudServicioDraft {
  return {
    cliente_id: clienteId,
    titulo: '',
    descripcion: '',
    tipo: 'BIM',
    unidad: 'glb',
    cantidad: 1,
    ubicacion: '',
    fecha_deseada: null
  };
}

function normalize(value: unknown): string {
  return (value ?? '').toString().normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
}

@Component({
  selector: 'app-solicitudes-servicio-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './solicitudes-servicio-list.component.html',
  styleUrl: './solicitudes-servicio-list.component.scss'
})
export class SolicitudesServicioListComponent implements OnInit {
  private readonly service = inject(SolicitudesServicioService);
  private readonly auth = inject(AuthService);
  private readonly snack = inject(MatSnackBar);
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);

  readonly tipos = TIPOS;
  readonly unidades = UNIDADES;
  readonly estados = ESTADOS;
  readonly loading = signal(true);
  readonly saving = signal(false);
  readonly error = signal<string | null>(null);
  readonly rows = signal<SolicitudServicio[]>([]);
  readonly clients = signal<Array<SolicitudServicioCliente & { id: string }>>([]);
  readonly engineers = signal<Array<{ id: string; full_name: string | null; role: string | null }>>([]);
  readonly search = signal('');
  readonly estado = signal<EstadoFilter>('todos');
  readonly tipo = signal<TipoFilter>('todas');
  readonly showForm = signal(false);
  readonly selected = signal<SolicitudServicio | null>(null);
  readonly finalPrice = signal(0);
  readonly rejectReason = signal('');
  readonly publishMessage = signal('');
  readonly clientResponseReason = signal('');
  readonly contractNumber = signal('');
  readonly coordinatorName = signal('');
  readonly coordinatorPhone = signal('');
  readonly files = signal<SolicitudArchivo[]>([]);
  readonly uploading = signal(false);
  form: SolicitudServicioDraft = emptyDraft();
  priceForm = { precio: 0, ingeniero_id: null as string | null, observacion: '' };

  readonly canCreate = computed(() => this.auth.can(PERM.crear));
  readonly canPrice = computed(() => this.auth.can(PERM.preciar));
  readonly canPublish = computed(() => this.isGerente());
  readonly canUpload = computed(() => this.canPrice());
  readonly isGerente = computed(() => this.auth.roles().includes('GER'));

  readonly counts = computed(() => {
    const rows = this.rows();
    return {
      todos: rows.length,
      pendientes: rows.filter(row => row.estado === 'PENDIENTE_PRECIO').length,
      cotizadas: rows.filter(row => row.estado === 'COTIZADA').length,
      aprobadas: rows.filter(row => row.estado === 'APROBADA').length,
      publicadas: rows.filter(row => row.estado === 'PUBLICADA').length,
      aceptadas: rows.filter(row => row.estado === 'ACEPTADA').length,
      monto: rows
        .filter(row => ['APROBADA', 'PUBLICADA', 'ACEPTADA'].includes(row.estado))
        .reduce((sum, row) => sum + (Number(row.precio_aprobado) || 0), 0)
    };
  });

  readonly filtered = computed(() => {
    const term = normalize(this.search().trim());
    return this.rows().filter(row => {
      if (this.estado() !== 'todos' && row.estado !== this.estado()) return false;
      if (this.tipo() !== 'todas' && row.tipo !== this.tipo()) return false;
      if (!term) return true;
      return normalize([
        this.ticketCode(row),
        row.titulo,
        row.descripcion,
        this.clientLabel(row),
        row.ubicacion
      ].join(' ')).includes(term);
    });
  });

  ngOnInit(): void {
    void this.load();
  }

  @HostListener('document:keydown.escape')
  closeOnEscape(): void {
    if (this.showForm()) this.closeForm();
    else if (this.selected()) this.closeDetail();
  }

  async load(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    try {
      const rows = await this.service.list();
      this.rows.set(rows);
      const solicitudId = this.route.snapshot.queryParamMap.get('solicitud');
      if (solicitudId) {
        const row = rows.find(item => item.id === solicitudId);
        if (row) this.openDetail(row);
      }
      const clienteId = this.route.snapshot.queryParamMap.get('cliente');
      if (clienteId) this.form = emptyDraft(clienteId);
    } catch (e) {
      this.error.set(errorText(e, 'No se pudieron cargar las solicitudes.'));
    } finally {
      this.loading.set(false);
    }
  }

  async openCreate(): Promise<void> {
    this.error.set(null);
    try {
      if (this.clients().length === 0) this.clients.set(await this.service.listClients());
      this.form = emptyDraft();
      this.showForm.set(true);
    } catch (e) {
      this.error.set(errorText(e, 'No se pudieron cargar los clientes.'));
    }
  }

  closeForm(): void {
    this.showForm.set(false);
  }

  async saveCreate(): Promise<void> {
    if (!this.form.cliente_id) {
      this.error.set('Selecciona el cliente.');
      return;
    }
    if (this.form.titulo.trim().length < 4 || this.form.descripcion.trim().length < 10) {
      this.error.set('El título y la descripción deben estar completos.');
      return;
    }
    if (!this.form.cantidad || this.form.cantidad <= 0) {
      this.error.set('La cantidad debe ser mayor a cero.');
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.create({
        ...this.form,
        titulo: this.form.titulo.trim(),
        descripcion: this.form.descripcion.trim(),
        ubicacion: this.form.ubicacion?.trim() || null
      });
      this.showForm.set(false);
      await this.load();
      this.snack.open('Solicitud registrada. Pendiente de precio.', 'Listo', { duration: 3000 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo registrar la solicitud.'));
    } finally {
      this.saving.set(false);
    }
  }

  async openDetail(row: SolicitudServicio): Promise<void> {
    this.selected.set(row);
    this.error.set(null);
    this.priceForm = {
      precio: Number(row.precio_ingeniero) || 0,
      ingeniero_id: row.ingeniero_responsable_id,
      observacion: row.precio_observacion ?? ''
    };
    this.finalPrice.set(Number(row.precio_aprobado ?? row.precio_ingeniero) || 0);
    this.rejectReason.set('');
    this.publishMessage.set('');
    this.clientResponseReason.set('');
    this.contractNumber.set(this.suggestContractNumber(row));
    this.coordinatorName.set('');
    this.coordinatorPhone.set('');
    this.files.set([]);
    try {
      this.files.set(await this.service.listFiles(row.id));
    } catch {
      this.error.set('La solicitud se cargó, pero no se pudieron listar sus archivos.');
    }
    try {
      if (this.clients().length === 0) this.clients.set(await this.service.listClients());
      if (this.engineers().length === 0) this.engineers.set(await this.service.listEngineers());
    } catch {
      this.error.set('La solicitud se cargó, pero no se pudo completar el listado de apoyo.');
    }
  }

  closeDetail(): void {
    this.selected.set(null);
  }

  isPricable(row: SolicitudServicio | null): boolean {
    return !!row && (row.estado === 'PENDIENTE_PRECIO' || row.estado === 'COTIZADA');
  }

  isFileEditable(row: SolicitudServicio | null): boolean {
    return !!row && ['PENDIENTE_PRECIO', 'COTIZADA', 'APROBADA'].includes(row.estado);
  }

  async savePrice(): Promise<void> {
    const row = this.selected();
    if (!row || !this.priceForm.precio || this.priceForm.precio <= 0) {
      this.error.set('Ingresa un precio mayor a cero.');
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.price(row.id, {
        precio: this.priceForm.precio,
        ingeniero_id: this.isGerente() ? this.priceForm.ingeniero_id : null,
        observacion: this.priceForm.observacion.trim() || null
      });
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.snack.open('Precio registrado. Queda pendiente de aprobación de Gerencia.', 'Listo', { duration: 3500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo registrar el precio.'));
    } finally {
      this.saving.set(false);
    }
  }

  async approvePrice(): Promise<void> {
    const row = this.selected();
    if (!row) return;
    if (!this.finalPrice() || this.finalPrice() <= 0) {
      this.error.set('El precio aprobado debe ser mayor a cero.');
      return;
    }
    if (this.files().length === 0) {
      this.error.set('Sube al menos un archivo de la propuesta antes de aprobar con Gerencia.');
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.approve(row.id, this.finalPrice());
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.snack.open('Precio aprobado por Gerencia. Ahora puedes publicar la cotización.', 'Listo', { duration: 3500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo aprobar el precio.'));
    } finally {
      this.saving.set(false);
    }
  }

  async publish(): Promise<void> {
    const row = this.selected();
    if (!row || row.estado !== 'APROBADA') return;
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.publish(row.id, this.publishMessage().trim() || null);
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.snack.open('Cotización enviada a la app del cliente.', 'Listo', { duration: 3500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo publicar la cotización.'));
    } finally {
      this.saving.set(false);
    }
  }

  async respondClient(acepta: boolean): Promise<void> {
    const row = this.selected();
    if (!row || row.estado !== 'PUBLICADA') return;
    if (!acepta && this.clientResponseReason().trim().length < 5) {
      this.error.set('Indica el motivo por el que el cliente rechaza la cotización.');
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.respondAsManager(
        row.id,
        row.cliente_id,
        acepta,
        this.clientResponseReason().trim() || null
      );
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.snack.open(
        acepta ? 'Cliente aceptó la cotización.' : 'Cliente rechazó la cotización.',
        'Listo',
        { duration: 3000 }
      );
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo registrar la respuesta del cliente.'));
    } finally {
      this.saving.set(false);
    }
  }

  async uploadFile(event: Event): Promise<void> {
    const input = event.target as HTMLInputElement | null;
    const file = input?.files?.[0];
    const row = this.selected();
    if (!file || !row) return;
    this.uploading.set(true);
    this.error.set(null);
    try {
      await this.service.uploadFile(row.id, file);
      this.files.set(await this.service.listFiles(row.id));
      this.snack.open('Archivo cargado. Gerencia podrá aprobarlo y publicarlo.', 'Listo', { duration: 3000 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo cargar el archivo.'));
    } finally {
      this.uploading.set(false);
      if (input) input.value = '';
    }
  }

  async removeFile(archivo: SolicitudArchivo): Promise<void> {
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.removeFile(archivo);
      const row = this.selected();
      if (row) this.files.set(await this.service.listFiles(row.id));
      this.snack.open('Archivo eliminado.', 'Listo', { duration: 2500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo eliminar el archivo.'));
    } finally {
      this.saving.set(false);
    }
  }

  async openFile(archivo: SolicitudArchivo): Promise<void> {
    try {
      const url = await this.service.fileUrl(archivo);
      window.open(url, '_blank', 'noopener');
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo abrir el archivo.'));
    }
  }

  fileSize(bytes: number | null | undefined): string {
    if (!bytes) return '0 KB';
    if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  async reject(): Promise<void> {
    const row = this.selected();
    if (!row) return;
    if (this.rejectReason().trim().length < 5) {
      this.error.set('Indica el motivo del rechazo.');
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.reject(row.id, this.rejectReason().trim());
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.snack.open('Solicitud rechazada.', 'Listo', { duration: 2500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo rechazar la solicitud.'));
    } finally {
      this.saving.set(false);
    }
  }

  suggestContractNumber(row: SolicitudServicio): string {
    const prefix = row.tipo === 'OBRA' ? 'OBR' : row.tipo === 'ALQUILER' ? 'ALQ' : row.tipo === 'MIXTO' ? 'MIX' : 'BIM';
    return `CT-${prefix}-${new Date().getFullYear()}-${row.id.slice(0, 4).toUpperCase()}`;
  }

  async generateContract(row: SolicitudServicio): Promise<void> {
    if (!this.isGerente()) return;
    if (!row.cotizacion_id) {
      this.error.set('La solicitud no tiene cotización oficial para generar el contrato.');
      return;
    }
    const contractNumber = this.contractNumber().trim();
    if (!/^[A-Za-z0-9][A-Za-z0-9\-/]{3,29}$/.test(contractNumber)) {
      this.error.set('El N° de contrato debe tener entre 4 y 30 caracteres (letras, números y guiones).');
      return;
    }
    const phone = this.coordinatorPhone().trim();
    if (phone && !/^\+?[0-9 ]{7,15}$/.test(phone)) {
      this.error.set('El teléfono del coordinador no es válido.');
      return;
    }

    this.saving.set(true);
    this.error.set(null);
    try {
      await this.service.generateContract(
        row.id,
        contractNumber,
        this.coordinatorName().trim() || null,
        phone || null
      );
      await this.load();
      const updated = this.rows().find(item => item.id === row.id) ?? null;
      this.selected.set(updated);
      this.contractNumber.set('');
      this.coordinatorName.set('');
      this.coordinatorPhone.set('');
      this.snack.open(`Contrato ${contractNumber} generado desde la solicitud.`, 'Listo', { duration: 3500 });
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo generar el contrato.'));
    } finally {
      this.saving.set(false);
    }
  }

  openQuotation(quotationId: string | null): void {
    if (!quotationId) return;
    void this.router.navigate(['/cotizaciones'], { queryParams: { cotizacion: quotationId } });
  }

  openContract(contractId: string | null): void {
    if (!contractId) return;
    void this.router.navigate(['/contratos'], { queryParams: { contrato: contractId } });
  }

  ticketCode(row: SolicitudServicio): string {
    return `SS-${row.id.slice(0, 8).toUpperCase()}`;
  }

  clientLabel(row: SolicitudServicio): string {
    if (row.cliente) return displayNameOf(row.cliente);
    const client = this.clients().find(item => item.id === row.cliente_id);
    return client ? displayNameOf(client) : 'Cliente';
  }

  typeLabel(value: SolicitudServicioTipo): string {
    return TIPOS.find(item => item.value === value)?.label ?? value;
  }

  unitLabel(value: SolicitudServicioUnidad): string {
    return UNIDADES.find(item => item.value === value)?.label ?? value;
  }

  stateLabel(value: SolicitudServicioEstado): string {
    return ESTADOS.find(item => item.value === value)?.label ?? value;
  }

  statusTone(value: SolicitudServicioEstado): ChipTone {
    if (value === 'ACEPTADA') return 'ok';
    if (value === 'APROBADA') return 'teal';
    if (value === 'PUBLICADA') return 'navy';
    if (value === 'COTIZADA') return 'warn';
    if (value === 'RECHAZADA') return 'bad';
    return 'neutral';
  }

  dateLabel(value: string | null | undefined): string {
    if (!value) return '—';
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return '—';
    return date.toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      minimumFractionDigits: 2
    }).format(Number(value) || 0);
  }
}
