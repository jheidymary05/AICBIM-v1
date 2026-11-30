import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ContractsService } from '../../core/services/contracts.service';
import { displayNameOf } from '../../core/services/clients.service';
import { FinanzasService } from '../../core/services/finanzas.service';
import { LogisticaService } from '../../core/services/logistica.service';
import { MaquinariaService } from '../../core/services/maquinaria.service';
import { ObrasService } from '../../core/services/obras.service';
import { QuotationsService } from '../../core/services/quotations.service';
import { errorText } from '../../core/ui/format';
import { serviceLine } from '../../core/ui/status';
import { FlotaResumen } from '../../core/models/maquinaria.model';
import { ObraResumen } from '../../core/models/obras.model';

type ReportKey =
  | 'cotizaciones'
  | 'contratos'
  | 'valorizaciones'
  | 'informe-obra'
  | 'partes'
  | 'equipo'
  | 'kardex'
  | 'cxc'
  | 'cxp'
  | 'rentabilidad';

type ColumnType = 'text' | 'money' | 'number' | 'date';

interface ReportColumn {
  key: string;
  label: string;
  type?: ColumnType;
}

type ReportRow = Record<string, string | number | null>;

interface ReportDefinition {
  key: ReportKey;
  title: string;
  description: string;
  icon: string;
  group: string;
  requires?: 'obra' | 'equipo';
}

const REPORTS: ReportDefinition[] = [
  {
    key: 'cotizaciones',
    title: 'Cotizaciones',
    description: 'Pipeline comercial con cliente, línea, estado y fecha de registro.',
    icon: 'request_quote',
    group: 'Comercial'
  },
  {
    key: 'contratos',
    title: 'Contratos',
    description: 'Contratos vigentes y cerrados con monto y fecha de firma.',
    icon: 'description',
    group: 'Comercial'
  },
  {
    key: 'valorizaciones',
    title: 'Valorizaciones',
    description: 'Valorizaciones de una obra con subtotal, IGV y estado de facturación.',
    icon: 'receipt_long',
    group: 'Obra',
    requires: 'obra'
  },
  {
    key: 'informe-obra',
    title: 'Informe mensual de obra',
    description: 'Resumen mensual de valorización, partes y costo operativo de la obra.',
    icon: 'summarize',
    group: 'Obra',
    requires: 'obra'
  },
  {
    key: 'partes',
    title: 'Partes diarios',
    description: 'Partes de campo con estado, clima y recursos registrados.',
    icon: 'assignment',
    group: 'Obra',
    requires: 'obra'
  },
  {
    key: 'equipo',
    title: 'Historial de equipo',
    description: 'Partes diarios de un equipo con horas, combustible y costo.',
    icon: 'precision_manufacturing',
    group: 'Maquinaria',
    requires: 'equipo'
  },
  {
    key: 'kardex',
    title: 'Kardex de almacén',
    description: 'Movimientos valorizados de insumos y saldos por almacén.',
    icon: 'inventory_2',
    group: 'Logística'
  },
  {
    key: 'cxc',
    title: 'Cuentas por cobrar',
    description: 'Cartera de clientes con vencimiento, cobrado y saldo.',
    icon: 'payments',
    group: 'Finanzas'
  },
  {
    key: 'cxp',
    title: 'Cuentas por pagar',
    description: 'Facturas de proveedores con vencimiento, pagado y saldo.',
    icon: 'account_balance',
    group: 'Finanzas'
  },
  {
    key: 'rentabilidad',
    title: 'Rentabilidad por obra',
    description: 'Facturado, costo real y margen contra el presupuesto.',
    icon: 'trending_up',
    group: 'Finanzas'
  }
];

const MONEY = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', maximumFractionDigits: 2 });

function monthOf(value: string | null | undefined): string {
  return (value ?? '').slice(0, 7);
}

function shortDate(value: string | null | undefined): string {
  if (!value) return '—';
  const date = new Date(`${value.slice(0, 10)}T00:00:00`);
  if (Number.isNaN(date.getTime())) return value;
  return date.toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, char => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;'
  }[char] ?? char));
}

@Component({
  selector: 'app-reportes',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule],
  templateUrl: './reportes.component.html',
  styleUrl: './reportes.component.scss'
})
export class ReportesComponent implements OnInit {
  private readonly fin = inject(FinanzasService);
  private readonly quotations = inject(QuotationsService);
  private readonly contracts = inject(ContractsService);
  private readonly obrasService = inject(ObrasService);
  private readonly logistica = inject(LogisticaService);
  private readonly maquinaria = inject(MaquinariaService);
  private readonly snack = inject(MatSnackBar);

