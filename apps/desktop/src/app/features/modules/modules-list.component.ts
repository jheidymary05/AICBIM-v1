import { Component, computed, inject, signal } from '@angular/core';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { StatusChipComponent } from '../../shared/status-chip.component';
import { ChipTone } from '../../core/ui/status';
import { MODULE_GROUPS, ModuleStatus, SystemModule, SYSTEM_MODULES, moduleProgress } from '../../shared/system-modules';

type ModuleFilter = 'todos' | ModuleStatus;

interface GroupMeta {
  icon: string;
  description: string;
  anchor: string;
}

const GROUP_META: Record<string, GroupMeta> = {
  [MODULE_GROUPS[0]]: {
    icon: 'space_dashboard',
    description: 'Cotizaciones, proyectos, clientes y contratos compartidos por ambas líneas.',
    anchor: 'operacion-general'
  },
  [MODULE_GROUPS[1]]: {
    icon: 'architecture',
    description: 'Expedientes técnicos, modelado, planos y supervisión. Se mide en entregables y horas.',
    anchor: 'ingenieria'
  },
  [MODULE_GROUPS[2]]: {
    icon: 'construction',
    description: 'Partidas, metrados, avance físico, materiales y maquinaria. Se mide en obra.',
    anchor: 'obras-civiles'
  },
  [MODULE_GROUPS[3]]: {
    icon: 'admin_panel_settings',
    description: 'Documentos, configuración, personal, nómina, accesos y auditoría del sistema interno.',
    anchor: 'administracion'
  },
  [MODULE_GROUPS[4]]: {
    icon: 'phone_android',
    description: 'Canal del cliente separado del sistema interno. Solo lee datos publicados.',
    anchor: 'app-clientes'
  }
};

@Component({
  selector: 'app-modules-list',
  standalone: true,
  imports: [RouterLink, MatIconModule, StatusChipComponent],
  templateUrl: './modules-list.component.html'
})
export class ModulesListComponent {
  private route = inject(ActivatedRoute);

  readonly moduleProgress = moduleProgress;
  readonly filter = signal<ModuleFilter>('todos');

  constructor() {
    this.route.fragment.subscribe(fragment => {
      if (fragment) this.filter.set('todos');
    });
  }

  readonly statusChip: Record<ModuleStatus, { tone: ChipTone; label: string }> = {
    operativo: { tone: 'ok', label: 'Operativo' },
    parcial: { tone: 'warn', label: 'Parcial' },
    planificado: { tone: 'neutral', label: 'Planificado' }
  };

  readonly cardMeta: Record<ModuleStatus, { header: string; icon: string; bar: string; ring: string }> = {
    operativo: {
      header: 'bg-aicTealSoft/60',
      icon: 'bg-white text-aicTealDeep shadow-sm',
      bar: '!bg-aicTeal',
      ring: 'bg-aicTealSoft text-aicTealDeep'
    },
    parcial: {
      header: 'bg-amber-50/70',
      icon: 'bg-white text-amber-700 shadow-sm',
      bar: '!bg-amber-400',
      ring: 'bg-amber-50 text-amber-700'
    },
    planificado: {
      header: 'bg-slate-50',
      icon: 'bg-white text-slate-500 shadow-sm',
      bar: '!bg-slate-300',
      ring: 'bg-slate-100 text-slate-500'
    }
  };

  readonly statusFilters: { key: ModuleFilter; label: string }[] = [
    { key: 'todos', label: 'Todos' },
    { key: 'operativo', label: 'Operativos' },
    { key: 'parcial', label: 'Parciales' },
    { key: 'planificado', label: 'Planificados' }
  ];

  readonly total = SYSTEM_MODULES.length;
  readonly withScreen = SYSTEM_MODULES.filter(m => m.route).length;

  readonly counts = computed(() => {
    const rows = SYSTEM_MODULES;
    return {
      todos: rows.length,
      operativo: rows.filter(m => m.status === 'operativo').length,
      parcial: rows.filter(m => m.status === 'parcial').length,
      planificado: rows.filter(m => m.status === 'planificado').length
    } satisfies Record<ModuleFilter, number>;
  });

  readonly capabilities = computed(() => {
    const all = SYSTEM_MODULES.flatMap(module => module.features);
    const ready = all.filter(feature => feature.state === 'listo').length;
    const partial = all.filter(feature => feature.state === 'parcial').length;
    const pending = all.filter(feature => feature.state === 'pendiente').length;
    const pct = all.length ? Math.round(((ready + partial * 0.5) / all.length) * 100) : 0;
    return { total: all.length, ready, partial, pending, pct };
  });

  readonly coverageRing = computed(() => `conic-gradient(#1B9DA9 ${this.capabilities().pct}%, #E9EEF5 0)`);

  readonly groups = computed(() =>
    MODULE_GROUPS
      .map((name, index) => ({
        name,
        meta: GROUP_META[name] ?? { icon: 'widgets', description: '', anchor: `grupo-${index}` },
        modules: SYSTEM_MODULES.filter(m => m.group === name),
        index
      }))
      .map(group => ({
        ...group,
        modules: group.modules.filter(m => this.filter() === 'todos' || m.status === this.filter())
      }))
      .filter(group => group.modules.length > 0)
  );

  groupProgress(name: string): number {
    const modules = SYSTEM_MODULES.filter(m => m.group === name);
    if (modules.length === 0) return 0;
    return Math.round(modules.reduce((sum, module) => sum + moduleProgress(module), 0) / modules.length);
  }

  readyFeatures(module: SystemModule) {
    return module.features.filter(feature => feature.state === 'listo');
  }

  partialFeatures(module: SystemModule) {
    return module.features.filter(feature => feature.state === 'parcial');
  }

  pendingFeatures(module: SystemModule) {
    return module.features.filter(feature => feature.state === 'pendiente');
  }
}
