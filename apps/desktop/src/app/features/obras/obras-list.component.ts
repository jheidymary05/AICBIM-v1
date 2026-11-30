import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { Router } from '@angular/router';
import { AuthService } from '../../core/services/auth.service';
import { ContractsService } from '../../core/services/contracts.service';
import { ObrasService } from '../../core/services/obras.service';
import { Contract } from '../../core/models/contract.model';
import { ObraEstado, ObraResumen } from '../../core/models/obras.model';
import { ChipTone } from '../../core/ui/status';
import { clampPercent, errorText } from '../../core/ui/format';
import { StatusChipComponent } from '../../shared/status-chip.component';

type Filter = 'todas' | 'ejecucion' | 'cierre' | 'alerta';

const ESTADO_LABELS: Record<ObraEstado, string> = {
  PLANIFICADO: 'Planificada',
  EN_EJECUCION: 'En ejecución',
  EN_REVISION: 'En revisión',
  PAUSADO: 'Pausada',
  CERRADO: 'Cerrada',
  CANCELADO: 'Cancelada'
};

const ESTADO_TONES: Record<ObraEstado, ChipTone> = {
  PLANIFICADO: 'neutral',
  EN_EJECUCION: 'teal',
  EN_REVISION: 'warn',
  PAUSADO: 'warn',
  CERRADO: 'ok',
  CANCELADO: 'bad'
};

interface CreateForm {
  contract_id: string;
  nombre: string;
  fecha_inicio: string;
  plazo_dias: number;
  monto_contrato: number;
}

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

@Component({
  selector: 'app-obras-list',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './obras-list.component.html'
})
export class ObrasListComponent implements OnInit {
  private readonly obrasService = inject(ObrasService);
  private readonly contractsService = inject(ContractsService);
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  private readonly snack = inject(MatSnackBar);

  readonly isLoading = signal(true);
  readonly creating = signal(false);
  readonly showCreate = signal(false);
  readonly obras = signal<ObraResumen[]>([]);
  readonly contracts = signal<Contract[]>([]);
  readonly search = signal('');
  readonly filter = signal<Filter>('todas');

  readonly canCreate = computed(() =>
    this.auth.can('proyecto.crear') || this.auth.can('contrato.editar') || this.auth.roles().includes('GER')
  );

  createForm: CreateForm = this.emptyCreate();

  readonly estados = Object.keys(ESTADO_LABELS) as ObraEstado[];

  readonly filters: { key: Filter; label: string }[] = [
    { key: 'todas', label: 'Todas' },
    { key: 'ejecucion', label: 'En ejecución' },
    { key: 'cierre', label: 'Cierre' },
    { key: 'alerta', label: 'Con pendientes' }
  ];

  readonly disponibles = computed(() => {
    const usados = new Set(this.obras().map(obra => obra.contract_id).filter(Boolean));
    return this.contracts().filter(contract =>
      contract.service_line === 'obra' && contract.id && !usados.has(contract.id)
    );
  });

  readonly stats = computed(() => {
    const rows = this.obras();
    const enCurso = rows.filter(row => row.estado === 'EN_EJECUCION');
    const alertas = rows.filter(row => this.hasAlert(row));
    const avance = rows.length
      ? Math.round(rows.reduce((sum, row) => sum + clampPercent(Number(row.progress)), 0) / rows.length)
      : 0;
    return {
      total: rows.length,
      ejecucion: enCurso.length,
      avance,
      alertas: alertas.length,
      valorizado: rows.reduce((sum, row) => sum + Number(row.monto_valorizado ?? 0), 0)
    };
  });

  readonly visible = computed(() => {
    const query = this.search().trim().toLowerCase();
    return this.obras().filter(row => {
      if (this.filter() === 'ejecucion' && row.estado !== 'EN_EJECUCION') return false;
      if (this.filter() === 'cierre' && !['CERRADO', 'EN_REVISION'].includes(row.estado ?? '')) return false;
      if (this.filter() === 'alerta' && !this.hasAlert(row)) return false;
      if (!query) return true;
      return [row.title, row.project_code, row.cliente_nombre, row.contract_number, row.supervisor_externo]
        .some(value => (value ?? '').toLowerCase().includes(query));
    });
  });