  readonly reports = REPORTS;
  readonly active = signal<ReportKey>('cotizaciones');
  readonly activeDef = computed(() => REPORTS.find(report => report.key === this.active()) ?? REPORTS[0]);
  readonly columns = signal<ReportColumn[]>([]);
  readonly rows = signal<ReportRow[]>([]);
  readonly obras = signal<ObraResumen[]>([]);
  readonly equipos = signal<FlotaResumen[]>([]);
  readonly loading = signal(false);
  readonly exporting = signal(false);
  readonly error = signal('');

  selectedObraId: number | null = null;
  selectedEquipoId = '';

  async ngOnInit(): Promise<void> {
    await Promise.all([this.loadObras(), this.loadEquipos()]);
    await this.loadReport();
  }

  async selectReport(key: ReportKey): Promise<void> {
    if (this.active() === key) return;
    this.active.set(key);
    await this.loadReport();
  }

  async onObraChange(): Promise<void> {
    await this.loadReport();
  }

  async onEquipoChange(): Promise<void> {
    await this.loadReport();
  }

  private async loadObras(): Promise<void> {
    try {
      const rows = await this.obrasService.listObras();
      this.obras.set(rows);
      if (!this.selectedObraId && rows.length > 0) this.selectedObraId = rows[0].id;
    } catch {
      this.obras.set([]);
    }
  }

  private async loadEquipos(): Promise<void> {
    try {
      const rows = await this.maquinaria.listFlota();
      this.equipos.set(rows);
      if (!this.selectedEquipoId && rows.length > 0) this.selectedEquipoId = rows[0].id;
    } catch {
      this.equipos.set([]);
    }
  }

  async loadReport(): Promise<void> {
    if (this.loading()) return;
    const def = this.activeDef();
    if (def.requires === 'obra' && !this.selectedObraId) {
      this.rows.set([]);
      this.columns.set([]);
      this.error.set('Selecciona una obra para generar el reporte.');
      return;
    }
    if (def.requires === 'equipo' && !this.selectedEquipoId) {
      this.rows.set([]);
      this.columns.set([]);
      this.error.set('Selecciona un equipo para generar el reporte.');
      return;
    }

    this.loading.set(true);
    this.error.set('');
    try {
      switch (def.key) {
        case 'cotizaciones': await this.loadCotizaciones(); break;
        case 'contratos': await this.loadContratos(); break;
        case 'valorizaciones': await this.loadValorizaciones(); break;
        case 'informe-obra': await this.loadInformeObra(); break;
        case 'partes': await this.loadPartes(); break;
        case 'equipo': await this.loadEquipo(); break;
        case 'kardex': await this.loadKardex(); break;
        case 'cxc': await this.loadCxc(); break;
        case 'cxp': await this.loadCxp(); break;
        case 'rentabilidad': await this.loadRentabilidad(); break;
      }
    } catch (error) {
      this.rows.set([]);
      this.columns.set([]);
      this.error.set(errorText(error));
    } finally {
      this.loading.set(false);
    }
  }

  private async loadCotizaciones(): Promise<void> {
    const rows = await this.quotations.list();
    this.columns.set([
      { key: 'cliente', label: 'Cliente' },
      { key: 'titulo', label: 'Solicitud' },
      { key: 'linea', label: 'Línea' },
      { key: 'estado', label: 'Estado' },
      { key: 'fecha', label: 'Registro', type: 'date' },
      { key: 'total', label: 'Total', type: 'money' },
      { key: 'contrato', label: 'Contrato' }
    ]);
    this.rows.set(rows.map(row => ({
      cliente: displayNameOf(row.client),
      titulo: row.title,
      linea: serviceLine(row.tipo ?? row.service_line).label,
      estado: row.status,
      fecha: row.created_at,
      total: row.total ?? 0,
      contrato: row.contract?.contract_number ?? '—'
    })));
  }

  private async loadContratos(): Promise<void> {
    const rows = await this.contracts.list();
    this.columns.set([
      { key: 'numero', label: 'Contrato' },
      { key: 'cliente', label: 'Cliente' },
      { key: 'titulo', label: 'Título' },
      { key: 'linea', label: 'Línea' },
      { key: 'estado', label: 'Estado' },
      { key: 'firmado', label: 'Firma', type: 'date' },
      { key: 'monto', label: 'Monto', type: 'money' }
    ]);
    this.rows.set(rows.map(row => ({
      numero: row.contract_number,
      cliente: displayNameOf(row.client),
      titulo: row.title,
      linea: serviceLine(row.service_line).label,
      estado: row.status,
      firmado: row.signed_date ?? null,
      monto: row.total_amount ?? 0
    })));
  }

