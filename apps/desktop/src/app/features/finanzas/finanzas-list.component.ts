import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatDialog } from '@angular/material/dialog';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { SettingsService } from '../../core/services/settings.service';
import { FinanzasService } from '../../core/services/finanzas.service';
import { ComplementosService } from '../../core/services/complementos.service';
import { DocumentViewerService } from '../../core/services/document-viewer.service';
import { DocumentViewerComponent } from '../../shared/document-viewer.component';
import {
  CartaFianza,
  CartaFianzaDraft,
  CartaFianzaHistorial,
  EstadoCartaFianza,
  TipoCartaFianza
} from '../../core/models/complementos.model';
import {
  AlquilerPendiente,
  AreaContratoFinanzas,
  CajaCategoria,
  CajaChica,
  CajaChicaMovimiento,
  CajaChicaRendicion,
  ClienteFinanzas,
  CobranzaEstado,
  Comprobante,
  ComprobanteDraft,
  ComprobanteEstado,
  ComprobanteItemDraft,
  ConfiguracionFacturacion,
  CuentaPorCobrar,
  CuentaPorPagar,
  DashboardFinanzas,
  DetraccionTipo,
  HitoPendiente,
  IgvMensual,
  MedioPago,
  ObraFinanzas,
  PagoEstado,
  ProveedorFinanzas,
  RendicionEstado,
  RentabilidadObra,
  SencicoMensual,
  ValorizacionPendiente
} from '../../core/models/finanzas.model';
import { ChipTone } from '../../core/ui/status';
import { clampPercent, errorText } from '../../core/ui/format';
import { splitIgvCents } from '@aicbim/shared/money';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { unidadLabel } from '../../core/data/precios-mercado-peru-2026';
import { MercadoService, ZonaMercado } from '../../core/services/mercado.service';

type Tab = 'resumen' | 'comprobantes' | 'cobranzas' | 'pagos' | 'caja' | 'impuestos' | 'rentabilidad' | 'garantias';
type OrigenForm = 'VALORIZACION' | 'ALQUILER' | 'HITO' | 'DIRECTA';
type CajaTab = 'movimientos' | 'rendiciones';

interface RentabilidadFila extends RentabilidadObra {
  esEstimado: boolean;
  areaReferencial: number;
  precioUnitario: number;
}

interface ItemForm {
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_unitario: number;
}

interface ComprobanteForm {
  tipo: 'FACTURA' | 'BOLETA';
  serie: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  moneda: string;
  cliente_id: string;
  obra_id: number | null;
  detraccion_codigo: string;
  observacion: string;
  items: ItemForm[];
}

interface CobroForm {
  comprobante_id: string;
  fecha: string;
  monto: number;
  medio_pago: MedioPago;
  referencia: string;
  cuenta_bancaria: string;
}

interface ConstanciaForm {
  comprobante_id: string;
  numero: string;
  fecha: string;
  monto: number;
  cuenta_bn: string;
}

interface CuentaForm {
  proveedor_id: string;
  obra_id: number | null;
  origen: string;
  origen_id: string;
  numero_factura: string;
  fecha_emision: string;
  fecha_vencimiento: string;
  fecha_programada_pago: string;
  moneda: string;
  subtotal: number;
  igv: number;
  total: number;
  detraccion: number;
  neto_pagar: number;
  observacion: string;
}

interface PagoForm {
  cuenta_por_pagar_id: string;
  fecha_programada: string;
  fecha_pago: string;
  monto: number;
  medio_pago: MedioPago;
  referencia: string;
}

interface CajaForm {
  obra_id: number | null;
  responsable_id: string;
  fondo_asignado: number;
  moneda: string;
  observacion: string;
}

interface GastoForm {
  fecha: string;
  categoria: CajaCategoria;
  descripcion: string;
  proveedor: string;
  numero_comprobante: string;
  monto: number;
  comprobante_path: string;
  observacion: string;
}

interface RendicionForm {
  periodo_inicio: string;
  periodo_fin: string;
  monto_reposicion: number | null;
}

const CATEGORIAS: { value: CajaCategoria; label: string }[] = [
  { value: 'MATERIALES', label: 'Materiales' },
  { value: 'MANO_OBRA', label: 'Mano de obra' },
  { value: 'MAQUINARIA', label: 'Maquinaria' },
  { value: 'SUBCONTRATOS', label: 'Subcontratos' },
  { value: 'GASTOS_GENERALES', label: 'Gastos generales' },
  { value: 'OTROS', label: 'Otros' }
];

const MEDIOS: { value: MedioPago; label: string }[] = [
  { value: 'TRANSFERENCIA', label: 'Transferencia' },
  { value: 'DEPOSITO', label: 'Depósito' },
  { value: 'EFECTIVO', label: 'Efectivo' },
  { value: 'CHEQUE', label: 'Cheque' },
  { value: 'DETRACCION', label: 'Detracción' },
  { value: 'OTRO', label: 'Otro' }
];

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

