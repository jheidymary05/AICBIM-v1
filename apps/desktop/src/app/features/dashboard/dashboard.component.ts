import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { AuthService } from '../../core/services/auth.service';
import { ProjectsService } from '../../core/services/projects.service';
import { QuotationsService } from '../../core/services/quotations.service';
import { ClientsService, displayNameOf } from '../../core/services/clients.service';
import { FinanzasService } from '../../core/services/finanzas.service';
import { ComplementosService } from '../../core/services/complementos.service';
import { CartaFianza } from '../../core/models/complementos.model';
import { Project } from '../../core/models/project.model';
import { Quotation } from '../../core/models/quotation.model';
import { ClientRow } from '../../core/models/client.model';
import { DashboardFinanzas } from '../../core/models/finanzas.model';
import { ChipTone, serviceLine } from '../../core/ui/status';
import { clampPercent, relativeDate } from '../../core/ui/format';
import { daysUntil, describeDays, parseDeliveryDate, toDbDate } from '../../core/ui/dates';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { ModuleStatus, SYSTEM_MODULES, moduleProgress } from '../../shared/system-modules';

@Component({
  selector: 'app-dashboard',
  standalone: true,
  imports: [RouterLink, MatIconModule, StatusChipComponent],
  templateUrl: './dashboard.component.html'
})
export class DashboardComponent implements OnInit {
  private auth = inject(AuthService);
  private projectsService = inject(ProjectsService);
  private quotationsService = inject(QuotationsService);
  private clientsService = inject(ClientsService);
  private finanzasService = inject(FinanzasService);
  private complementosService = inject(ComplementosService);

  readonly nameOf = displayNameOf;
  readonly lineOf = serviceLine;
  readonly ago = relativeDate;
  readonly moduleProgress = moduleProgress;

  readonly moduleStatus: Record<ModuleStatus, { tone: ChipTone; label: string }> = {
    operativo: { tone: 'ok', label: 'Operativo' },
    parcial: { tone: 'warn', label: 'Parcial' },
    planificado: { tone: 'neutral', label: 'Planificado' }
  };

  readonly moduleIconClass: Record<ModuleStatus, string> = {
    operativo: 'bg-aicTealSoft text-aicTealDeep',
    parcial: 'bg-amber-50 text-amber-700',
    planificado: 'bg-slate-100 text-slate-500'
  };

  isLoading = signal(true);
  loadFailed = signal(false);
  /** Sube de 0 a 1 al terminar de cargar: anima las cifras y las barras una sola vez. */
  progressT = signal(0);

  private quotations = signal<Quotation[]>([]);
  private projects = signal<Project[]>([]);
  private clients = signal<ClientRow[]>([]);
  private finance = signal<DashboardFinanzas | null>(null);
  private partesPendientes = signal(0);
  private ordenesPendientes = signal(0);
  private requerimientosPendientes = signal(0);
  private stockBajo = signal(0);
  readonly garantiasPorVencer = signal<CartaFianza[]>([]);
  readonly canSeeGarantias = computed(() => this.auth.can('garantia.leer'));