  private async loadValorizaciones(): Promise<void> {
    const rows = await this.obrasService.listValorizaciones(this.selectedObraId!);
    this.columns.set([
      { key: 'numero', label: 'N°', type: 'number' },
      { key: 'periodo', label: 'Periodo' },
      { key: 'fecha', label: 'Fecha', type: 'date' },
      { key: 'estado', label: 'Estado' },
      { key: 'subtotal', label: 'Subtotal', type: 'money' },
      { key: 'igv', label: 'IGV', type: 'money' },
      { key: 'total', label: 'Total', type: 'money' },
      { key: 'facturada', label: 'Facturada' }
    ]);
    this.rows.set(rows.map(row => ({
      numero: row.numero,
      periodo: `${shortDate(row.periodo_inicio)} al ${shortDate(row.periodo_fin)}`,
      fecha: row.fecha,
      estado: row.estado,
      subtotal: row.subtotal,
      igv: row.igv,
      total: row.total,
      facturada: row.facturada ? 'Sí' : 'No'
    })));
  }

  private async loadInformeObra(): Promise<void> {
    const [valorizaciones, partes, rentabilidad] = await Promise.all([
      this.obrasService.listValorizaciones(this.selectedObraId!),
      this.obrasService.listPartes(this.selectedObraId!),
      this.fin.listRentabilidad()
    ]);
    const months = new Map<string, { valorizado: number; partes: number; costo: number }>();
    const bucket = (periodo: string) => {
      const current = months.get(periodo) ?? { valorizado: 0, partes: 0, costo: 0 };
      months.set(periodo, current);
      return current;
    };
    for (const row of valorizaciones) bucket(monthOf(row.fecha)).valorizado += row.total;
    for (const row of partes) {
      const current = bucket(monthOf(row.fecha));
      current.partes += 1;
      current.costo += (row.personal ?? []).reduce((sum, item) => sum + item.costo, 0)
        + (row.equipos ?? []).reduce((sum, item) => sum + item.costo, 0);
    }
    const rent = rentabilidad.find(row => row.obra_id === this.selectedObraId);
    this.columns.set([
      { key: 'periodo', label: 'Periodo' },
      { key: 'valorizado', label: 'Valorizado', type: 'money' },
      { key: 'partes', label: 'Partes', type: 'number' },
      { key: 'costo', label: 'Costo de partes', type: 'money' },
      { key: 'margen', label: 'Margen estimado', type: 'money' },
      { key: 'margen_obra', label: 'Margen real acumulado', type: 'money' }
    ]);
    this.rows.set([...months.entries()]
      .sort(([a], [b]) => b.localeCompare(a))
      .map(([periodo, data]) => ({
        periodo,
        valorizado: data.valorizado,
        partes: data.partes,
        costo: data.costo,
        margen: data.valorizado - data.costo,
        margen_obra: rent?.margen_real ?? null
      })));
  }

  private async loadPartes(): Promise<void> {
    const rows = await this.obrasService.listPartes(this.selectedObraId!);
    this.columns.set([
      { key: 'fecha', label: 'Fecha', type: 'date' },
      { key: 'estado', label: 'Estado' },
      { key: 'clima', label: 'Clima' },
      { key: 'partidas', label: 'Partidas', type: 'number' },
      { key: 'personal', label: 'Personal', type: 'number' },
      { key: 'equipos', label: 'Equipos', type: 'number' },
      { key: 'observaciones', label: 'Observaciones' }
    ]);
    this.rows.set(rows.map(row => ({
      fecha: row.fecha,
      estado: row.estado,
      clima: row.clima ?? '—',
      partidas: row.partidas?.length ?? 0,
      personal: row.personal?.length ?? 0,
      equipos: row.equipos?.length ?? 0,
      observaciones: row.observaciones ?? ''
    })));
  }

  private async loadEquipo(): Promise<void> {
    const rows = await this.maquinaria.listPartes(this.selectedEquipoId);
    this.columns.set([
      { key: 'fecha', label: 'Fecha', type: 'date' },
      { key: 'obra', label: 'Obra' },
      { key: 'operador', label: 'Operador' },
      { key: 'horas', label: 'Horas', type: 'number' },
      { key: 'combustible', label: 'Galones', type: 'number' },
      { key: 'costo', label: 'Costo', type: 'money' },
      { key: 'facturable', label: 'Facturable', type: 'money' },
      { key: 'estado', label: 'Estado' }
    ]);
    this.rows.set(rows.map(row => ({
      fecha: row.fecha,
      obra: row.obra?.title ?? '—',
      operador: row.operador?.nombre ?? '—',
      horas: row.horas_trabajadas,
      combustible: row.combustible_galones,
      costo: row.costo_total,
      facturable: row.monto_facturable,
      estado: row.estado
    })));
  }

