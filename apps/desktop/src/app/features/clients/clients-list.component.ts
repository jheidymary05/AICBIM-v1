import { Component, HostListener, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ClientsService } from '../../core/services/clients.service';
import { Client, ClientRow, ClientType } from '../../core/models/client.model';
import { isValidEmail, isValidRuc, onlyDigits } from '../../core/validators/peru-documents';
import { initialsOf, relativeDate } from '../../core/ui/format';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { ClientPriority, ClientSegment, PRIORITY_LABEL, SEGMENT_LABEL } from '../../core/ml/client-intelligence';

type TypeFilter = 'todos' | ClientType;
type SortMode = 'ml' | 'nombre' | 'reciente' | 'valor';

interface ClientForm {
  client_type: ClientType;
  company_name: string;
  full_name: string;
  document_number: string;
  phone: string;
  email: string;
}

const EMPTY_FORM: ClientForm = {
  client_type: 'empresa',
  company_name: '',
  full_name: '',
  document_number: '',
  phone: '',
  email: ''
};

@Component({
  selector: 'app-clients-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule],
  templateUrl: './clients-list.component.html'
})
export class ClientsListComponent implements OnInit {
  private clientsService = inject(ClientsService);
  private snack = inject(MatSnackBar);
  private route = inject(ActivatedRoute);
  private router = inject(Router);
  private auth = inject(AuthService);
  private connectivity = inject(ConnectivityService);
  private readonly pen = new Intl.NumberFormat('es-PE', {
    style: 'currency',
    currency: 'PEN',
    maximumFractionDigits: 0
  });

  readonly initials = initialsOf;
  readonly canCreate = computed(() => this.auth.can('cliente.crear'));
  readonly canEdit = computed(() => this.auth.can('cliente.editar'));
  readonly canQuote = computed(() => this.auth.can('cotizacion.crear'));
  readonly canSeeContracts = computed(() => this.auth.can('contrato.leer'));

  isLoading = signal(true);
  clients = signal<ClientRow[]>([]);
  search = signal('');
  typeFilter = signal<TypeFilter>('todos');
  onlyApp = signal(false);
  attentionOnly = signal(false);
  sortMode = signal<SortMode>('ml');
  expandedId = signal<string | null>(null);

  showForm = signal(false);
  editingId = signal<string | null>(null);
  isSaving = signal(false);
  formError = signal<string | null>(null);
  form: ClientForm = { ...EMPTY_FORM };

  readonly typeFilters: { key: TypeFilter; label: string }[] = [
    { key: 'todos', label: 'Todos' },
    { key: 'empresa', label: 'Empresas' },
    { key: 'natural', label: 'Personas' }
  ];

  readonly sortOptions: { key: SortMode; label: string }[] = [
    { key: 'ml', label: 'Prioridad ML' },
    { key: 'reciente', label: 'Actividad reciente' },
    { key: 'valor', label: 'Mayor valor' },
    { key: 'nombre', label: 'Nombre' }
  ];

  total = computed(() => this.clients().length);
  empresas = computed(() => this.clients().filter(c => c.client_type === 'empresa').length);
  naturales = computed(() => this.clients().filter(c => c.client_type === 'natural').length);
  withApp = computed(() => this.clients().filter(c => c.hasAccount).length);
  withoutRuc = computed(() =>
    this.clients().filter(c => c.client_type === 'empresa' && !c.document_number).length
  );
  highPriority = computed(() => this.clients().filter(c => c.intelligence.priority === 'alta').length);
  atRisk = computed(() => this.clients().filter(c => c.intelligence.risk >= 65).length);
  openQuotes = computed(() => this.clients().reduce((sum, c) => sum + c.openQuoteCount, 0));
  contractValue = computed(() => this.clients().reduce((sum, c) => sum + c.contractValue, 0));
  avgScore = computed(() => {
    const rows = this.clients();
    return rows.length ? Math.round(rows.reduce((sum, c) => sum + c.intelligence.score, 0) / rows.length) : 0;
  });

  readonly portfolioRing = computed(() => `conic-gradient(#1B9DA9 ${this.avgScore()}%, #E9EEF5 0)`);

  readonly segmentDistribution = computed(() => {
    const total = this.total() || 1;
    const rows: { key: ClientSegment; color: string }[] = [
      { key: 'clave', color: 'bg-aicTeal' },
      { key: 'oportunidad', color: 'bg-emerald-500' },
      { key: 'crecimiento', color: 'bg-aicNavy' },
      { key: 'activar', color: 'bg-slate-300' },
      { key: 'riesgo', color: 'bg-amber-400' }
    ];
    return rows.map(row => {
      const count = this.clients().filter(c => c.intelligence.segment === row.key).length;
      return { ...row, label: SEGMENT_LABEL[row.key], count, pct: (count / total) * 100 };
    });
  });

  readonly topAccounts = computed(() => {
    const rank: Record<ClientPriority, number> = { alta: 3, media: 2, baja: 1 };
    return [...this.clients()]
      .sort((a, b) => rank[b.intelligence.priority] - rank[a.intelligence.priority]
        || b.intelligence.score - a.intelligence.score)
      .slice(0, 3);
  });

