import { Injectable } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { Project } from '../models/project.model';
import { ContractProjectRef } from '../models/contract.model';

@Injectable({ providedIn: 'root' })
export class ProjectsService {
  constructor(
    private supabase: SupabaseService,
    private cache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {}

  /** Todos los proyectos, del más reciente al más antiguo (el staff ve los de todos los clientes). */
  async getAll(): Promise<Project[]> {
    return this.cache.readThrough(
      'projects:list',
      () => this.loadAll(),
      'Sin conexión y sin proyectos guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  async updateProject(id: number, changes: Partial<Project>): Promise<void> {
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('projects').update(changes).eq('id', id);
      if (!error) {
        await this.cache.invalidate(['projects:list', 'clients:list', 'contracts:list']);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Proyecto #${id}`,
      table: 'projects',
      action: 'update',
      payload: changes as Record<string, unknown>,
      filters: [{ column: 'id', value: id }],
      invalidate: ['projects:list', 'clients:list', 'contracts:list', 'projects:refs']
    });
    await this.cache.patch<Project[]>('projects:list', current =>
      (current ?? []).map(project => (project.id === id ? { ...project, ...changes } : project))
    );
    await this.cache.patch<ContractProjectRef[]>('projects:refs', current =>
      (current ?? []).map(project => (project.id === id
        ? {
            ...project,
            status: changes.status ?? project.status,
            progress: changes.progress ?? project.progress
          }
        : project))
    );
  }

  private async loadAll(): Promise<Project[]> {
    const { data, error } = await this.supabase.client
      .from('projects')
      .select('*, contract:contracts!projects_contract_id_fkey(id, contract_number, status)')
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as Project[];
  }
}
