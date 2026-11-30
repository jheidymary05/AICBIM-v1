import { Component, HostListener, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { AuthService } from '../../core/services/auth.service';
import { ServiciosService } from '../../core/services/servicios.service';
import {
  DetraccionRef,
  LineaNegocioServicio,
  ServicioCatalogoDraft,
  ServicioCatalogoRow,
  UnidadServicio
} from '../../core/models/complementos.model';
import { errorText } from '../../core/ui/format';
import { serviceLine } from '../../core/ui/status';
import { StatusChipComponent } from '../../shared/status-chip.component';

type EstadoFilter = 'todos' | 'activos' | 'inactivos';
type SortKey = 'codigo' | 'nombre' | 'linea_negocio' | 'unidad' | 'precio_referencial' | 'activo';
type SortDir = 'asc' | 'desc';

const LINEAS: { value: LineaNegocioServicio; label: string }[] = [
  { value: 'BIM', label: 'Consultoría BIM' },
  { value: 'OBRA', label: 'Obra civil' },
  { value: 'ALQUILER', label: 'Alquiler de maquinaria' }
];

const UNIDADES: { value: UnidadServicio; label: string }[] = [
  { value: 'glb', label: 'Global (glb)' },
  { value: 'm2', label: 'Metro cuadrado (m2)' },
  { value: 'hora', label: 'Hora' },
  { value: 'dia', label: 'Día' },
  { value: 'mes', label: 'Mes' },
  { value: 'entregable', label: 'Entregable' }
];

const ESTADOS: { value: EstadoFilter; label: string }[] = [
  { value: 'todos', label: 'Todos' },
  { value: 'activos', label: 'Activos' },
  { value: 'inactivos', label: 'Inactivos' }
];

const PAGE_SIZE = 12;

function normalize(value: unknown): string {
  return (value ?? '').toString().normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
}

function emptyForm(): ServicioCatalogoDraft {
  return {
    codigo: '',
    nombre: '',
    linea_negocio: 'BIM',
    unidad: 'entregable',
    precio_referencial: 0,
    tipo_detraccion_id: null,
    descripcion_para_cotizacion: '',
    activo: true
  };
}

@Component({
  selector: 'app-servicios-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './servicios-list.component.html',
  styleUrl: './servicios-list.component.scss'
})
export class ServiciosListComponent implements OnInit {
  private readonly service = inject(ServiciosService);
  private readonly auth = inject(AuthService);
  private readonly snack = inject(MatSnackBar);

  readonly lineas = LINEAS;
  readonly unidades = UNIDADES;
  readonly estados = ESTADOS;
  readonly lineOf = serviceLine;
  readonly pageSize = PAGE_SIZE;
  readonly loading = signal(true);
  readonly error = signal<string | null>(null);
  readonly saving = signal(false);
  readonly rows = signal<ServicioCatalogoRow[]>([]);
  readonly detracciones = signal<DetraccionRef[]>([]);
  readonly search = signal('');
  readonly linea = signal<LineaNegocioServicio | 'todas'>('todas');
  readonly estado = signal<EstadoFilter>('todos');
  readonly sort = signal<{ key: SortKey; dir: SortDir }>({ key: 'codigo', dir: 'asc' });
  readonly page = signal(0);
  readonly showForm = signal(false);
  readonly editingId = signal<string | null>(null);
  form: ServicioCatalogoDraft = emptyForm();

  readonly canManage = computed(() => this.auth.can('servicio.crear') || this.auth.can('servicio.editar'));
  readonly canSetPrices = computed(() => this.auth.roles().includes('GER'));
  private originalPrice = 0;

  readonly counts = computed(() => {
    const rows = this.rows();
    return {
      todos: rows.length,
      activos: rows.filter(row => row.activo).length,
      inactivos: rows.filter(row => !row.activo).length
    };
  });

  readonly averagePrice = computed(() => {
    const rows = this.rows().filter(row => row.activo);
    if (!rows.length) return 0;
    return rows.reduce((sum, row) => sum + (Number(row.precio_referencial) || 0), 0) / rows.length;
  });

  readonly filtered = computed(() => {
    const term = normalize(this.search().trim());
    return this.rows().filter(row => {
      if (this.estado() === 'activos' && !row.activo) return false;
      if (this.estado() === 'inactivos' && row.activo) return false;
      if (this.linea() !== 'todas' && this.normalizeLine(row.linea_negocio) !== this.linea()) return false;
      if (!term) return true;
      return [
        row.codigo,
        row.nombre,
        row.descripcion_para_cotizacion,
        row.detraccion?.codigo,
        row.detraccion?.descripcion,
        this.lineLabel(row.linea_negocio),
        this.unitLabel(row.unidad),
        row.activo ? 'activo' : 'inactivo'
      ].some(value => normalize(value).includes(term));
    });
  });

  readonly sorted = computed(() => {
    const { key, dir } = this.sort();
    const factor = dir === 'asc' ? 1 : -1;
    return [...this.filtered()].sort((a, b) => {
      const left = key === 'activo' ? (a.activo ? 1 : 0) : Number(a[key]);
      const right = key === 'activo' ? (b.activo ? 1 : 0) : Number(b[key]);
      if (key === 'precio_referencial' || key === 'activo') return (left - right) * factor;
      return normalize(this.normalizeLine(a[key] as string)).localeCompare(
        normalize(this.normalizeLine(b[key] as string)), 'es'
      ) * factor;
    });
  });

  readonly pageCount = computed(() => Math.max(1, Math.ceil(this.sorted().length / this.pageSize)));
  readonly paged = computed(() =>
    this.sorted().slice(this.page() * this.pageSize, (this.page() + 1) * this.pageSize)
  );

  @HostListener('document:keydown.escape')
  onEscape(): void {
    if (this.showForm()) this.closeForm();
  }

  async ngOnInit(): Promise<void> {
    await this.reload();
  }

  async reload(): Promise<void> {
    this.loading.set(true);
    this.error.set(null);
    const [rows, detracciones] = await Promise.allSettled([
      this.service.list(true),
      this.service.listDetracciones()
    ]);
    if (rows.status === 'fulfilled') this.rows.set(rows.value);
    else this.error.set(errorText(rows.reason, 'No se pudo cargar el catálogo.'));
    if (detracciones.status === 'fulfilled') this.detracciones.set(detracciones.value);
    else this.error.set(errorText(detracciones.reason, 'No se pudieron cargar las detracciones.'));
    this.loading.set(false);
  }

  private resetPage(): void {
    this.page.set(0);
  }

  setLinea(value: LineaNegocioServicio | 'todas'): void {
    this.linea.set(value);
    this.resetPage();
  }

  setEstado(value: EstadoFilter): void {
    this.estado.set(value);
    this.resetPage();
  }

  setSort(key: SortKey): void {
    const current = this.sort();
    this.sort.set({ key, dir: current.key === key && current.dir === 'asc' ? 'desc' : 'asc' });
    this.resetPage();
  }

  sortIcon(key: SortKey): string {
    const current = this.sort();
    if (current.key !== key) return 'unfold_more';
    return current.dir === 'asc' ? 'expand_less' : 'expand_more';
  }

  clearFilters(): void {
    this.search.set('');
    this.linea.set('todas');
    this.estado.set('todos');
    this.resetPage();
  }

  nextPage(): void {
    if (this.page() + 1 < this.pageCount()) this.page.update(value => value + 1);
  }

  prevPage(): void {
    if (this.page() > 0) this.page.update(value => value - 1);
  }

  openCreate(): void {
    this.editingId.set(null);
    this.originalPrice = 0;
    this.form = emptyForm();
    this.showForm.set(true);
  }

  openEdit(row: ServicioCatalogoRow): void {
    this.editingId.set(row.id);
    this.originalPrice = Number(row.precio_referencial) || 0;
    this.form = {
      codigo: row.codigo,
      nombre: row.nombre,
      linea_negocio: this.normalizeLine(row.linea_negocio),
      unidad: row.unidad,
      precio_referencial: Number(row.precio_referencial) || 0,
      tipo_detraccion_id: row.tipo_detraccion_id,
      descripcion_para_cotizacion: row.descripcion_para_cotizacion ?? '',
      activo: row.activo
    };
    this.showForm.set(true);
  }

  closeForm(): void {
    this.showForm.set(false);
    this.editingId.set(null);
  }

  async save(): Promise<void> {
    if (!this.canSetPrices() && (Number(this.form.precio_referencial) || 0) !== this.originalPrice) {
      this.snack.open('Solo Gerencia puede fijar precios.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (!this.form.codigo.trim() || !this.form.nombre.trim()) {
      this.snack.open('Código y nombre son obligatorios.', 'Cerrar', { duration: 4000 });
      return;
    }
    if ((Number(this.form.precio_referencial) || 0) <= 0) {
      this.snack.open('El precio referencial debe ser mayor que cero.', 'Cerrar', { duration: 4000 });
      return;
    }
    this.saving.set(true);
    try {
      if (this.editingId()) await this.service.update(this.editingId()!, this.form);
      else await this.service.create(this.form);
      await this.reload();
      this.closeForm();
      this.snack.open('Servicio guardado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo guardar el servicio.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.saving.set(false);
    }
  }

  async deactivate(row: ServicioCatalogoRow): Promise<void> {
    if (!window.confirm(`¿Desactivar el servicio ${row.codigo}? Las cotizaciones existentes conservan su precio.`)) return;
    try {
      await this.service.setActive(row, false);
      await this.reload();
      this.snack.open('Servicio desactivado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo desactivar el servicio.'), 'Cerrar', { duration: 5000 });
    }
  }

  async reactivate(row: ServicioCatalogoRow): Promise<void> {
    try {
      await this.service.setActive(row, true);
      await this.reload();
      this.snack.open('Servicio reactivado.', 'Cerrar', { duration: 3000 });
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo reactivar el servicio.'), 'Cerrar', { duration: 5000 });
    }
  }

  private normalizeLine(value: string): LineaNegocioServicio {
    return value === 'MAQUINARIA' ? 'ALQUILER' : value as LineaNegocioServicio;
  }

  lineLabel(value: string): string {
    return serviceLine(this.normalizeLine(value)).label;
  }

  unitLabel(value: string): string {
    return UNIDADES.find(row => row.value === value)?.label ?? value;
  }

  detraccionLabel(row: ServicioCatalogoRow): string {
    if (!row.detraccion) return 'Sin detracción';
    const pct = (Number(row.detraccion.porcentaje) || 0) * 100;
    return `${row.detraccion.codigo} · ${pct.toLocaleString('es-PE', { maximumFractionDigits: 2 })}%`;
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 2
    }).format(Number(value) || 0);
  }
}