  readonly selectedClient = computed(() => {
    const id = this.expandedId();
    return id ? this.clients().find(c => c.id === id) ?? null : null;
  });

  readonly mlHeadline = computed(() => {
    if (this.total() === 0) return 'Sin cartera todavía';
    if (this.highPriority() > 0) {
      return `${this.highPriority()} ${this.highPriority() === 1 ? 'cuenta requiere' : 'cuentas requieren'} atención prioritaria`;
    }
    if (this.openQuotes() > 0) return `${this.openQuotes()} cotizaciones abiertas para mover la cartera`;
    return 'Cartera estable, sin alertas críticas';
  });

  readonly mlDetail = computed(() => {
    if (this.total() === 0) return 'Registra tu primer cliente para activar el modelo de priorización.';
    return `El modelo combina conversión, pipeline, valor contratado, actividad y calidad de ficha. Propensión promedio: ${this.avgScore()}%.`;
  });

  visible = computed(() => {
    const q = this.search().trim().toLowerCase();
    const type = this.typeFilter();
    const filtered = this.clients().filter(c => {
      if (type !== 'todos' && c.client_type !== type) return false;
      if (this.onlyApp() && !c.hasAccount) return false;
      if (this.attentionOnly() && c.intelligence.priority !== 'alta') return false;
      if (!q) return true;
      return [c.displayName, c.full_name, c.company_name, c.document_number, c.email, c.phone]
        .some(v => (v ?? '').toLowerCase().includes(q));
    });

    const rank: Record<ClientPriority, number> = { alta: 3, media: 2, baja: 1 };
    return [...filtered].sort((a, b) => {
      switch (this.sortMode()) {
        case 'nombre':
          return a.displayName.localeCompare(b.displayName, 'es');
        case 'reciente':
          return (b.lastActivityAt ?? '').localeCompare(a.lastActivityAt ?? '');
        case 'valor':
          return b.contractValue - a.contractValue;
        default:
          return rank[b.intelligence.priority] - rank[a.intelligence.priority]
            || b.intelligence.score - a.intelligence.score;
      }
    });
  });

  async ngOnInit(): Promise<void> {
    if (this.route.snapshot.queryParamMap.get('nuevo') && this.canCreate()) this.openNew();
    await this.reload();
  }

  @HostListener('document:keydown.escape')
  onEscape(): void {
    if (this.showForm()) this.closeForm();
    else if (this.selectedClient()) this.closeDetail();
  }

  async reload(): Promise<void> {
    this.isLoading.set(true);
    try {
      this.clients.set(await this.clientsService.list());
    } catch {
      this.snack.open('No se pudo cargar la lista de clientes.', 'Cerrar', { duration: 4000 });
    } finally {
      this.isLoading.set(false);
    }
  }

  openNew(): void {
    if (!this.canCreate()) return;
    this.editingId.set(null);
    this.form = { ...EMPTY_FORM };
    this.formError.set(null);
    this.showForm.set(true);
    this.expandedId.set(null);
  }

  openEdit(c: ClientRow): void {
    if (!this.canEdit()) return;
    this.editingId.set(c.id ?? null);
    this.form = {
      client_type: c.client_type,
      company_name: c.company_name ?? '',
      full_name: c.full_name ?? '',
      document_number: c.document_number ?? '',
      phone: c.phone ?? '',
      email: c.email ?? ''
    };
    this.formError.set(null);
    this.showForm.set(true);
    this.expandedId.set(null);
  }

  closeForm(): void {
    this.showForm.set(false);
    this.formError.set(null);
  }

  openDetail(client: ClientRow): void {
    if (!client.id) return;
    this.expandedId.set(client.id);
  }

  closeDetail(): void {
    this.expandedId.set(null);
  }

  toggle(client: ClientRow): void {
    if (!client.id) return;
    if (this.expandedId() === client.id) this.closeDetail();
    else this.openDetail(client);
  }

  showAll(): void {
    this.typeFilter.set('todos');
    this.onlyApp.set(false);
    this.attentionOnly.set(false);
  }

  showType(type: ClientType): void {
    this.typeFilter.set(type);
    this.onlyApp.set(false);
    this.attentionOnly.set(false);
  }

  toggleApp(): void {
    this.onlyApp.update(value => !value);
    if (this.onlyApp()) {
      this.typeFilter.set('todos');
      this.attentionOnly.set(false);
    }
  }

  toggleAttention(): void {
    this.attentionOnly.update(value => !value);
    if (this.attentionOnly()) {
      this.onlyApp.set(false);
      this.typeFilter.set('todos');
    }
  }

  clearFilters(): void {
    this.search.set('');
    this.typeFilter.set('todos');
    this.onlyApp.set(false);
    this.attentionOnly.set(false);
    this.sortMode.set('ml');
  }