  readonly primaryRole = computed(() => this.auth.roles()[0] ?? 'GER');
  readonly roleTitle = computed(() => {
    switch (this.primaryRole()) {
      case 'GER': return 'Vista gerencial';
      case 'ING': return 'Vista de ingeniería';
      case 'RES': return 'Vista de residente';
      case 'ADM': return 'Vista de administración';
      default: return 'Vista general';
    }
  });
  readonly roleSubtitle = computed(() => {
    switch (this.primaryRole()) {
      case 'GER': return 'Cartera, aprobaciones y resultado financiero de la operación.';
      case 'ING': return 'Proyectos, entregables y documentos técnicos por vencer.';
      case 'RES': return 'Obras, partes de campo y requerimientos pendientes.';
      case 'ADM': return 'Cobranzas, pagos, comprobantes y abastecimiento.';
      default: return 'Resumen general del sistema.';
    }
  });
  readonly roleMetrics = computed(() => {
    const fin = this.finance();
    switch (this.primaryRole()) {
      case 'GER':
        return [
          { label: 'Aprobaciones pendientes', value: String(fin?.aprobaciones_pendientes ?? 0), detail: 'Documentos esperando decisión', icon: 'approval', route: '/por-aprobar' },
          { label: 'CxC vencidas', value: this.money(fin?.cxc_vencidas ?? 0), detail: 'Cartera vencida por cobrar', icon: 'money_off', route: '/finanzas' },
          { label: 'Cobros del mes', value: this.money(fin?.cobros_mes ?? 0), detail: 'Recaudado en el periodo', icon: 'payments', route: '/finanzas' },
          { label: 'Obras atrasadas', value: String(fin?.obras_atrasadas ?? 0), detail: 'Ejecución con desvío', icon: 'construction', route: '/obras' }
        ];
      case 'ING':
        return [
          { label: 'Proyectos en curso', value: String(this.activeProjects().length), detail: `Avance medio ${this.round(this.avgProgress())}%`, icon: 'engineering', route: '/proyectos' },
          { label: 'Documentos por vencer', value: String(fin?.documentos_por_vencer ?? 0), detail: 'Equipos y documentos técnicos', icon: 'event_busy', route: '/maquinaria' },
          { label: 'Equipos disponibles', value: String(fin?.equipos_disponibles ?? 0), detail: 'Flota lista para asignar', icon: 'precision_manufacturing', route: '/maquinaria' },
          { label: 'Aprobaciones pendientes', value: String(fin?.aprobaciones_pendientes ?? 0), detail: 'Entregables y documentos', icon: 'approval', route: '/por-aprobar' }
        ];
      case 'RES':
        return [
          { label: 'Obras activas', value: String(this.activeProjects().filter(project => project.service_line === 'obra').length), detail: 'Obras civiles en ejecución', icon: 'construction', route: '/obras' },
          { label: 'Partes pendientes hoy', value: String(this.partesPendientes()), detail: 'Partes de campo sin aprobar', icon: 'assignment', route: '/obras' },
          { label: 'Requerimientos pendientes', value: String(this.requerimientosPendientes()), detail: 'Solicitudes de obra abiertas', icon: 'inventory_2', route: '/logistica' },
          { label: 'Stock bajo mínimo', value: String(this.stockBajo()), detail: 'Insumos por reponer', icon: 'warning', route: '/logistica' }
        ];
      default:
        return [
          { label: 'Comprobantes por emitir', value: String(fin?.comprobantes_por_emitir ?? 0), detail: 'Pendientes de envío electrónico', icon: 'receipt_long', route: '/finanzas' },
          { label: 'CxC vencidas', value: this.money(fin?.cxc_vencidas ?? 0), detail: 'Cartera vencida por cobrar', icon: 'money_off', route: '/finanzas' },
          { label: 'Pagos del mes', value: this.money(fin?.pagos_mes ?? 0), detail: 'Salida de caja del periodo', icon: 'account_balance', route: '/finanzas' },
          { label: 'OC pendientes', value: String(this.ordenesPendientes()), detail: 'Órdenes de compra abiertas', icon: 'shopping_cart', route: '/logistica' }
        ];
    }
  });

  readonly greeting = (() => {
    const h = new Date().getHours();
    return h < 12 ? 'Buenos días' : h < 19 ? 'Buenas tardes' : 'Buenas noches';
  })();

  readonly today = (() => {
    const t = new Date().toLocaleDateString('es-PE', { weekday: 'long', day: 'numeric', month: 'long' });
    return t.charAt(0).toUpperCase() + t.slice(1);
  })();

  firstName = computed(() => (this.auth.currentStaff()?.full_name ?? '').trim().split(/\s+/)[0] || 'equipo');

  /** Módulos que ya tienen pantalla y que el rol actual puede abrir. */
  readonly moduleShortcuts = computed(() =>
    SYSTEM_MODULES
      .filter(module => module.status !== 'planificado' && !!module.route)
      .filter(module => this.canOpenRoute(module.route))
      .map(module => ({ ...module, route: module.route ?? '/modulos' }))
      .slice(0, 6)
  );

  private canOpenRoute(route?: string): boolean {
    switch (route) {
      case '/cotizaciones': return this.auth.can('cotizacion.leer');
      case '/solicitudes': return this.auth.can('solicitud.leer');
      case '/proyectos': return this.auth.can('proyecto.leer');
      case '/clientes': return this.auth.can('cliente.leer');
      case '/contratos': return this.auth.can('contrato.leer');
      case '/finanzas': return this.auth.can('finanzas.leer');
      case '/reportes': return this.auth.can('reporte.leer');
      case '/configuracion': return this.auth.can('configuracion.leer');
      case '/por-aprobar': return this.auth.canAccessApprovals();
      default: return true;
    }
  }

  pending = computed(() => this.quotations().filter(q => q.status === 'en_revision'));
  activeProjects = computed(() => this.projects().filter(p => p.status === 'En progreso'));
  topProjects = computed(() => this.activeProjects().slice(0, 5));

  clientCount = computed(() => this.clients().length);
  empresas = computed(() => this.clients().filter(c => c.client_type === 'empresa').length);
  naturales = computed(() => this.clients().filter(c => c.client_type === 'natural').length);