  async ngOnInit(): Promise<void> {
    const [obras, contracts] = await Promise.allSettled([
      this.obrasService.listObras(),
      this.contractsService.list()
    ]);
    if (obras.status === 'fulfilled') this.obras.set(obras.value);
    else this.snack.open(errorText(obras.reason, 'No se pudieron cargar las obras.'), 'Cerrar', { duration: 5000 });
    if (contracts.status === 'fulfilled') this.contracts.set(contracts.value);
    this.isLoading.set(false);
  }

  label(row: ObraResumen): string {
    return row.estado ? ESTADO_LABELS[row.estado] : (row.status || 'Sin estado');
  }

  tone(row: ObraResumen): ChipTone {
    return row.estado ? ESTADO_TONES[row.estado] : 'neutral';
  }

  pct(row: ObraResumen): number {
    return clampPercent(Number(row.progress));
  }

  money(value: number | null | undefined): string {
    return new Intl.NumberFormat('es-PE', {
      style: 'currency',
      currency: 'PEN',
      maximumFractionDigits: 0
    }).format(Number(value ?? 0));
  }

  hasAlert(row: ObraResumen): boolean {
    return Number(row.calidad_abiertos ?? 0) > 0
      || Number(row.ssoma_abiertos ?? 0) > 0
      || Number(row.requerimientos_pendientes ?? 0) > 0;
  }

  alertText(row: ObraResumen): string {
    const parts: string[] = [];
    if (Number(row.calidad_abiertos ?? 0) > 0) parts.push(`${row.calidad_abiertos} calidad`);
    if (Number(row.ssoma_abiertos ?? 0) > 0) parts.push(`${row.ssoma_abiertos} SSOMA`);
    if (Number(row.requerimientos_pendientes ?? 0) > 0) parts.push(`${row.requerimientos_pendientes} req.`);
    return parts.join(' · ');
  }

  open(row: ObraResumen): void {
    void this.router.navigate(['/obras', row.id]);
  }

  openCreate(): void {
    this.createForm = this.emptyCreate();
    this.showCreate.set(true);
  }

  onContractChange(): void {
    const contract = this.contracts().find(row => row.id === this.createForm.contract_id);
    if (!contract) return;
    this.createForm.nombre = contract.title;
    this.createForm.monto_contrato = Number(contract.total_amount ?? 0);
  }

  async create(): Promise<void> {
    if (!this.createForm.contract_id) {
      this.snack.open('Selecciona el contrato de obra.', 'Cerrar', { duration: 4000 });
      return;
    }
    if (!this.createForm.fecha_inicio) {
      this.snack.open('Indica la fecha de inicio.', 'Cerrar', { duration: 4000 });
      return;
    }

    this.creating.set(true);
    try {
      const obraId = await this.obrasService.crearObraDesdeContrato(
        this.createForm.contract_id,
        this.createForm.nombre,
        this.createForm.fecha_inicio,
        Math.max(1, Number(this.createForm.plazo_dias) || 1),
        Math.max(0, Number(this.createForm.monto_contrato) || 0)
      );
      this.snack.open('Obra creada desde el contrato.', 'Cerrar', { duration: 4000 });
      await this.router.navigate(['/obras', obraId]);
    } catch (error) {
      this.snack.open(errorText(error, 'No se pudo crear la obra.'), 'Cerrar', { duration: 6000 });
    } finally {
      this.creating.set(false);
    }
  }

  private emptyCreate(): CreateForm {
    return { contract_id: '', nombre: '', fecha_inicio: today(), plazo_dias: 180, monto_contrato: 0 };
  }
}
