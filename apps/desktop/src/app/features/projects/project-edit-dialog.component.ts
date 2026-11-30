import { Component, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { MAT_DIALOG_DATA, MatDialogRef } from '@angular/material/dialog';
import { Router } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ProjectsService } from '../../core/services/projects.service';
import { Project } from '../../core/models/project.model';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { serviceLine } from '../../core/ui/status';
import { clampPercent, errorText } from '../../core/ui/format';
import { parseDeliveryDate, toDbDate, toInputValue } from '../../core/ui/dates';
import { StatusChipComponent } from '../../shared/status-chip.component';

export interface ProjectEditData {
  project: Project;
  clientName: string;
}

@Component({
  selector: 'app-project-edit-dialog',
  standalone: true,
  imports: [FormsModule, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './project-edit-dialog.component.html'
})
export class ProjectEditDialogComponent {
  readonly data = inject<ProjectEditData>(MAT_DIALOG_DATA);
  private ref = inject(MatDialogRef<ProjectEditDialogComponent>);
  private projectsService = inject(ProjectsService);
  private snack = inject(MatSnackBar);
  private router = inject(Router);
  private auth = inject(AuthService);
  private connectivity = inject(ConnectivityService);

  readonly project = this.data.project;
  readonly canEdit = computed(() => this.auth.can('proyecto.editar'));
  readonly canAssignContract = computed(() => this.auth.can('contrato.editar'));
  readonly lineOf = serviceLine;
  readonly statusOptions = ['En progreso', 'Completado', 'Suspendido'].includes(this.project.status)
    ? ['En progreso', 'Completado', 'Suspendido']
    : ['En progreso', 'Completado', 'Suspendido', this.project.status];

  readonly contractNumber = this.project.contract?.contract_number || this.project.contract_number || null;
  status = this.project.status;
  progressPct = clampPercent(this.project.progress);
  deliveryInput = (() => {
    const d = parseDeliveryDate(this.project.delivery_date);
    return d ? toInputValue(d) : '';
  })();
  coordinatorName = this.project.coordinator_name ?? '';
  coordinatorPhone = this.project.coordinator_phone ?? '';

  isSaving = signal(false);
  error = signal<string | null>(null);

  onStatusChange(value: string): void {
    this.status = value;
    if (value === 'Completado') this.progressPct = 100;
  }

  close(): void {
    this.ref.close();
  }

  goToContracts(): void {
    if (this.project.id === undefined) return;
    this.ref.close();
    this.router.navigate(['/contratos'], { queryParams: { proyecto: this.project.id } });
  }

  async save(): Promise<void> {
    if (!this.canEdit()) return;
    const pct = Number(this.progressPct);
    const phone = this.coordinatorPhone.trim();
    if (!Number.isFinite(pct) || pct < 0 || pct > 100) {
      this.error.set('El avance debe estar entre 0 y 100.');
      return;
    }
    if (phone && !/^\+?[0-9 ]{7,15}$/.test(phone)) {
      this.error.set('El teléfono del coordinador no es válido.');
      return;
    }
    if (this.project.id === undefined) return;

    // Se guarda siempre con el mismo formato que usa la base y la app: '30 Nov 2026'
    const parsed = this.deliveryInput ? parseDeliveryDate(this.deliveryInput) : null;
    const changes: Partial<Project> = {
      status: this.status,
      progress: pct / 100,
      delivery_date: parsed ? toDbDate(parsed) : 'Por definir',
      coordinator_name: this.coordinatorName.trim(),
      coordinator_phone: phone
    };

    this.error.set(null);
    this.isSaving.set(true);
    try {
      await this.projectsService.updateProject(this.project.id, changes);
      this.snack.open(
        this.connectivity.online()
          ? 'Proyecto actualizado.'
          : 'Cambios guardados en este equipo. Se sincronizarán al volver la conexión.',
        'Cerrar',
        { duration: this.connectivity.online() ? 2500 : 4500 }
      );
      this.ref.close(changes);
    } catch (e) {
      this.error.set(errorText(e, 'No se pudo guardar el cambio.'));
    } finally {
      this.isSaving.set(false);
    }
  }
}