  highPriorityClients = computed(() => this.clients().filter(c => c.intelligence.priority === 'alta').length);
  atRiskClients = computed(() => this.clients().filter(c => c.intelligence.risk >= 65).length);
  openQuoteTotal = computed(() => this.clients().reduce((sum, c) => sum + c.openQuoteCount, 0));
  avgClientScore = computed(() => {
    const rows = this.clients();
    return rows.length ? Math.round(rows.reduce((sum, c) => sum + c.intelligence.score, 0) / rows.length) : 0;
  });
  mlHeadline = computed(() => {
    if (this.clientCount() === 0) return 'Activa el modelo con tu primer cliente';
    if (this.highPriorityClients() > 0) {
      return `${this.highPriorityClients()} ${this.highPriorityClients() === 1 ? 'cuenta requiere' : 'cuentas requieren'} atención prioritaria`;
    }
    if (this.openQuoteTotal() > 0) return `${this.openQuoteTotal()} cotizaciones abiertas para mover la cartera`;
    return 'Cartera estable, sin alertas críticas';
  });
  mlDetail = computed(() =>
    this.clientCount() === 0
      ? 'El scoring combina conversión, pipeline, valor contratado, actividad y calidad de ficha.'
      : `Machine Learning local · propensión promedio ${this.avgClientScore()}% · ${this.openQuoteTotal()} cotizaciones abiertas.`
  );

  avgProgress = computed(() => {
    const list = this.activeProjects();
    if (list.length === 0) return 0;
    return Math.round(list.reduce((s, p) => s + clampPercent(p.progress), 0) / list.length);
  });

  /** Entregas con fecha válida, ordenadas por cercanía. Las que dicen "Por definir" se omiten. */
  upcoming = computed(() =>
    this.activeProjects()
      .map(project => {
        const date = parseDeliveryDate(project.delivery_date);
        return date ? { project, date, days: daysUntil(date) } : null;
      })
      .filter((x): x is { project: Project; date: Date; days: number } => x !== null)
      .sort((a, b) => a.days - b.days)
      .slice(0, 5)
  );
  nextDelivery = computed(() => this.upcoming()[0] ?? null);

  lines = computed(() => {
    const list = this.activeProjects();
    const obra = list.filter(p => p.service_line === 'obra').length;
    const bim = list.length - obra;
    const total = list.length || 1;
    return { bim, obra, bimPct: (bim / total) * 100, obraPct: (obra / total) * 100 };
  });

  readonly lineRing = computed(() => {
    if (this.activeProjects().length === 0) return 'conic-gradient(#E9EEF5 0 100%)';
    const bim = this.lines().bimPct * this.progressT();
    return `conic-gradient(#0B2A54 ${bim}%, #1B9DA9 0)`;
  });

  private clientNames = computed(() => new Map(this.clients().map(c => [c.id as string, c.displayName])));

  clientName(id?: string | null): string {
    return (id && this.clientNames().get(id)) || 'Cliente sin ficha';
  }

  pct(p: Project): number {
    return clampPercent(p.progress);
  }

  round(value: number): number {
    return Math.round(value);
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 2
    }).format(Number(value) || 0);
  }

  /** Cifra animada: va de 0 a su valor real. */
  shown(value: number): number {
    return Math.round(value * this.progressT());
  }

  dueLabel(days: number): string {
    return describeDays(days);
  }

  dueTone(days: number): 'bad' | 'warn' | 'neutral' {
    return days < 0 ? 'bad' : days <= 7 ? 'warn' : 'neutral';
  }

  dbDate(d: Date): string {
    return toDbDate(d);
  }

  async ngOnInit(): Promise<void> {
    const [quotations, projects, clients] = await Promise.allSettled([
      this.quotationsService.list(),
      this.projectsService.getAll(),
      this.clientsService.list()
    ]);
    if (quotations.status === 'fulfilled') this.quotations.set(quotations.value);
    if (projects.status === 'fulfilled') this.projects.set(projects.value);
    if (clients.status === 'fulfilled') this.clients.set(clients.value);
    this.loadFailed.set([quotations, projects, clients].some(r => r.status === 'rejected'));

    const [finance, partes, ordenes, requerimientos, stock, garantias] = await Promise.allSettled([
      this.finanzasService.getDashboardFinanzas(),
      this.finanzasService.listPartesPendientesHoy(),
      this.finanzasService.listOrdenesCompraPendientes(),
      this.finanzasService.listRequerimientosPendientes(),
      this.finanzasService.listStockBajoMinimo(),
      this.complementosService.listGarantiasPorVencer()
    ]);
    if (finance.status === 'fulfilled') this.finance.set(finance.value);
    if (partes.status === 'fulfilled') this.partesPendientes.set(partes.value);
    if (ordenes.status === 'fulfilled') this.ordenesPendientes.set(ordenes.value);
    if (requerimientos.status === 'fulfilled') this.requerimientosPendientes.set(requerimientos.value);
    if (stock.status === 'fulfilled') this.stockBajo.set(stock.value);
    if (garantias.status === 'fulfilled') this.garantiasPorVencer.set(garantias.value);

    this.isLoading.set(false);
    this.animateIn();
  }

  private animateIn(): void {
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      this.progressT.set(1);
      return;
    }
    const start = performance.now() + 120;
    const duration = 750;
    const step = (now: number) => {
      const t = Math.min(Math.max((now - start) / duration, 0), 1);
      this.progressT.set(1 - Math.pow(1 - t, 3));
      if (t < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }
}
