import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ProjectsService } from '../../core/services/projects.service';
import { ClientsService } from '../../core/services/clients.service';
import { Project } from '../../core/models/project.model';
import { ClientRow } from '../../core/models/client.model';
import { projectStatus, serviceLine } from '../../core/ui/status';
import { clampPercent, errorText } from '../../core/ui/format';
import { daysUntil, describeDays, parseDeliveryDate, toDbDate } from '../../core/ui/dates';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { ActivatedRoute, Router } from '@angular/router';

type StatusFilter = 'todos' | 'curso' | 'completados' | 'otros';
type LineFilter = 'todas' | 'consultoria' | 'obra';

@Component({
  selector: 'app-projects-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './projects-list.component.html'
})
export class ProjectsListComponent implements OnInit {
  private projectsService = inject(ProjectsService);
  private clientsService = inject(ClientsService);
  private route = inject(ActivatedRoute);
  private router = inject(Router);
  private snack = inject(MatSnackBar);

  readonly statusOf = projectStatus;
  readonly lineOf = serviceLine;

  readonly statCards: {
    key: StatusFilter;
    label: string;
    hint: string;
    icon: string;
    iconClass: string;
    activeBorder: string;
    activeBg: string;
  }[] = [
    { key: 'todos', label: 'Todos', hint: 'Cartera completa', icon: 'grid_view', iconClass: 'bg-aicNavySoft text-aicNavy', activeBorder: '#CBD5E1', activeBg: '#F8FAFC' },
    { key: 'curso', label: 'En curso', hint: 'Trabajo activo', icon: 'engineering', iconClass: 'bg-aicTealSoft text-aicTealDeep', activeBorder: '#99F6E4', activeBg: '#F0FDFA' },
    { key: 'completados', label: 'Completados', hint: 'Cerrados o aprobados', icon: 'task_alt', iconClass: 'bg-emerald-50 text-emerald-700', activeBorder: '#A7F3D0', activeBg: '#ECFDF5' },
    { key: 'otros', label: 'Otros', hint: 'Revisión o pausa', icon: 'more_horiz', iconClass: 'bg-amber-50 text-amber-700', activeBorder: '#FDE68A', activeBg: '#FFFBEB' }
  ];

  isLoading = signal(true);
  projects = signal<Project[]>([]);
  clients = signal<ClientRow[]>([]);
  search = signal('');
  filter = signal<StatusFilter>('todos');
  lineFilter = signal<LineFilter>('todas');

  private clientNames = computed(() => new Map(this.clients().map(c => [c.id as string, c.displayName])));

  private bucket(p: Project): StatusFilter {
    if (p.status === 'En progreso') return 'curso';
    if (p.status === 'Completado' || p.status === 'Aprobado') return 'completados';
    return 'otros';
  }

  counts = computed(() => {
    const all = this.projects();
    return {
      todos: all.length,
      curso: all.filter(p => this.bucket(p) === 'curso').length,
      completados: all.filter(p => this.bucket(p) === 'completados').length,
      otros: all.filter(p => this.bucket(p) === 'otros').length
    } as Record<StatusFilter, number>;
  });

  avgProgress = computed(() => {
    const all = this.projects();
    if (all.length === 0) return 0;
    return Math.round(all.reduce((sum, p) => sum + clampPercent(p.progress), 0) / all.length);
  });

  visible = computed(() => {
    const q = this.search().trim().toLowerCase();
    const f = this.filter();
    const line = this.lineFilter();
    return this.projects().filter(p => {
      if (f !== 'todos' && this.bucket(p) !== f) return false;
      if (line !== 'todas' && p.service_line !== line) return false;
      if (!q) return true;
      return [p.title, p.project_code, this.clientName(p.client_id), this.contractNumberOf(p), p.coordinator_name]
        .some(v => (v ?? '').toLowerCase().includes(q));
    });
  });

  hasFilters = computed(() => this.filter() !== 'todos' || this.lineFilter() !== 'todas' || !!this.search().trim());

  async ngOnInit(): Promise<void> {
    const line = this.route.snapshot.queryParamMap.get('linea');
    if (line === 'consultoria' || line === 'obra') this.lineFilter.set(line);

    const [projects, clients] = await Promise.allSettled([this.projectsService.getAll(), this.clientsService.list()]);
    if (projects.status === 'fulfilled') this.projects.set(projects.value);
    else this.snack.open(errorText(projects.reason, 'No se pudieron cargar los proyectos.'), 'Cerrar', { duration: 4000 });
    if (clients.status === 'fulfilled') this.clients.set(clients.value);
    this.applyQueryParams();
    this.isLoading.set(false);
  }

  private applyQueryParams(): void {
    const params = this.route.snapshot.queryParamMap;
    const cliente = params.get('cliente');
    if (cliente) {
      this.search.set(this.clients().find(c => c.id === cliente)?.displayName ?? cliente);
    }
    const contrato = params.get('contrato');
    if (contrato) {
      const project = this.projects().find(p => p.contract_id === contrato || p.contract?.id === contrato);
      this.search.set(project ? this.contractNumberOf(project) ?? contrato : contrato);
    }
    const estado = params.get('estado');
    if (estado === 'todos' || estado === 'curso' || estado === 'completados' || estado === 'otros') {
      this.filter.set(estado);
    }
    const q = params.get('q');
    if (q) this.search.set(q);
  }

  clientName(id?: string | null): string {
    return (id && this.clientNames().get(id)) || 'Cliente sin ficha';
  }

  contractNumberOf(p: Project): string | null {
    return p.contract?.contract_number || p.contract_number || null;
  }

  pct(p: Project): number {
    return clampPercent(p.progress);
  }

  deliveryText(p: Project): string {
    const d = parseDeliveryDate(p.delivery_date);
    return d ? toDbDate(d) : 'Por definir';
  }

  deliveryInfo(p: Project): { label: string; className: string } | null {
    const d = parseDeliveryDate(p.delivery_date);
    if (!d) return null;
    const days = daysUntil(d);
    return {
      label: describeDays(days),
      className: days < 0 ? 'text-red-600' : days <= 7 ? 'text-amber-700' : 'text-slate-500'
    };
  }

  ringStyle(p: Project): string {
    const color = p.service_line === 'obra' ? '#1B9DA9' : '#0B2A54';
    return `conic-gradient(${color} ${this.pct(p)}%, #E9EEF5 0)`;
  }

  clearFilters(): void {
    this.filter.set('todos');
    this.lineFilter.set('todas');
    this.search.set('');
  }

  openDetail(p: Project): void {
    if (p.id === undefined) return;
    if (p.service_line === 'obra') {
      this.router.navigate(['/obras', p.id]);
    } else {
      this.router.navigate(['/proyectos', p.id]);
    }
  }

  openContract(p: Project, event: Event): void {
    event.stopPropagation();
    const id = p.contract_id || p.contract?.id;
    if (id) this.router.navigate(['/contratos'], { queryParams: { contrato: id } });
  }
}