function firstOfMonth(): string {
  const date = new Date();
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-01`;
}

function formatMoney(value: number | null | undefined, currency = 'PEN'): string {
  return new Intl.NumberFormat('es-PE', {
    style: 'currency',
    currency,
    maximumFractionDigits: 2
  }).format(Number(value) || 0);
}

function shortDate(value: string | null | undefined): string {
  if (!value) return '—';
  const date = new Date(`${value}T00:00:00`);
  if (Number.isNaN(date.getTime())) return value;
  return date.toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
}

function emptyItem(): ItemForm {
  return { descripcion: '', unidad: 'UND', cantidad: 1, precio_unitario: 0 };
}

function emptyComprobanteForm(): ComprobanteForm {
  return {
    tipo: 'FACTURA',
    serie: 'F001',
    fecha_emision: today(),
    fecha_vencimiento: '',
    moneda: 'PEN',
    cliente_id: '',
    obra_id: null,
    detraccion_codigo: 'NINGUNO',
    observacion: '',
    items: [emptyItem()]
  };
}

function emptyCuentaForm(): CuentaForm {
  return {
    proveedor_id: '',
    obra_id: null,
    origen: 'ORDEN_COMPRA',
    origen_id: '',
    numero_factura: '',
    fecha_emision: today(),
    fecha_vencimiento: '',
    fecha_programada_pago: '',
    moneda: 'PEN',
    subtotal: 0,
    igv: 0,
    total: 0,
    detraccion: 0,
    neto_pagar: 0,
    observacion: ''
  };
}

function emptyGarantiaForm(): CartaFianzaDraft {
  return {
    tipo: 'FIEL_CUMPLIMIENTO',
    banco_o_aseguradora: '',
    numero: '',
    monto: 0,
    moneda: 'PEN',
    fecha_emision: today(),
    fecha_vencimiento: '',
    contrato_id: null,
    obra_id: null,
    estado: 'VIGENTE',
    storage_path: null,
    observacion: null
  };
}

@Component({
  selector: 'app-finanzas-list',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './finanzas-list.component.html',
  styleUrl: './finanzas-list.component.scss'
})
export class FinanzasListComponent implements OnInit {
  readonly auth = inject(AuthService);
  readonly connectivity = inject(ConnectivityService);
  private readonly fin = inject(FinanzasService);
  readonly mercado = inject(MercadoService);
  private readonly settings = inject(SettingsService);
  private readonly complementos = inject(ComplementosService);
  private readonly documentViewer = inject(DocumentViewerService);
  private readonly dialog = inject(MatDialog);
  private readonly snack = inject(MatSnackBar);
  private readonly route = inject(ActivatedRoute);

  readonly tabs: { key: Tab; label: string; icon: string }[] = [
    { key: 'resumen', label: 'Resumen', icon: 'space_dashboard' },
    { key: 'comprobantes', label: 'Comprobantes', icon: 'receipt_long' },
    { key: 'cobranzas', label: 'Cobranzas', icon: 'payments' },
    { key: 'pagos', label: 'Pagos', icon: 'account_balance' },
    { key: 'caja', label: 'Caja chica', icon: 'savings' },
    { key: 'impuestos', label: 'Impuestos', icon: 'percent' },
    { key: 'rentabilidad', label: 'Rentabilidad', icon: 'trending_up' },
    { key: 'garantias', label: 'Cartas fianza', icon: 'verified_user' }
  ];

  readonly categorias = CATEGORIAS;
  readonly medios = MEDIOS;
  readonly preciosMercado = computed(() => this.mercado.precios());
  readonly unidadLabel = unidadLabel;
  readonly zonas = this.mercado.zonas;
  precioMercadoSeleccionado = '';
  readonly garantiaTipos: { value: TipoCartaFianza; label: string }[] = [
    { value: 'FIEL_CUMPLIMIENTO', label: 'Fiel cumplimiento' },
    { value: 'ADELANTO', label: 'Adelanto' },
    { value: 'GARANTIA', label: 'Garantía' },
    { value: 'OTRA', label: 'Otra' }
  ];
  readonly garantiaEstados: { value: EstadoCartaFianza; label: string }[] = [
    { value: 'VIGENTE', label: 'Vigente' },
    { value: 'RENOVADA', label: 'Renovada' },
    { value: 'DEVUELTA', label: 'Devuelta' },
    { value: 'EJECUTADA', label: 'Ejecutada' }
  ];
  readonly activeTab = signal<Tab>('resumen');
  readonly loading = signal(true);
  readonly busy = signal(false);
  readonly warning = signal('');
  readonly online = this.connectivity.online;
  readonly canManage = computed(() => this.auth.canAny('finanzas.crear', 'finanzas.editar', 'comprobante.crear', 'comprobante.editar'));
  readonly canApprove = computed(() => this.auth.roles().includes('GER'));

  readonly comprobantes = signal<Comprobante[]>([]);
  readonly cxc = signal<CuentaPorCobrar[]>([]);
  readonly cxp = signal<CuentaPorPagar[]>([]);
  readonly cajas = signal<CajaChica[]>([]);
  readonly movimientos = signal<CajaChicaMovimiento[]>([]);
  readonly rendiciones = signal<CajaChicaRendicion[]>([]);
  readonly config = signal<ConfiguracionFacturacion | null>(null);
  readonly clientes = signal<ClienteFinanzas[]>([]);
  readonly obras = signal<ObraFinanzas[]>([]);
  readonly obrasConPresupuesto = signal<ObraFinanzas[]>([]);
  readonly areasContrato = signal<AreaContratoFinanzas[]>([]);
  readonly proveedores = signal<ProveedorFinanzas[]>([]);
  readonly responsables = signal<{ id: string; full_name: string }[]>([]);
  readonly valorizaciones = signal<ValorizacionPendiente[]>([]);
  readonly alquileres = signal<AlquilerPendiente[]>([]);
  readonly hitos = signal<HitoPendiente[]>([]);
  readonly detracciones = signal<DetraccionTipo[]>([]);
  readonly igv = signal<IgvMensual[]>([]);
  readonly sencico = signal<SencicoMensual[]>([]);
  readonly rentabilidad = signal<RentabilidadObra[]>([]);
  readonly selectedRentabilidad = signal<RentabilidadFila | null>(null);
  readonly contextLabel = signal('');
  readonly dashboard = signal<DashboardFinanzas | null>(null);
  readonly igvTasa = signal(0.18);
  readonly garantias = signal<CartaFianza[]>([]);
  readonly garantiasPorVencer = signal<CartaFianza[]>([]);
  readonly contratos = signal<{ id: string; contract_number: string | null }[]>([]);
  readonly selectedGarantia = signal<CartaFianza | null>(null);
  readonly historialGarantia = signal<CartaFianzaHistorial[]>([]);
  readonly showGarantiaForm = signal(false);
  readonly editingGarantiaId = signal<string | null>(null);
  readonly garantiaFile = signal<File | null>(null);
  garantiaForm: CartaFianzaDraft = emptyGarantiaForm();
  readonly canManageGarantias = computed(() => this.auth.can('garantia.crear') || this.auth.can('garantia.editar'));

  readonly search = signal('');
  readonly selectedCajaId = signal('');
  readonly cajaTab = signal<CajaTab>('movimientos');
  readonly selectedCxc = signal<CuentaPorCobrar | null>(null);
  readonly selectedCxp = signal<CuentaPorPagar | null>(null);
  readonly selectedCaja = computed(() => this.cajas().find(caja => caja.id === this.selectedCajaId()) ?? null);

  readonly filteredComprobantes = computed(() => {
    const term = this.search().trim().toLowerCase();
    if (!term) return this.comprobantes();
    return this.comprobantes().filter(row =>
      [row.serie, row.numero, row.cliente?.company_name, row.cliente?.full_name, row.obra?.title, row.estado]
        .some(value => (value ?? '').toString().toLowerCase().includes(term))
    );
  });

  readonly filteredCxc = computed(() => {
    const term = this.search().trim().toLowerCase();
    if (!term) return this.cxc();
    return this.cxc().filter(row =>
      [row.cliente, row.obra, row.serie, row.numero, row.estado_cobranza]
        .some(value => (value ?? '').toString().toLowerCase().includes(term))
    );
  });

  readonly filteredCxp = computed(() => {
    const term = this.search().trim().toLowerCase();
    if (!term) return this.cxp();
    return this.cxp().filter(row =>
      [row.proveedor, row.obra, row.numero_factura, row.estado_pago]
        .some(value => (value ?? '').toString().toLowerCase().includes(term))
    );
  });

  private tieneDatosReales(row: RentabilidadObra): boolean {
    return [
      row.facturado, row.materiales, row.mano_obra,
      row.maquinaria, row.subcontratos, row.total_costos
    ].some(value => Number(value) > 0);
  }

  private estimarRentabilidad(row: RentabilidadObra): RentabilidadFila {
    const precioUnitario = this.mercado.precioPorCodigo('OBRA-EJEC-001')?.precio_referencial ?? 1600;
    const igv = Number(this.igvTasa()) || 0.18;
    const obra = this.obras().find(item => item.id === row.obra_id);
    const areaRow = this.areasContrato().find(item => item.contract_id === obra?.contract_id);
    const facturadoObra = this.cxc()
      .filter(item => item.obra_id === row.obra_id)
      .reduce((sum, item) => sum + Number(item.total ?? 0), 0);
    const monto = Number(obra?.monto_contrato ?? areaRow?.total ?? facturadoObra ?? row.presupuesto_total ?? 0);
    const area = Number(areaRow?.estimated_area)
      || (precioUnitario > 0 ? monto / (precioUnitario * (1 + igv)) : 0)
      || 100;
    const subtotal = area * precioUnitario;
    const materiales = subtotal * 0.45;
    const manoObra = subtotal * 0.22;
    const maquinaria = subtotal * 0.08;
    const subcontratos = subtotal * 0.08;
    const gastosGenerales = subtotal * 0.07;
    const totalCostos = materiales + manoObra + maquinaria + subcontratos + gastosGenerales;
    const total = subtotal * (1 + igv);
    const margen = total - totalCostos - subtotal * igv;
    const progress = clampPercent(row.progress);

    return {
      ...row,
      status: 'ESTIMADO',
      estado: 'REFERENCIA MERCADO',
      progress,
      facturado: monto > 0 ? monto : total,
      valorizado: subtotal * progress / 100,
      materiales,
      mano_obra: manoObra,
      maquinaria,
      subcontratos,
      gastos_generales: gastosGenerales,
      total_costos: totalCostos,
      margen_real: margen,
      margen_real_pct: total > 0 ? margen / total * 100 : 0,
      presupuesto_subtotal: subtotal,
      presupuesto_total: total,
      utilidad_presupuestada: margen,
      margen_presupuestado_pct: 15,
      desvio_margen_pct: 0,
      esEstimado: true,
      areaReferencial: Math.round(area),
      precioUnitario
    };
  }

  readonly rentabilidadMostrada = computed<RentabilidadFila[]>(() =>
    this.rentabilidad().map(row =>
      this.tieneDatosReales(row)
        ? {
            ...row,
            progress: clampPercent(row.progress),
            esEstimado: false,
            areaReferencial: 0,
            precioUnitario: 0
          }
        : this.estimarRentabilidad(row)
    )
  );

  readonly stats = computed(() => {
    const comprobantes = this.comprobantes();
    const cxc = this.cxc();
    const cxp = this.cxp();
    const aprobados = [
      ...this.valorizaciones().map(row => row.total),
      ...this.alquileres().map(row => row.total),
      ...this.hitos().map(row => row.monto)
    ];
    const emitidos = comprobantes.filter(row => row.estado === 'EMITIDA');
    const cobrados = cxc.filter(row => row.estado_cobranza === 'COBRADA');
    const pagados = cxp.filter(row => row.estado_pago === 'PAGADA');
    return {
      aprobadosGER: aprobados.length,
      montoAprobado: aprobados.reduce((sum, monto) => sum + Number(monto ?? 0), 0),
      emitidos: emitidos.length,
      montoEmitido: emitidos.reduce((sum, row) => sum + Number(row.total ?? 0), 0),
      cobrados: cobrados.length,
      cobrado: cxc.reduce((sum, row) => sum + Number(row.cobrado ?? 0), 0),
      porCobrar: cxc.reduce((sum, row) => sum + Number(row.saldo ?? 0), 0),
      pagados: pagados.length,
      pagado: cxp.reduce((sum, row) => sum + Number(row.pagado ?? 0), 0),
      porPagar: cxp.reduce((sum, row) => sum + Number(row.saldo ?? 0), 0),
      porEmitir: comprobantes.filter(row => row.estado === 'PENDIENTE_EMISION').length,
      cxcVencida: cxc.filter(row => row.estado_cobranza === 'VENCIDA').reduce((sum, row) => sum + row.saldo, 0),
      cxpVencida: cxp.filter(row => row.estado_pago === 'VENCIDA').reduce((sum, row) => sum + row.saldo, 0),
      cajaSaldo: this.cajas().reduce((sum, row) => sum + row.saldo, 0),
      margen: this.rentabilidadMostrada().reduce((sum, row) => sum + row.margen_real, 0)
    };
  });

  readonly referenciaObra = computed(() => this.mercado.precioPorCodigo('OBRA-EJEC-001'));
  readonly referenciaBim = computed(() => this.mercado.precioPorCodigo('BIM-HORA-001'));
  readonly referenciaMaquinaria = computed(() => this.mercado.precioPorCodigo('MAQ-ALQ-001'));

  readonly costosReferencia = computed(() => {
    const zona = this.mercado.zona();
    const obra = this.referenciaObra();
    const bim = this.referenciaBim();
    const maquinaria = this.referenciaMaquinaria();
    const manoObra = this.mercado.manoObra();
    const factor = zona === 'AYACUCHO' ? 1.12 : 1;
    return [
      { concepto: 'Construcción casco gris', unidad: 'm²', precio: obra?.precio_referencial ?? 0, rango: obra?.rango_max ?? null },
      { concepto: 'Consultoría/modelado BIM', unidad: 'hora', precio: bim?.precio_referencial ?? 0, rango: bim?.rango_max ?? null },
      { concepto: 'Excavadora con operador', unidad: 'hora', precio: maquinaria?.precio_referencial ?? 0, rango: maquinaria?.rango_max ?? null },
      { concepto: 'Mano de obra · oficial', unidad: 'día', precio: manoObra.find(row => row.rol === 'Oficial')?.tarifa ?? 0, rango: Math.round((manoObra.find(row => row.rol === 'Oficial')?.tarifa ?? 0) * 115) / 100 },
      { concepto: 'Mano de obra · peón', unidad: 'día', precio: manoObra.find(row => row.rol === 'Peón')?.tarifa ?? 0, rango: Math.round((manoObra.find(row => row.rol === 'Peón')?.tarifa ?? 0) * 115) / 100 },
      { concepto: 'Gastos generales estimados', unidad: '% subtotal', precio: Math.round(8 * factor * 10) / 10, rango: Math.round(12 * factor * 10) / 10 }
    ];
  });

  compOrigin: OrigenForm = 'VALORIZACION';
  origenValorizacionId: number | null = null;
  origenAlquilerId: number | null = null;
  origenHitoId: string | null = null;
  comprobanteForm: ComprobanteForm = emptyComprobanteForm();
  cobroForm: CobroForm = { comprobante_id: '', fecha: today(), monto: 0, medio_pago: 'TRANSFERENCIA', referencia: '', cuenta_bancaria: '' };
  constanciaForm: ConstanciaForm = { comprobante_id: '', numero: '', fecha: today(), monto: 0, cuenta_bn: '' };
  cuentaForm: CuentaForm = emptyCuentaForm();
  pagoForm: PagoForm = { cuenta_por_pagar_id: '', fecha_programada: '', fecha_pago: today(), monto: 0, medio_pago: 'TRANSFERENCIA', referencia: '' };
  cajaForm: CajaForm = { obra_id: null, responsable_id: '', fondo_asignado: 0, moneda: 'PEN', observacion: '' };
  gastoForm: GastoForm = { fecha: today(), categoria: 'GASTOS_GENERALES', descripcion: '', proveedor: '', numero_comprobante: '', monto: 0, comprobante_path: '', observacion: '' };
  rendicionForm: RendicionForm = { periodo_inicio: firstOfMonth(), periodo_fin: today(), monto_reposicion: null };
  gastoFile: File | null = null;
  configForm: Partial<ConfiguracionFacturacion> = {};

  async ngOnInit(): Promise<void> {
    const params = this.route.snapshot.queryParamMap;
    const tab = params.get('tab');
    if (tab && this.tabs.some(item => item.key === tab)) this.activeTab.set(tab as Tab);
    await this.reload();
    this.applyContext(params.get('contrato'), params.get('proyecto'), params.get('obra'));
    if (this.online()) {
      const result = await this.fin.emitirPendientes().catch(() => ({ emitidos: 0, fallidos: 0 }));
      if (result.emitidos > 0) {
        this.toast(`${result.emitidos} comprobante(s) pendiente(s) emitido(s) al reconectar.`);
        await this.reloadComprobantes();
      }
    }
  }

  setTab(tab: Tab): void {
    this.activeTab.set(tab);
    this.search.set('');
  }

  setZona(value: string): void {
    if (value === 'LIMA' || value === 'AYACUCHO') this.mercado.setZona(value);
  }

  private applyContext(contrato: string | null, proyecto: string | null, obra: string | null): void {
    if (contrato) {
      const filtradas = this.garantias().filter(row => row.contrato_id === contrato);
      this.garantias.set(filtradas);
      this.garantiasPorVencer.set(this.garantiasPorVencer().filter(row => row.contrato_id === contrato));
      this.contextLabel.set(`Garantías del contrato ${contrato.slice(0, 8)}`);
    }
    if (proyecto) {
      const id = Number(proyecto);
      if (Number.isFinite(id)) {
        this.rentabilidad.set(this.rentabilidad().filter(row => row.obra_id === id));
        this.contextLabel.set(`Rentabilidad del proyecto #${id}`);
      }
    }
    if (obra) {
      const id = Number(obra);
      if (Number.isFinite(id)) {
        this.rentabilidad.set(this.rentabilidad().filter(row => row.obra_id === id));
        this.contextLabel.set(`Rentabilidad de la obra #${id}`);
      }
    }
  }

  openRentabilidad(row: RentabilidadFila): void {
    this.selectedRentabilidad.set(row);
  }

  closeRentabilidad(): void {
    this.selectedRentabilidad.set(null);
  }

  detalleCostos(row: RentabilidadFila): { etiqueta: string; valor: number }[] {
    return [
      { etiqueta: 'Materiales', valor: row.materiales },
      { etiqueta: 'Mano de obra', valor: row.mano_obra },
      { etiqueta: 'Maquinaria', valor: row.maquinaria },
      { etiqueta: 'Subcontratos', valor: row.subcontratos },
      { etiqueta: 'Gastos generales', valor: row.gastos_generales }
    ];
  }

  costoPorcentaje(row: RentabilidadFila, valor: number): number {
    return row.total_costos > 0 ? Math.round(valor / row.total_costos * 1000) / 10 : 0;
  }

  async reload(): Promise<void> {
    this.loading.set(true);
    this.warning.set('');
    const results = await Promise.allSettled([
      this.fin.listComprobantes(),
      this.fin.listCuentasPorCobrar(),
      this.fin.listCuentasPorPagar(),
      this.fin.listCajasChicas(),
      this.fin.getConfiguracionFacturacion(),
      this.fin.listClientes(),
      this.fin.listObras(),
      this.fin.listProveedores(),
      this.fin.listResponsables(),
      this.fin.listValorizacionesPendientes(),
      this.fin.listAlquileresPendientes(),
      this.fin.listHitosPendientes(),
      this.fin.listDetracciones(),
      this.fin.listIgvMensual(),
      this.fin.listSencicoMensual(),
      this.fin.listRentabilidad(),
      this.fin.getDashboardFinanzas(),
      this.settings.getParametros(),
      this.complementos.listGarantias(),
      this.complementos.listGarantiasPorVencer(),
      this.complementos.listContratos(),
      this.fin.listObrasConPresupuesto().catch(() => [])
    ]);

    const errors: string[] = [];
    const value = <T>(index: number): T | null => {
      const result = results[index];
      if (result.status === 'fulfilled') return result.value as T;
      errors.push(errorText(result.reason));
      return null;
    };

    this.comprobantes.set(value<Comprobante[]>(0) ?? []);
    this.cxc.set(value<CuentaPorCobrar[]>(1) ?? []);
    this.cxp.set(value<CuentaPorPagar[]>(2) ?? []);
    this.cajas.set(value<CajaChica[]>(3) ?? []);
    this.config.set(value<ConfiguracionFacturacion | null>(4));
    this.clientes.set(value<ClienteFinanzas[]>(5) ?? []);
    this.obras.set(value<ObraFinanzas[]>(6) ?? []);
    this.proveedores.set(value<ProveedorFinanzas[]>(7) ?? []);
    this.responsables.set(value<{ id: string; full_name: string }[]>(8) ?? []);
    this.valorizaciones.set(value<ValorizacionPendiente[]>(9) ?? []);
    this.alquileres.set(value<AlquilerPendiente[]>(10) ?? []);
    this.hitos.set(value<HitoPendiente[]>(11) ?? []);
    this.detracciones.set(value<DetraccionTipo[]>(12) ?? []);
    this.igv.set(value<IgvMensual[]>(13) ?? []);
    this.sencico.set(value<SencicoMensual[]>(14) ?? []);
    this.rentabilidad.set(value<RentabilidadObra[]>(15) ?? []);
    this.dashboard.set(value<DashboardFinanzas | null>(16));
    const parametros = value<{ igv_tasa?: number } | null>(17);
    this.igvTasa.set(Number(parametros?.igv_tasa) || 0.18);
    this.garantias.set(value<CartaFianza[]>(18) ?? []);
    this.garantiasPorVencer.set(value<CartaFianza[]>(19) ?? []);
    this.contratos.set(value<{ id: string; contract_number: string | null }[]>(20) ?? []);
    const obrasPresupuesto = value<ObraFinanzas[]>(21) ?? [];
    this.obrasConPresupuesto.set(obrasPresupuesto);
    const contratosConArea = obrasPresupuesto
      .map(obra => obra.contract_id)
      .filter((id): id is string => Boolean(id));
    this.areasContrato.set(await this.fin.listAreasPorContrato(contratosConArea).catch(() => []));

    const config = this.config();
    if (config) {
      this.configForm = { ...config };
      if (!this.comprobanteForm.serie) this.comprobanteForm.serie = config.serie_factura;
    }
    if (!this.selectedCajaId() && this.cajas().length > 0) {
      this.selectedCajaId.set(this.cajas()[0].id);
      await this.loadCaja(this.cajas()[0].id);
    }
    if (errors.length > 0) {
      this.warning.set(errors[0]);
    }
    this.loading.set(false);
  }

  async reloadComprobantes(): Promise<void> {
    try {
      this.comprobantes.set(await this.fin.listComprobantes());
      this.cxc.set(await this.fin.listCuentasPorCobrar());
      this.dashboard.set(await this.fin.getDashboardFinanzas());
    } catch (error) {
      this.warning.set(errorText(error));
    }
  }

  openGarantiaForm(row?: CartaFianza): void {
    if (row) {
      this.editingGarantiaId.set(row.id);
      this.garantiaForm = {
        tipo: row.tipo,
        banco_o_aseguradora: row.banco_o_aseguradora,
        numero: row.numero,
        monto: row.monto,
        moneda: row.moneda,
        fecha_emision: row.fecha_emision,
        fecha_vencimiento: row.fecha_vencimiento,
        contrato_id: row.contrato_id,
        obra_id: row.obra_id,
        estado: row.estado,
        storage_path: row.storage_path,
        observacion: row.observacion
      };
    } else {
      this.editingGarantiaId.set(null);
      this.garantiaForm = emptyGarantiaForm();
    }
    this.garantiaFile.set(null);
    this.showGarantiaForm.set(true);
  }

  closeGarantiaForm(): void {
    this.showGarantiaForm.set(false);
    this.editingGarantiaId.set(null);
    this.garantiaFile.set(null);
  }

  onGarantiaFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.garantiaFile.set(input.files?.[0] ?? null);
  }

  async saveGarantia(): Promise<void> {
    const draft = this.garantiaForm;
    if (!draft.banco_o_aseguradora.trim() || !draft.numero.trim() || !draft.fecha_vencimiento) {
      this.toast('Banco, número y vencimiento son obligatorios.');
      return;
    }
    this.busy.set(true);
    try {
      let storagePath = draft.storage_path;
      const file = this.garantiaFile();
      if (file) {
        storagePath = await this.documentViewer.upload('contracts', 'garantias', file);
      }
      const payload = { ...draft, storage_path: storagePath };
      if (this.editingGarantiaId()) await this.complementos.updateGarantia(this.editingGarantiaId()!, payload);
      else await this.complementos.createGarantia(payload);
      this.garantias.set(await this.complementos.listGarantias());
      this.garantiasPorVencer.set(await this.complementos.listGarantiasPorVencer());
      this.dashboard.set(await this.fin.getDashboardFinanzas());
      this.closeGarantiaForm();
      this.toast('Carta fianza guardada.');
    } catch (error) {
      this.warning.set(errorText(error, 'No se pudo guardar la carta fianza.'));
    } finally {
      this.busy.set(false);
    }
  }

  async deleteGarantia(row: CartaFianza): Promise<void> {
    if (!window.confirm(`¿Eliminar la carta fianza ${row.numero}?`)) return;
    try {
      await this.complementos.deleteGarantia(row);
      this.garantias.set(await this.complementos.listGarantias());
      this.garantiasPorVencer.set(await this.complementos.listGarantiasPorVencer());
      this.dashboard.set(await this.fin.getDashboardFinanzas());
      this.toast('Carta fianza eliminada.');
    } catch (error) {
      this.warning.set(errorText(error, 'No se pudo eliminar la carta fianza.'));
    }
  }

  async selectGarantia(row: CartaFianza): Promise<void> {
    this.selectedGarantia.set(row);
    try {
      this.historialGarantia.set(await this.complementos.listHistorialGarantia(row.id));
    } catch {
      this.historialGarantia.set([]);
    }
  }

  openGarantiaPdf(row: CartaFianza): void {
    if (!row.storage_path) {
      this.toast('La carta fianza no tiene archivo adjunto.');
      return;
    }
    this.dialog.open(DocumentViewerComponent, {
      width: 'min(1100px, 96vw)',
      maxWidth: '96vw',
      data: { bucket: 'contracts', path: row.storage_path, fileName: `Carta fianza ${row.numero}` }
    });
  }

  garantiaTipoLabel(value: TipoCartaFianza): string {
    return this.garantiaTipos.find(row => row.value === value)?.label ?? value;
  }

  garantiaEstadoLabel(value: EstadoCartaFianza): string {
    return this.garantiaEstados.find(row => row.value === value)?.label ?? value;
  }

  onTipoChange(): void {
    const config = this.config();
    if (!config) return;
    this.comprobanteForm.serie = this.comprobanteForm.tipo === 'BOLETA' ? config.serie_boleta : config.serie_factura;
  }

  onOrigenChange(): void {
    this.origenValorizacionId = null;
    this.origenAlquilerId = null;
    this.origenHitoId = null;
    this.comprobanteForm.items = [emptyItem()];
  }

  onObraChange(): void {
    const obra = this.obras().find(row => row.id === Number(this.comprobanteForm.obra_id));
    if (obra?.client_id) this.comprobanteForm.cliente_id = obra.client_id;
  }

  addItem(): void {
    this.comprobanteForm.items = [...this.comprobanteForm.items, emptyItem()];
  }

  removeItem(index: number): void {
    if (this.comprobanteForm.items.length <= 1) return;
    this.comprobanteForm.items = this.comprobanteForm.items.filter((_, i) => i !== index);
  }

  recalcDirecto(): void {
    this.comprobanteForm.items = this.comprobanteForm.items.map(item => ({
      ...item,
      cantidad: Number(item.cantidad) || 0,
      precio_unitario: Number(item.precio_unitario) || 0
    }));
  }

  aplicarPrecioMercado(): void {
    const precio = this.preciosMercado().find(row => row.id === this.precioMercadoSeleccionado);
    if (!precio) return;
    const [primero, ...resto] = this.comprobanteForm.items;
    this.comprobanteForm.items = [{
      ...(primero ?? emptyItem()),
      descripcion: precio.nombre,
      unidad: unidadLabel(precio.unidad),
      precio_unitario: precio.precio_referencial,
      cantidad: Number(primero?.cantidad) || 1
    }, ...resto];
    if (this.detracciones().some(row => row.codigo === precio.detraccion_codigo)) {
      this.comprobanteForm.detraccion_codigo = precio.detraccion_codigo;
    }
    this.recalcDirecto();
    this.toast(`Precio referencial Perú 2026 aplicado: ${formatMoney(precio.precio_referencial)} / ${unidadLabel(precio.unidad)}.`);
  }

  selectedValorizacion(): ValorizacionPendiente | null {
    return this.valorizaciones().find(row => row.id === this.origenValorizacionId) ?? null;
  }

  selectedAlquiler(): AlquilerPendiente | null {
    return this.alquileres().find(row => row.id === this.origenAlquilerId) ?? null;
  }

  selectedHito(): HitoPendiente | null {
    return this.hitos().find(row => row.id === this.origenHitoId) ?? null;
  }

  hitoSubtotal(): number {
    const totalCents = Math.round((Number(this.selectedHito()?.monto) || 0) * 100);
    return splitIgvCents(totalCents, this.igvTasa() * 100).subtotalCents / 100;
  }

  hitoIgv(): number {
    const totalCents = Math.round((Number(this.selectedHito()?.monto) || 0) * 100);
    return splitIgvCents(totalCents, this.igvTasa() * 100).igvCents / 100;
  }

  directoSubtotal(): number {
    return this.comprobanteForm.items.reduce(
      (sum, item) => sum + Number(item.cantidad || 0) * Number(item.precio_unitario || 0), 0
    );
  }

  directoIgv(): number {
    return Math.round(this.directoSubtotal() * this.igvTasa() * 100) / 100;
  }

  directoTotal(): number {
    return Math.round((this.directoSubtotal() + this.directoIgv()) * 100) / 100;
  }

  detraccionSeleccionada(): DetraccionTipo | null {
    return this.detracciones().find(row => row.codigo === this.comprobanteForm.detraccion_codigo) ?? null;
  }

  directoDetraccion(): number {
    const tipo = this.detraccionSeleccionada();
    if (!tipo || this.directoSubtotal() < tipo.monto_minimo) return 0;
    return Math.round(this.directoSubtotal() * tipo.porcentaje * 100) / 100;
  }

  clienteSeleccionado(): ClienteFinanzas | null {
    return this.clientes().find(row => row.id === this.comprobanteForm.cliente_id) ?? null;
  }

  directoRetencion(): number {
    const cliente = this.clienteSeleccionado();
    if (!cliente?.agente_retencion) return 0;
    return Math.round(this.directoTotal() * cliente.retencion_pct * 100) / 100;
  }

  directoNeto(): number {
    return Math.max(this.directoTotal() - this.directoDetraccion() - this.directoRetencion(), 0);
  }

  origenSubtotal(): number {
    if (this.compOrigin === 'VALORIZACION') return Number(this.selectedValorizacion()?.subtotal) || 0;
    if (this.compOrigin === 'ALQUILER') return Number(this.selectedAlquiler()?.subtotal) || 0;
    if (this.compOrigin === 'HITO') return this.hitoSubtotal();
    return this.directoSubtotal();
  }

  origenIgv(): number {
    if (this.compOrigin === 'VALORIZACION') return Number(this.selectedValorizacion()?.igv) || 0;
    if (this.compOrigin === 'ALQUILER') return Number(this.selectedAlquiler()?.igv) || 0;
    if (this.compOrigin === 'HITO') return this.hitoIgv();
    return this.directoIgv();
  }

  origenTotal(): number {
    if (this.compOrigin === 'VALORIZACION') return Number(this.selectedValorizacion()?.total) || 0;
    if (this.compOrigin === 'ALQUILER') return Number(this.selectedAlquiler()?.total) || 0;
    if (this.compOrigin === 'HITO') return Number(this.selectedHito()?.monto) || 0;
    return this.directoTotal();
  }

  async crearComprobante(): Promise<void> {
    if (this.busy()) return;
    this.busy.set(true);
    try {
      if (this.compOrigin === 'VALORIZACION') {
        if (!this.origenValorizacionId) throw new Error('Selecciona una valorización pendiente de facturar.');
        const id = await this.fin.crearDesdeValorizacion(this.origenValorizacionId, this.comprobanteForm.tipo, this.comprobanteForm.serie);
        this.toast('Comprobante creado. Ya puedes emitirlo.');
        await this.emitirPorId(id);
      } else if (this.compOrigin === 'ALQUILER') {
        if (!this.origenAlquilerId) throw new Error('Selecciona un alquiler pendiente de facturar.');
        const id = await this.fin.crearDesdeAlquiler(this.origenAlquilerId, this.comprobanteForm.tipo, this.comprobanteForm.serie);
        this.toast('Comprobante de alquiler creado. Ya puedes emitirlo.');
        await this.emitirPorId(id);
      } else if (this.compOrigin === 'HITO') {
        const hito = this.selectedHito();
        if (!hito) throw new Error('Selecciona un hito de pago pendiente de facturar.');
        const id = await this.fin.crearDesdeHito(hito, this.comprobanteForm.tipo, this.comprobanteForm.serie);
        this.toast('Comprobante de hito creado. Ya puedes emitirlo.');
        await this.emitirPorId(id);
      } else {
        await this.crearComprobanteDirecto();
      }
      this.resetComprobante();
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  private async crearComprobanteDirecto(): Promise<void> {
    if (!this.comprobanteForm.cliente_id) throw new Error('Selecciona el cliente del comprobante.');
    if (this.directoSubtotal() <= 0) throw new Error('Agrega al menos un ítem con importe mayor a cero.');
    const detraccion = this.detraccionSeleccionada();
    const draft: ComprobanteDraft = {
      tipo: this.comprobanteForm.tipo,
      origen: 'VENTA_DIRECTA',
      origen_id: null,
      cliente_id: this.comprobanteForm.cliente_id,
      obra_id: this.comprobanteForm.obra_id,
      valorizacion_id: null,
      valorizacion_alquiler_id: null,
      nota_referencia_id: null,
      serie: this.comprobanteForm.serie,
      fecha_emision: this.comprobanteForm.fecha_emision || today(),
      fecha_vencimiento: this.comprobanteForm.fecha_vencimiento || null,
      moneda: this.comprobanteForm.moneda,
      subtotal: this.directoSubtotal(),
      igv: this.directoIgv(),
      total: this.directoTotal(),
      detraccion_codigo: detraccion?.codigo ?? null,
      detraccion_pct: detraccion?.porcentaje ?? 0,
      detraccion_monto: this.directoDetraccion(),
      retencion_pct: this.clienteSeleccionado()?.agente_retencion ? this.clienteSeleccionado()?.retencion_pct ?? 0 : 0,
      retencion_monto: this.directoRetencion(),
      neto_pagar: this.directoNeto(),
      observacion: this.comprobanteForm.observacion || null,
      items: this.comprobanteForm.items
        .filter(item => item.descripcion.trim() && Number(item.cantidad) > 0)
        .map<ComprobanteItemDraft>(item => ({
          descripcion: item.descripcion.trim(),
          unidad: item.unidad || 'UND',
          cantidad: Number(item.cantidad),
          precio_unitario: Number(item.precio_unitario),
          partida_id: null
        }))
    };
    await this.fin.crearComprobante(draft);
    this.toast(this.online() ? 'Comprobante creado.' : 'Comprobante guardado sin conexión. Se emitirá al reconectar.');
  }

  private async emitirPorId(id: string): Promise<void> {
    if (!this.online()) {
      this.toast('Comprobante pendiente de emisión. Se emitirá al reconectar.');
      return;
    }
    try {
      await this.fin.emitirComprobante(id);
      this.toast('Comprobante emitido electrónicamente.');
    } catch (error) {
      this.toast(`Pendiente de emisión: ${errorText(error)}`);
    }
  }

  async emitir(row: Comprobante): Promise<void> {
    if (this.busy()) return;
    this.busy.set(true);
    try {
      await this.fin.emitirComprobante(row.id);
      this.toast('Comprobante emitido electrónicamente.');
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async emitirTodos(): Promise<void> {
    this.busy.set(true);
    try {
      const result = await this.fin.emitirPendientes();
      this.toast(`${result.emitidos} emitido(s), ${result.fallidos} pendiente(s).`);
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async anular(row: Comprobante): Promise<void> {
    const motivo = window.prompt('Motivo de anulación del comprobante:');
    if (!motivo) return;
    this.busy.set(true);
    try {
      await this.fin.anularComprobante(row.id, motivo);
      this.toast('Comprobante anulado.');
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async notaCredito(row: Comprobante): Promise<void> {
    const motivo = window.prompt('Motivo de la nota de crédito:');
    if (!motivo) return;
    this.busy.set(true);
    try {
      const serie = this.config()?.serie_nota_credito ?? 'FC01';
      await this.fin.crearNotaCredito(row.id, motivo, serie);
      this.toast('Nota de crédito creada. Emítela desde la bandeja.');
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async verArchivo(bucket: 'comprobantes' | 'caja-chica', path: string | null): Promise<void> {
    if (!path) return;
    try {
      const url = await this.fin.signedUrl(bucket, path);
      window.open(url, '_blank', 'noopener');
    } catch (error) {
      this.toast(errorText(error));
    }
  }

  openCobro(row: CuentaPorCobrar): void {
    this.selectedCxc.set(row);
    this.cobroForm = {
      comprobante_id: row.id,
      fecha: today(),
      monto: row.saldo,
      medio_pago: 'TRANSFERENCIA',
      referencia: '',
      cuenta_bancaria: ''
    };
    this.constanciaForm = {
      comprobante_id: row.id,
      numero: '',
      fecha: today(),
      monto: row.detraccion_monto,
      cuenta_bn: ''
    };
  }

  async registrarCobro(): Promise<void> {
    this.busy.set(true);
    try {
      await this.fin.registrarCobro({
        comprobante_id: this.cobroForm.comprobante_id,
        fecha: this.cobroForm.fecha,
        monto: Number(this.cobroForm.monto),
        medio_pago: this.cobroForm.medio_pago,
        referencia: this.cobroForm.referencia || null,
        cuenta_bancaria: this.cobroForm.cuenta_bancaria || null
      });
      this.toast('Cobro registrado.');
      this.selectedCxc.set(null);
      await this.reloadComprobantes();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async guardarConstancia(): Promise<void> {
    if (!this.constanciaForm.numero.trim()) {
      this.toast('Ingresa el número de la constancia de detracción.');
      return;
    }
    this.busy.set(true);
    try {
      await this.fin.registrarConstancia({
        comprobante_id: this.constanciaForm.comprobante_id,
        numero: this.constanciaForm.numero.trim(),
        fecha: this.constanciaForm.fecha,
        monto: Number(this.constanciaForm.monto),
        cuenta_bn: this.constanciaForm.cuenta_bn || null,
        archivo_path: null,
        observacion: null
      });
      this.toast('Constancia de detracción registrada.');
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  recalcCuenta(): void {
    const subtotal = Number(this.cuentaForm.subtotal) || 0;
    const igv = Math.round(subtotal * this.igvTasa() * 100) / 100;
    const total = Math.round((subtotal + igv) * 100) / 100;
    this.cuentaForm.igv = igv;
    this.cuentaForm.total = total;
    this.cuentaForm.neto_pagar = Math.max(total - (Number(this.cuentaForm.detraccion) || 0), 0);
  }

  async guardarCuenta(): Promise<void> {
    if (!this.cuentaForm.proveedor_id) {
      this.toast('Selecciona el proveedor de la factura.');
      return;
    }
    if (Number(this.cuentaForm.subtotal) <= 0) {
      this.toast('Ingresa el subtotal de la factura.');
      return;
    }
    this.busy.set(true);
    try {
      await this.fin.crearCuentaPorPagar({
        proveedor_id: this.cuentaForm.proveedor_id,
        obra_id: this.cuentaForm.obra_id,
        origen: this.cuentaForm.origen,
        origen_id: this.cuentaForm.origen_id || this.cuentaForm.numero_factura || `MANUAL-${Date.now()}`,
        numero_factura: this.cuentaForm.numero_factura || null,
        fecha_emision: this.cuentaForm.fecha_emision,
        fecha_vencimiento: this.cuentaForm.fecha_vencimiento || null,
        fecha_programada_pago: this.cuentaForm.fecha_programada_pago || null,
        moneda: this.cuentaForm.moneda,
        subtotal: Number(this.cuentaForm.subtotal),
        igv: Number(this.cuentaForm.igv),
        total: Number(this.cuentaForm.total),
        detraccion: Number(this.cuentaForm.detraccion) || 0,
        neto_pagar: Number(this.cuentaForm.neto_pagar),
        observacion: this.cuentaForm.observacion || null
      });
      this.toast(this.online() ? 'Factura de proveedor registrada.' : 'Factura guardada sin conexión.');
      this.cuentaForm = emptyCuentaForm();
      await this.reload();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  openPago(row: CuentaPorPagar): void {
    this.selectedCxp.set(row);
    this.pagoForm = {
      cuenta_por_pagar_id: row.id,
      fecha_programada: row.fecha_programada_pago ?? today(),
      fecha_pago: today(),
      monto: row.saldo,
      medio_pago: 'TRANSFERENCIA',
      referencia: ''
    };
  }

  async programarPago(): Promise<void> {
    this.busy.set(true);
    try {
      await this.fin.programarPago({
        cuenta_por_pagar_id: this.pagoForm.cuenta_por_pagar_id,
        fecha_programada: this.pagoForm.fecha_programada,
        monto: Number(this.pagoForm.monto),
        medio_pago: this.pagoForm.medio_pago,
        referencia: this.pagoForm.referencia || null
      });
      this.toast('Pago programado.');
      this.selectedCxp.set(null);
      await this.reload();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async registrarPago(): Promise<void> {
    this.busy.set(true);
    try {
      await this.fin.registrarPago({
        cuenta_por_pagar_id: this.pagoForm.cuenta_por_pagar_id,
        fecha_pago: this.pagoForm.fecha_pago,
        monto: Number(this.pagoForm.monto),
        medio_pago: this.pagoForm.medio_pago,
        referencia: this.pagoForm.referencia || null
      });
      this.toast('Pago registrado.');
      this.selectedCxp.set(null);
      await this.reload();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async crearCaja(): Promise<void> {
    if (!this.cajaForm.obra_id) {
      this.toast('Selecciona la obra de la caja chica.');
      return;
    }
    this.busy.set(true);
    try {
      await this.fin.crearCaja({
        obra_id: Number(this.cajaForm.obra_id),
        responsable_id: this.cajaForm.responsable_id || null,
        fondo_asignado: Number(this.cajaForm.fondo_asignado) || 0,
        moneda: this.cajaForm.moneda,
        estado: 'ACTIVA',
        observacion: this.cajaForm.observacion || null
      });
      this.toast('Caja chica creada.');
      this.cajaForm = { obra_id: null, responsable_id: '', fondo_asignado: 0, moneda: 'PEN', observacion: '' };
      await this.reload();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async selectCaja(id: string): Promise<void> {
    this.selectedCajaId.set(id);
    this.cajaTab.set('movimientos');
    await this.loadCaja(id);
  }

  private async loadCaja(id: string): Promise<void> {
    try {
      this.movimientos.set(await this.fin.listMovimientos(id));
      this.rendiciones.set(await this.fin.listRendiciones(id));
    } catch (error) {
      this.warning.set(errorText(error));
    }
  }

  onGastoFile(event: Event): void {
    const input = event.target as HTMLInputElement;
    this.gastoFile = input.files?.[0] ?? null;
  }

  async crearGasto(): Promise<void> {
    const caja = this.selectedCaja();
    if (!caja) {
      this.toast('Selecciona una caja chica.');
      return;
    }
    if (!this.gastoForm.descripcion.trim() || Number(this.gastoForm.monto) <= 0) {
      this.toast('Ingresa la descripción y el monto del gasto.');
      return;
    }
    this.busy.set(true);
    try {
      let path = this.gastoForm.comprobante_path;
      if (this.gastoFile && this.online()) {
        path = await this.fin.uploadCajaFile(caja.id, this.gastoFile);
      }
      await this.fin.crearGasto({
        caja_id: caja.id,
        fecha: this.gastoForm.fecha,
        categoria: this.gastoForm.categoria,
        descripcion: this.gastoForm.descripcion.trim(),
        proveedor: this.gastoForm.proveedor || null,
        numero_comprobante: this.gastoForm.numero_comprobante || null,
        monto: Number(this.gastoForm.monto),
        centro_costo_id: caja.obra_id,
        comprobante_path: path || null,
        estado: 'BORRADOR',
        observacion: this.gastoForm.observacion || null
      });
      this.toast(this.online() ? 'Gasto registrado.' : 'Gasto guardado sin conexión.');
      this.gastoForm = { fecha: today(), categoria: 'GASTOS_GENERALES', descripcion: '', proveedor: '', numero_comprobante: '', monto: 0, comprobante_path: '', observacion: '' };
      this.gastoFile = null;
      await this.loadCaja(caja.id);
      this.cajas.set(await this.fin.listCajasChicas());
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async enviarGasto(row: CajaChicaMovimiento): Promise<void> {
    try {
      await this.fin.enviarGasto(row.id, row.caja_id);
      await this.loadCaja(row.caja_id);
    } catch (error) {
      this.toast(errorText(error));
    }
  }

  async anularGasto(row: CajaChicaMovimiento): Promise<void> {
    if (!window.confirm('¿Anular este gasto de caja chica?')) return;
    try {
      await this.fin.anularGasto(row.id, row.caja_id);
      await this.loadCaja(row.caja_id);
      this.cajas.set(await this.fin.listCajasChicas());
    } catch (error) {
      this.toast(errorText(error));
    }
  }

  async aprobarGasto(row: CajaChicaMovimiento): Promise<void> {
    try {
      await this.fin.aprobarGasto(row.id, row.caja_id);
      this.toast('Gasto aprobado e imputado a la obra.');
      await this.loadCaja(row.caja_id);
      this.cajas.set(await this.fin.listCajasChicas());
    } catch (error) {
      this.toast(errorText(error));
    }
  }

  async crearRendicion(): Promise<void> {
    const caja = this.selectedCaja();
    if (!caja) return;
    this.busy.set(true);
    try {
      await this.fin.crearRendicion({
        caja_id: caja.id,
        periodo_inicio: this.rendicionForm.periodo_inicio,
        periodo_fin: this.rendicionForm.periodo_fin,
        monto_reposicion: this.rendicionForm.monto_reposicion
      });
      this.toast('Rendición enviada a revisión.');
      this.cajaTab.set('rendiciones');
      await this.loadCaja(caja.id);
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async aprobarRendicion(row: CajaChicaRendicion): Promise<void> {
    this.busy.set(true);
    try {
      await this.fin.aprobarRendicion(row.id);
      this.toast('Rendición aprobada y fondo repuesto.');
      await this.loadCaja(row.caja_id);
      this.cajas.set(await this.fin.listCajasChicas());
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  async guardarConfiguracion(): Promise<void> {
    this.busy.set(true);
    try {
      await this.fin.saveConfiguracion(this.configForm);
      this.toast('Configuración de facturación guardada.');
      await this.reload();
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.busy.set(false);
    }
  }

  resetComprobante(): void {
    this.precioMercadoSeleccionado = '';
    this.origenValorizacionId = null;
    this.origenAlquilerId = null;
    this.origenHitoId = null;
    this.comprobanteForm = emptyComprobanteForm();
    const config = this.config();
    if (config) this.comprobanteForm.serie = config.serie_factura;
  }

  comprobanteTone(estado: ComprobanteEstado): ChipTone {
    switch (estado) {
      case 'EMITIDA': return 'ok';
      case 'PENDIENTE_EMISION': return 'warn';
      case 'ANULADA':
      case 'RECHAZADA': return 'bad';
      default: return 'neutral';
    }
  }

  cobranzaTone(estado: CobranzaEstado): ChipTone {
    switch (estado) {
      case 'COBRADA': return 'ok';
      case 'VENCIDA': return 'bad';
      case 'POR_EMITIR': return 'warn';
      case 'ANULADA': return 'neutral';
      default: return 'teal';
    }
  }

  pagoTone(estado: PagoEstado): ChipTone {
    switch (estado) {
      case 'PAGADA': return 'ok';
      case 'VENCIDA': return 'bad';
      case 'ANULADA': return 'neutral';
      default: return 'warn';
    }
  }

  cajaTone(estado: string): ChipTone {
    switch (estado) {
      case 'ACTIVA': return 'ok';
      case 'SUSPENDIDA': return 'warn';
      case 'CERRADA': return 'neutral';
      default: return 'neutral';
    }
  }

  movimientoTone(estado: string): ChipTone {
    switch (estado) {
      case 'APROBADO': return 'ok';
      case 'EN_REVISION': return 'warn';
      case 'ANULADO': return 'neutral';
      case 'OBSERVADO': return 'bad';
      default: return 'teal';
    }
  }

  rendicionTone(estado: RendicionEstado): ChipTone {
    switch (estado) {
      case 'APROBADA': return 'ok';
      case 'EN_REVISION': return 'warn';
      case 'ANULADA': return 'neutral';
      case 'OBSERVADA': return 'bad';
      default: return 'teal';
    }
  }

  clienteNombre(cliente: Comprobante['cliente']): string {
    return cliente?.company_name || cliente?.full_name || 'Sin cliente';
  }

  money(value: number | null | undefined, currency = 'PEN'): string {
    return formatMoney(value, currency);
  }

  number(value: number | null | undefined, digits = 0): string {
    return new Intl.NumberFormat('es-PE', {
      minimumFractionDigits: digits,
      maximumFractionDigits: digits
    }).format(Number(value ?? 0));
  }

  referenciaValor(unidad: string, value: number | null | undefined): string {
    return unidad.startsWith('%') ? `${this.number(value, 1)}%` : this.money(value);
  }

  date(value: string | null | undefined): string {
    return shortDate(value);
  }

  hoy(): string {
    return today();
  }

  private toast(message: string): void {
    this.snack.open(message, 'Cerrar', { duration: 4200 });
  }
}