  dateOf(iso?: string | null): string {
    if (!iso) return '—';
    return new Date(iso).toLocaleDateString('es-PE', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  moneyOf(value: number): string {
    return this.pen.format(value);
  }

  typeLabel(client: ClientRow): string {
    return client.client_type === 'empresa' ? 'Empresa o entidad' : 'Persona natural';
  }

  contactOf(client: ClientRow): string {
    return client.email || client.phone || 'Sin correo ni teléfono';
  }

  lastActivityOf(client: ClientRow): string {
    return client.lastActivityAt ? relativeDate(client.lastActivityAt) : 'Sin actividad';
  }

  segmentLabel(segment: ClientSegment): string {
    return SEGMENT_LABEL[segment];
  }

  priorityLabel(priority: ClientPriority): string {
    return PRIORITY_LABEL[priority];
  }

  segmentTone(segment: ClientSegment): string {
    switch (segment) {
      case 'clave': return 'chip-teal';
      case 'oportunidad': return 'chip-ok';
      case 'crecimiento': return 'chip-navy';
      case 'riesgo': return 'chip-warn';
      default: return 'chip-neutral';
    }
  }

  priorityTone(priority: ClientPriority): string {
    if (priority === 'alta') return 'chip-warn';
    if (priority === 'media') return 'chip-teal';
    return 'chip-neutral';
  }

  segmentHeader(client: ClientRow): string {
    switch (client.intelligence.segment) {
      case 'clave': return 'bg-aicTealSoft/60';
      case 'oportunidad': return 'bg-emerald-50/70';
      case 'crecimiento': return 'bg-aicNavySoft/70';
      case 'riesgo': return 'bg-amber-50/70';
      default: return 'bg-slate-50';
    }
  }

  scoreRing(client: ClientRow): string {
    const color = client.intelligence.segment === 'riesgo'
      ? '#D97706'
      : client.intelligence.priority === 'alta'
        ? '#0F7480'
        : '#1B9DA9';
    return `conic-gradient(${color} ${client.intelligence.score}%, #E9EEF5 0)`;
  }

  riskLabel(value: number): string {
    return value >= 65 ? 'Alto' : value >= 40 ? 'Medio' : 'Bajo';
  }

  riskTone(value: number): string {
    return value >= 65 ? 'text-red-600' : value >= 40 ? 'text-amber-600' : 'text-emerald-600';
  }

  factorTone(impact: 'up' | 'down' | 'neutral'): string {
    if (impact === 'up') return 'text-emerald-600';
    if (impact === 'down') return 'text-amber-600';
    return 'text-slate-500';
  }

  newQuotation(client: ClientRow): void {
    if (!client.id) return;
    this.router.navigate(['/cotizaciones'], { queryParams: { cliente: client.id } });
  }

  viewContracts(client: ClientRow): void {
    if (!client.id) return;
    this.router.navigate(['/contratos'], { queryParams: { cliente: client.id } });
  }

  setType(type: ClientType): void {
    this.form.client_type = type;
    this.formError.set(null);
  }

  onDocumentInput(value: string): void {
    this.form.document_number = onlyDigits(value, 11);
  }

  /** Devuelve el mensaje del primer problema, o null si todo está bien. */
  private validate(): string | null {
    const f = this.form;
    if (f.client_type === 'empresa') {
      if (f.company_name.trim().length < 3) return 'Escribe la razón social de la empresa o entidad.';
      if (!isValidRuc(f.document_number)) return 'El RUC debe tener 11 dígitos y ser válido.';
    } else if (f.full_name.trim().length < 3) {
      return 'Escribe el nombre completo de la persona.';
    }
    if (f.email.trim() && !isValidEmail(f.email.trim())) return 'El correo no tiene un formato válido.';
    if (f.phone.trim() && !/^\+?[0-9 ]{7,15}$/.test(f.phone.trim())) return 'El teléfono solo puede tener números, espacios y un + inicial.';
    return null;
  }

  async save(): Promise<void> {
    if (this.editingId() ? !this.canEdit() : !this.canCreate()) return;
    const problem = this.validate();
    if (problem) {
      this.formError.set(problem);
      return;
    }
    const f = this.form;
    const isEmpresa = f.client_type === 'empresa';
    const payload: Client = {
      client_type: f.client_type,
      // Empresa: full_name es la persona de contacto (si no hay, se usa la razón social).
      full_name: isEmpresa ? (f.full_name.trim() || f.company_name.trim()) : f.full_name.trim(),
      company_name: isEmpresa ? f.company_name.trim() : null,
      document_type: isEmpresa ? 'RUC' : null,
      document_number: isEmpresa ? f.document_number : null,
      phone: f.phone.trim() || null,
      email: f.email.trim().toLowerCase() || null
    };

    this.isSaving.set(true);
    const id = this.editingId();
    const error = id
      ? await this.clientsService.update(id, payload)
      : await this.clientsService.create(payload);
    this.isSaving.set(false);

    if (error) {
      this.formError.set(error);
      return;
    }
    if (this.connectivity.online()) {
      this.snack.open(id ? 'Cliente actualizado.' : 'Cliente registrado.', 'Cerrar', { duration: 3000 });
    } else {
      this.snack.open('Guardado en este equipo. Se sincronizará al volver la conexión.', 'Cerrar', { duration: 4500 });
    }
    this.closeForm();
    await this.reload();
  }
}