  private async loadKardex(): Promise<void> {
    const rows = await this.logistica.listKardex();
    this.columns.set([
      { key: 'fecha', label: 'Fecha', type: 'date' },
      { key: 'almacen', label: 'Almacén' },
      { key: 'insumo', label: 'Insumo' },
      { key: 'tipo', label: 'Tipo' },
      { key: 'cantidad', label: 'Cantidad', type: 'number' },
      { key: 'costo_unitario', label: 'Costo unit.', type: 'money' },
      { key: 'costo_total', label: 'Costo total', type: 'money' },
      { key: 'saldo_cantidad', label: 'Saldo cant.', type: 'number' },
      { key: 'saldo_valor', label: 'Saldo valor', type: 'money' }
    ]);
    this.rows.set(rows.map(row => ({
      fecha: row.fecha,
      almacen: row.almacen,
      insumo: `${row.insumo_codigo} · ${row.insumo}`,
      tipo: row.tipo,
      cantidad: row.cantidad,
      costo_unitario: row.costo_unitario,
      costo_total: row.costo_total,
      saldo_cantidad: row.saldo_cantidad,
      saldo_valor: row.saldo_valor
    })));
  }

  private async loadCxc(): Promise<void> {
    const rows = await this.fin.listCuentasPorCobrar();
    this.columns.set([
      { key: 'cliente', label: 'Cliente' },
      { key: 'comprobante', label: 'Comprobante' },
      { key: 'vencimiento', label: 'Vence', type: 'date' },
      { key: 'moneda', label: 'Moneda' },
      { key: 'total', label: 'Total', type: 'money' },
      { key: 'cobrado', label: 'Cobrado', type: 'money' },
      { key: 'saldo', label: 'Saldo', type: 'money' },
      { key: 'dias', label: 'Días vencido', type: 'number' },
      { key: 'estado', label: 'Estado' }
    ]);
    this.rows.set(rows.map(row => ({
      cliente: row.cliente,
      comprobante: `${row.serie}-${row.numero ?? 'PENDIENTE'}`,
      vencimiento: row.fecha_vencimiento,
      moneda: row.moneda,
      total: row.total,
      cobrado: row.cobrado,
      saldo: row.saldo,
      dias: row.dias_vencido,
      estado: row.estado_cobranza
    })));
  }

  private async loadCxp(): Promise<void> {
    const rows = await this.fin.listCuentasPorPagar();
    this.columns.set([
      { key: 'proveedor', label: 'Proveedor' },
      { key: 'factura', label: 'Factura' },
      { key: 'obra', label: 'Obra' },
      { key: 'vencimiento', label: 'Vence', type: 'date' },
      { key: 'moneda', label: 'Moneda' },
      { key: 'total', label: 'Total', type: 'money' },
      { key: 'pagado', label: 'Pagado', type: 'money' },
      { key: 'saldo', label: 'Saldo', type: 'money' },
      { key: 'estado', label: 'Estado' }
    ]);
    this.rows.set(rows.map(row => ({
      proveedor: row.proveedor,
      factura: row.numero_factura ?? row.origen_id,
      obra: row.obra ?? '—',
      vencimiento: row.fecha_vencimiento,
      moneda: row.moneda,
      total: row.neto_pagar,
      pagado: row.pagado,
      saldo: row.saldo,
      estado: row.estado_pago
    })));
  }

  private async loadRentabilidad(): Promise<void> {
    const rows = await this.fin.listRentabilidad();
    this.columns.set([
      { key: 'obra', label: 'Obra' },
      { key: 'codigo', label: 'Código' },
      { key: 'facturado', label: 'Facturado', type: 'money' },
      { key: 'costo', label: 'Costo real', type: 'money' },
      { key: 'margen', label: 'Margen real', type: 'money' },
      { key: 'margen_pct', label: 'Margen %', type: 'number' },
      { key: 'presupuesto', label: 'Margen presup. %', type: 'number' },
      { key: 'desvio', label: 'Desvío pp', type: 'number' }
    ]);
    this.rows.set(rows.map(row => ({
      obra: row.title,
      codigo: row.project_code ?? '—',
      facturado: row.facturado,
      costo: row.total_costos,
      margen: row.margen_real,
      margen_pct: row.margen_real_pct,
      presupuesto: row.margen_presupuestado_pct,
      desvio: row.desvio_margen_pct
    })));
  }

