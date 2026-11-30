import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { LogisticaService } from '../../core/services/logistica.service';
import {
  Almacen,
  CotizacionDraft,
  CotizacionResumen,
  EppEntrega,
  Herramienta,
  HerramientaDraft,
  HerramientaEntrega,
  HerramientaEntregaDraft,
  InsumoRefLog,
  KardexMovimiento,
  LogOrdenCompraTipo,
  LogRequerimientoPrioridad,
  MovimientoDraft,
  ObraRefLog,
  OrdenCompraResumen,
  ProveedorDraftLog,
  ProveedorLog,
  RequerimientoDraftLog,
  RequerimientoItem,
  RequerimientoItemDraft,
  RequerimientoResumen,
  StockAlmacen,
  StockMinimo,
  TrabajadorLog
} from '../../core/models/logistica.model';
import { ChipTone } from '../../core/ui/status';
import { errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type Tab = 'requerimientos' | 'compras' | 'almacen' | 'herramientas' | 'proveedores';

type ReqForm = Omit<RequerimientoDraftLog, 'obra_id'> & { obra_id: number | null };
type CotForm = Omit<CotizacionDraft, 'requerimiento_id'> & { requerimiento_id: string };

const REQ_LABELS: Record<string, string> = {
  BORRADOR: 'Borrador',
  EN_REVISION: 'En revisión',
  APROBADO: 'Aprobado',
  ATENDIDO: 'Atendido',
  ANULADO: 'Anulado'
};

const OC_LABELS: Record<string, string> = {
  EMITIDA: 'Emitida',
  RECIBIDA_PARCIAL: 'Recepción parcial',
  RECIBIDA: 'Recibida',
  ANULADA: 'Anulada'
};

const MOV_LABELS: Record<string, string> = {
  INGRESO: 'Ingreso',
  SALIDA: 'Salida',
  TRANSFERENCIA: 'Transferencia',
  AJUSTE: 'Ajuste',
  DEVOLUCION: 'Devolución'
};

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

function emptyItem(): RequerimientoItemDraft {
  return {
    insumo_id: '',
    partida_id: '',
    descripcion: '',
    unidad: 'UND',
    cantidad: 1,
    precio_estimado: 0,
    fecha_requerida: ''
  };
}

function emptyReq(): ReqForm {
  return {
    obra_id: null,
    descripcion: '',
    justificacion: '',
    fecha_requerida: today(),
    prioridad: 'MEDIA',
    items: [emptyItem()]
  };
}

function emptyCot(requerimientoId = ''): CotForm {
  return {
    requerimiento_id: requerimientoId,
    proveedor_id: '',
    fecha: today(),
    moneda: 'PEN',
    plazo_dias: 0,
    validez_dias: 15,
    observacion: '',
    items: []
  };
}

function emptyMov(): MovimientoDraft {
  return {
    tipo: 'SALIDA',
    almacen_origen_id: '',
    almacen_destino_id: '',
    insumo_id: '',
    cantidad: 1,
    costo_unitario: 0,
    fecha: today(),
    partida_id: '',
    obra_id: '',
    orden_trabajo_id: '',
    guia: '',
    observacion: ''
  };
}

function emptyTool(): HerramientaDraft {
  return {
    codigo: '',
    nombre: '',
    insumo_id: '',
    marca: '',
    modelo: '',
    serie: '',
    costo: 0,
    observacion: ''
  };
}

function emptyDelivery(): HerramientaEntregaDraft {
  return {
    herramienta_id: '',
    trabajador_id: '',
    obra_id: null,
    fecha_entrega: today(),
    observacion: ''
  };
}

function emptyProvider(): ProveedorDraftLog {
  return {
    ruc: '',
    razon_social: '',
    nombre_comercial: '',
    tipo: 'EMPRESA',
    contacto: '',
    telefono: '',
    email: '',
    direccion: '',
    rubro: '',
    es_buen_contribuyente: false,
    es_agente_retencion: false,
    observacion: ''
  };
}

@Component({
  selector: 'app-logistica-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './logistica-list.component.html',
  styleUrl: './logistica-list.component.scss'
})
export class LogisticaListComponent implements OnInit {
  private readonly service = inject(LogisticaService);
  private readonly auth = inject(AuthService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly snack = inject(MatSnackBar);
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);

  readonly isLoading = signal(true);
  readonly dataWarning = signal<string | null>(null);
  readonly busy = signal<string | null>(null);
  readonly activeTab = signal<Tab>('requerimientos');
  readonly obraFilter = signal<number | null>(null);
  readonly online = this.connectivity.online;

  readonly obras = signal<ObraRefLog[]>([]);
  readonly insumos = signal<InsumoRefLog[]>([]);
  readonly proveedores = signal<ProveedorLog[]>([]);
  readonly requerimientos = signal<RequerimientoResumen[]>([]);
  readonly ordenes = signal<OrdenCompraResumen[]>([]);
  readonly almacenes = signal<Almacen[]>([]);
  readonly stock = signal<StockAlmacen[]>([]);
  readonly kardex = signal<KardexMovimiento[]>([]);
  readonly stockMinimo = signal<StockMinimo[]>([]);
  readonly herramientas = signal<Herramienta[]>([]);
  readonly entregas = signal<HerramientaEntrega[]>([]);
  readonly trabajadores = signal<TrabajadorLog[]>([]);

  readonly selectedReq = signal<RequerimientoResumen | null>(null);
  readonly reqItems = signal<RequerimientoItem[]>([]);
  readonly reqCotizaciones = signal<CotizacionResumen[]>([]);
  readonly loadingDetail = signal(false);

  readonly showReqForm = signal(false);
  readonly showCotForm = signal(false);
  readonly showMovForm = signal(false);
  readonly showToolForm = signal(false);
  readonly showProviderForm = signal(false);

  readonly canManage = computed(() =>
    this.auth.can('logistica.crear') || this.auth.can('logistica.editar') || this.auth.roles().includes('GER')
  );
  readonly canApprove = computed(() => this.auth.canAccessApprovals());
  readonly canPersonal = computed(() =>
    this.auth.can('personal.crear') || this.auth.can('personal.editar') || this.auth.roles().includes('GER')
  );

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'requerimientos', label: 'Requerimientos', icon: 'assignment' },
    { key: 'compras', label: 'Compras', icon: 'shopping_cart' },
    { key: 'almacen', label: 'Almacén y kardex', icon: 'inventory_2' },
    { key: 'herramientas', label: 'Herramientas', icon: 'handyman' },
    { key: 'proveedores', label: 'Proveedores', icon: 'storefront' }
  ];

  readonly prioridades: LogRequerimientoPrioridad[] = ['BAJA', 'MEDIA', 'ALTA', 'URGENTE'];
  readonly tiposOc: LogOrdenCompraTipo[] = ['COMPRA', 'SERVICIO'];
  readonly tiposMov = Object.keys(MOV_LABELS) as MovimientoDraft['tipo'][];
  readonly reqLabels = REQ_LABELS;
  readonly ocLabels = OC_LABELS;
  readonly movLabels = MOV_LABELS;

  reqForm: ReqForm = emptyReq();
  cotForm: CotForm = emptyCot();
  movForm: MovimientoDraft = emptyMov();
  toolForm: HerramientaDraft = emptyTool();
  deliveryForm: HerramientaEntregaDraft = emptyDelivery();
  providerForm: ProveedorDraftLog = emptyProvider();
  receiveAlmacen = '';
  receiveFecha = today();

  readonly stats = computed(() => ({
    requerimientos: this.requerimientos().filter(row => ['BORRADOR', 'EN_REVISION', 'APROBADO'].includes(row.estado)).length,
    ordenes: this.ordenes().filter(row => row.estado !== 'RECIBIDA' && row.estado !== 'ANULADA').length,
    alertasStock: this.stockMinimo().filter(row => row.nivel !== 'OK').length,
    herramientasPrestadas: this.herramientas().filter(row => row.estado === 'PRESTADA').length,
    valorStock: this.stock().reduce((sum, row) => sum + Number(row.valor_total ?? 0), 0)
  }));

  async ngOnInit(): Promise<void> {
    const tab = this.route.snapshot.queryParamMap.get('tab');
    const tabs: Tab[] = ['requerimientos', 'compras', 'almacen', 'herramientas', 'proveedores'];
    if (tab && tabs.includes(tab as typeof tabs[number])) this.activeTab.set(tab as Tab);
    const obra = Number(this.route.snapshot.queryParamMap.get('obra'));
    if (Number.isFinite(obra) && obra > 0) this.obraFilter.set(obra);
    await this.load();
  }

  async load(): Promise<void> {
    this.isLoading.set(true);
    const results = await Promise.allSettled([
      this.service.listObras(),
      this.service.listInsumos(),
      this.service.listProveedores(),
      this.service.listRequerimientos(),
      this.service.listOrdenesCompra(),
      this.service.listAlmacenes(),
      this.service.listStock(),
      this.service.listKardex(),
      this.service.listStockMinimo(),
      this.service.listHerramientas(),
      this.service.listHerramientasEntregadas(),
      this.service.listTrabajadores()
    ]);
    const [obras, insumos, proveedores, requerimientos, ordenes, almacenes, stock, kardex, minimo, herramientas, entregas, trabajadores] = results;

    if (obras.status === 'fulfilled') this.obras.set(obras.value);
    if (insumos.status === 'fulfilled') this.insumos.set(insumos.value);
    if (proveedores.status === 'fulfilled') this.proveedores.set(proveedores.value);
    const obra = this.obraFilter();
    if (requerimientos.status === 'fulfilled') {
      this.requerimientos.set(obra ? requerimientos.value.filter(row => row.obra_id === obra) : requerimientos.value);
    }
    if (ordenes.status === 'fulfilled') {
      this.ordenes.set(obra ? ordenes.value.filter(row => row.centro_costo_id === obra) : ordenes.value);
    }
    if (almacenes.status === 'fulfilled') this.almacenes.set(almacenes.value);
    if (stock.status === 'fulfilled') this.stock.set(stock.value);
    if (kardex.status === 'fulfilled') this.kardex.set(kardex.value);
    if (minimo.status === 'fulfilled') this.stockMinimo.set(minimo.value);
    if (herramientas.status === 'fulfilled') this.herramientas.set(herramientas.value);
    if (entregas.status === 'fulfilled') this.entregas.set(entregas.value);
    if (trabajadores.status === 'fulfilled') this.trabajadores.set(trabajadores.value);

    const failed = results.filter(result => result.status === 'rejected');
    this.dataWarning.set(failed.length
      ? errorText((failed[0] as PromiseRejectedResult).reason, 'Algunas secciones no se pudieron cargar.')
      : null);
    if (!this.receiveAlmacen) this.receiveAlmacen = this.almacenes()[0]?.id ?? '';
    this.isLoading.set(false);
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
  }

  openObra(obraId: number | null | undefined): void {
    if (obraId == null) return;
    this.router.navigate(['/obras', obraId]);
  }

  clearObraFilter(): void {
    this.obraFilter.set(null);
    void this.load();
  }

  openCreateReq(): void {
    this.reqForm = emptyReq();
    this.reqForm.obra_id = this.obraFilter() ?? this.obras()[0]?.id ?? null;
    this.showReqForm.set(true);
  }

  addReqItem(): void {
    this.reqForm.items = [...this.reqForm.items, emptyItem()];
  }

  removeReqItem(index: number): void {
    if (this.reqForm.items.length === 1) return;
    this.reqForm.items = this.reqForm.items.filter((_, i) => i !== index);
  }

  async createReq(): Promise<void> {
    if (!this.reqForm.obra_id) {
      this.snack.open('Selecciona la obra del requerimiento.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set('req-create');
    try {
      await this.service.createRequerimiento({ ...this.reqForm, obra_id: this.reqForm.obra_id });
      this.showReqForm.set(false);
      await this.load();
      this.snack.open('Requerimiento guardado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar el requerimiento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async openReq(row: RequerimientoResumen): Promise<void> {
    this.selectedReq.set(row);
    this.loadingDetail.set(true);
    try {
      const [items, cotizaciones] = await Promise.all([
        this.service.listRequerimientoItems(row.id),
        this.service.listCotizaciones(row.id)
      ]);
      this.reqItems.set(items);
      this.reqCotizaciones.set(cotizaciones);
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo cargar el detalle.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.loadingDetail.set(false);
    }
  }

  async enviarReq(row: RequerimientoResumen): Promise<void> {
    this.busy.set(`req-send-${row.id}`);
    try {
      await this.service.enviarRequerimiento(row.id);
      await this.load();
      if (this.selectedReq()?.id === row.id) await this.openReq(row);
      this.snack.open('Requerimiento enviado a aprobación.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar el requerimiento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async anularReq(row: RequerimientoResumen): Promise<void> {
    this.busy.set(`req-void-${row.id}`);
    try {
      await this.service.anularRequerimiento(row);
      await this.load();
      this.snack.open('Requerimiento anulado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo anular el requerimiento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openCotForm(): void {
    const req = this.selectedReq();
    if (!req) return;
    this.cotForm = emptyCot(req.id);
    this.cotForm.proveedor_id = this.proveedores()[0]?.id ?? '';
    this.cotForm.items = this.reqItems().map(item => ({
      requerimiento_item_id: item.id,
      descripcion: item.descripcion,
      unidad: item.unidad,
      cantidad: item.cantidad,
      precio_unitario: item.precio_estimado,
      orden: item.orden
    }));
    this.showCotForm.set(true);
  }

  addCotItem(): void {
    this.cotForm.items = [...this.cotForm.items, {
      requerimiento_item_id: '',
      descripcion: '',
      unidad: 'UND',
      cantidad: 1,
      precio_unitario: 0,
      orden: this.cotForm.items.length
    }];
  }

  removeCotItem(index: number): void {
    this.cotForm.items = this.cotForm.items.filter((_, i) => i !== index);
  }

  async createCot(): Promise<void> {
    this.busy.set('cot-create');
    try {
      await this.service.createCotizacion(this.cotForm);
      this.showCotForm.set(false);
      const req = this.selectedReq();
      if (req) await this.openReq(req);
      await this.load();
      this.snack.open('Cotización registrada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la cotización.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async generarOrden(cot: CotizacionResumen): Promise<void> {
    const req = this.selectedReq();
    if (!req) return;
    this.busy.set(`oc-create-${cot.id}`);
    try {
      await this.service.crearOrdenCompra(req.id, cot.id);
      await this.load();
      await this.openReq(req);
      this.activeTab.set('compras');
      this.snack.open('Orden de compra generada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo generar la orden de compra.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async enviarOrden(row: OrdenCompraResumen): Promise<void> {
    this.busy.set(`oc-send-${row.id}`);
    try {
      await this.service.enviarOrdenCompra(row.id);
      await this.load();
      this.snack.open('Orden enviada a aprobación.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo enviar la orden.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async recibirOrden(row: OrdenCompraResumen): Promise<void> {
    if (!this.receiveAlmacen) {
      this.snack.open('Selecciona el almacén de recepción.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.busy.set(`oc-receive-${row.id}`);
    try {
      await this.service.recibirOrdenCompra(row.id, this.receiveAlmacen, this.receiveFecha);
      await this.load();
      this.snack.open('Recepción registrada y stock actualizado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo recibir la orden.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openMovForm(): void {
    this.movForm = emptyMov();
    this.movForm.obra_id = String(this.obras()[0]?.id ?? '');
    this.movForm.almacen_origen_id = this.almacenes()[0]?.id ?? '';
    this.movForm.almacen_destino_id = this.almacenes()[0]?.id ?? '';
    this.showMovForm.set(true);
  }

  async createMov(): Promise<void> {
    this.busy.set('mov-create');
    try {
      await this.service.registrarMovimiento(this.movForm);
      this.showMovForm.set(false);
      await this.load();
      this.snack.open('Movimiento registrado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el movimiento.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openToolForm(): void {
    this.toolForm = emptyTool();
    this.showToolForm.set(true);
  }

  async createTool(): Promise<void> {
    this.busy.set('tool-create');
    try {
      await this.service.createHerramienta(this.toolForm);
      this.showToolForm.set(false);
      await this.load();
      this.snack.open('Herramienta registrada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la herramienta.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async entregar(): Promise<void> {
    this.busy.set('tool-deliver');
    try {
      await this.service.entregarHerramienta(this.deliveryForm);
      this.deliveryForm = emptyDelivery();
      await this.load();
      this.snack.open('Herramienta entregada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la entrega.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  async devolver(row: HerramientaEntrega): Promise<void> {
    this.busy.set(`tool-return-${row.id}`);
    try {
      await this.service.devolverHerramienta(row);
      await this.load();
      this.snack.open('Devolución registrada.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar la devolución.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.busy.set(null);
    }
  }

  openProviderForm(): void {
    this.providerForm = emptyProvider();
    this.showProviderForm.set(true);
  }

  async createProvider(): Promise<void> {
    this.busy.set('provider-create');
    try {
      await this.service.createProveedor(this.providerForm);
      this.showProviderForm.set(false);
      await this.load();
      this.snack.open('Proveedor registrado.', 'Cerrar', { duration: 3500 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo registrar el proveedor.'), 'Cerrar', { duration: 6000 });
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

  reqTone(estado: string): ChipTone {
    switch (estado) {
      case 'APROBADO': return 'ok';
      case 'ATENDIDO': return 'teal';
      case 'EN_REVISION': return 'warn';
      case 'ANULADO': return 'bad';
      default: return 'neutral';
    }
  }

  ocTone(estado: string): ChipTone {
    switch (estado) {
      case 'RECIBIDA': return 'ok';
      case 'RECIBIDA_PARCIAL': return 'warn';
      case 'ANULADA': return 'bad';
      default: return 'teal';
    }
  }

  stockTone(nivel: string): ChipTone {
    return nivel === 'CRITICO' ? 'bad' : nivel === 'REPONER' ? 'warn' : 'ok';
  }

  eppTone(row: EppEntrega): ChipTone {
    return row.fecha_reposicion && row.fecha_reposicion < today() ? 'bad' : 'neutral';
  }

  toolTone(estado: string): ChipTone {
    switch (estado) {
      case 'DISPONIBLE': return 'ok';
      case 'PRESTADA': return 'warn';
      case 'MANTENIMIENTO': return 'warn';
      case 'BAJA': return 'bad';
      default: return 'neutral';
    }
  }
}