  cell(row: ReportRow, column: ReportColumn): string {
    const value = row[column.key];
    if (value === null || value === undefined || value === '') return '—';
    if (column.type === 'money') return MONEY.format(Number(value) || 0);
    if (column.type === 'number') return Number(value).toLocaleString('es-PE');
    if (column.type === 'date') return shortDate(String(value));
    return String(value);
  }

  async exportExcel(): Promise<void> {
    if (this.rows().length === 0 || this.exporting()) return;
    this.exporting.set(true);
    try {
      const XLSX = await import('xlsx');
      const data = this.rows().map(row => {
        const mapped: Record<string, string | number | null> = {};
        for (const column of this.columns()) mapped[column.label] = row[column.key] ?? null;
        return mapped;
      });
      const sheet = XLSX.utils.json_to_sheet(data);
      const book = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(book, sheet, this.activeDef().title.slice(0, 31));
      XLSX.writeFile(book, `${this.fileBase()}.xlsx`);
      this.toast('Reporte exportado a Excel.');
    } catch (error) {
      this.toast(errorText(error));
    } finally {
      this.exporting.set(false);
    }
  }

  print(): void {
    if (this.rows().length === 0) return;
    const win = window.open('', '_blank', 'width=1100,height=800');
    if (!win) {
      this.toast('El navegador bloqueó la ventana de impresión.');
      return;
    }
    const title = this.activeDef().title;
    const subtitle = this.selectedLabel();
    const header = this.columns().map(column => `<th>${escapeHtml(column.label)}</th>`).join('');
    const body = this.rows().map(row => `<tr>${this.columns().map(column => `<td class="${column.type === 'money' || column.type === 'number' ? 'num' : ''}">${escapeHtml(this.cell(row, column))}</td>`).join('')}</tr>`).join('');
    win.document.write(`<!doctype html><html lang="es"><head><meta charset="utf-8"><title>${escapeHtml(title)}</title>
      <style>
        body{font-family:Arial,sans-serif;color:#1f2937;margin:32px}
        h1{font-size:20px;margin:0;color:#0b2a54}
        p{font-size:12px;color:#64748b;margin:4px 0 18px}
        table{width:100%;border-collapse:collapse;font-size:11px}
        th{background:#f1f5f9;text-align:left;padding:7px 8px;border-bottom:1px solid #cbd5e1;text-transform:uppercase;font-size:9px;letter-spacing:.04em;color:#475569}
        td{padding:7px 8px;border-bottom:1px solid #e2e8f0;vertical-align:top}
        .num{text-align:right;white-space:nowrap}
        footer{margin-top:18px;font-size:10px;color:#94a3b8}
      </style></head><body>
      <h1>${escapeHtml(title)}</h1>
      <p>${escapeHtml(subtitle)} · ${this.rows().length} fila(s) · Generado ${new Date().toLocaleString('es-PE')}</p>
      <table><thead><tr>${header}</tr></thead><tbody>${body}</tbody></table>
      <footer>AIC BIM · Reporte generado por el sistema</footer>
      </body></html>`);
    win.document.close();
    win.focus();
    setTimeout(() => win.print(), 250);
  }

  selectedLabel(): string {
    if (this.activeDef().requires === 'obra') {
      return this.obras().find(row => row.id === this.selectedObraId)?.title ?? 'Obra sin seleccionar';
    }
    if (this.activeDef().requires === 'equipo') {
      const equipo = this.equipos().find(row => row.id === this.selectedEquipoId);
      return equipo ? `${equipo.codigo_interno || equipo.codigo} · ${equipo.nombre}` : 'Equipo sin seleccionar';
    }
    return 'Todas las áreas';
  }

  private fileBase(): string {
    const label = this.activeDef().requires === 'obra'
      ? this.obras().find(row => row.id === this.selectedObraId)?.project_code ?? 'obra'
      : this.activeDef().requires === 'equipo'
        ? this.equipos().find(row => row.id === this.selectedEquipoId)?.codigo_interno ?? 'equipo'
        : 'general';
    return `${this.activeDef().key}-${label}-${new Date().toISOString().slice(0, 10)}`;
  }

  private toast(message: string): void {
    this.snack.open(message, 'Cerrar', { duration: 4500 });
  }
}
