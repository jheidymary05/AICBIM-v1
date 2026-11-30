import { Injectable } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { Client, ClientRow, ClientSummary } from '../models/client.model';
import { clientIntelligence } from '../ml/client-intelligence';
import { newId } from '../ui/id';
import { clampFraction } from '../ui/format';

interface ProjectSignal {
  client_id: string | null;
  status: string | null;
  progress: number | null;
  created_at: string | null;
}

interface ContractSignal {
  client_id: string | null;
  status: string | null;
  total_amount: number | string | null;
  created_at: string | null;
}

interface QuoteSignal {
  client_id: string | null;
  status: string | null;
  created_at: string | null;
}

/** Empresa o entidad: razón social. Persona natural: su nombre. */
export function displayNameOf(c: Pick<Client, 'client_type' | 'full_name' | 'company_name'> | null | undefined): string {
  if (!c) return 'Cliente sin ficha';
  const name = c.client_type === 'empresa' ? (c.company_name || c.full_name) : c.full_name;
  return (name || '').trim() || 'Sin nombre';
}

function summaryOf(client: Client): ClientSummary {
  return {
    client_type: client.client_type,
    full_name: client.full_name,
    company_name: client.company_name ?? null,
    document_type: client.document_type ?? null,
    document_number: client.document_number ?? null,
    phone: client.phone ?? null,
    email: client.email ?? null
  };
}

function buildRow(client: Client, now: string): ClientRow {
  return {
    ...client,
    projectCount: 0,
    activeProjectCount: 0,
    contractCount: 0,
    quoteCount: 0,
    openQuoteCount: 0,
    approvedQuoteCount: 0,
    contractValue: 0,
    avgProgress: 0,
    hasAccount: !!client.auth_user_id,
    lastActivityAt: client.created_at ?? now,
    displayName: displayNameOf(client),
    intelligence: clientIntelligence({
      hasAccount: !!client.auth_user_id,
      hasRuc: !!client.document_number,
      hasEmail: !!client.email,
      hasPhone: !!client.phone,
      projectCount: 0,
      activeProjectCount: 0,
      contractCount: 0,
      contractValue: 0,
      quoteCount: 0,
      openQuoteCount: 0,
      approvedQuoteCount: 0,
      avgProgress: 0,
      daysSinceActivity: 0
    })
  };
}

function mergeRow(existing: ClientRow, changes: Partial<Client>): ClientRow {
  const merged: ClientRow = { ...existing, ...changes };
  const daysSinceActivity = merged.lastActivityAt
    ? Math.max(0, Math.floor((Date.now() - new Date(merged.lastActivityAt).getTime()) / 86_400_000))
    : 999;
  return {
    ...merged,
    displayName: displayNameOf(merged),
    hasAccount: !!merged.auth_user_id,
    intelligence: clientIntelligence({
      hasAccount: !!merged.auth_user_id,
      hasRuc: !!merged.document_number,
      hasEmail: !!merged.email,
      hasPhone: !!merged.phone,
      projectCount: existing.projectCount,
      activeProjectCount: existing.activeProjectCount,
      contractCount: existing.contractCount,
      contractValue: existing.contractValue,
      quoteCount: existing.quoteCount,
      openQuoteCount: existing.openQuoteCount,
      approvedQuoteCount: existing.approvedQuoteCount,
      avgProgress: existing.avgProgress,
      daysSinceActivity
    })
  };
}

@Injectable({ providedIn: 'root' })
export class ClientsService {
  constructor(
    private supabase: SupabaseService,
    private cache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {}

  /** Todos los clientes, con su cartera y el scoring de priorización. */
  async list(): Promise<ClientRow[]> {
    return this.cache.readThrough(
      'clients:list',
      () => this.load(),
      'Sin conexión y sin cartera guardada todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async load(): Promise<ClientRow[]> {
    const [clientsRes, projectsRes, contractsRes, quotationsRes] = await Promise.all([
      this.supabase.client.from('clients').select('*').order('created_at', { ascending: false }),
      this.supabase.client.from('projects').select('client_id,status,progress,created_at'),
      this.supabase.client.from('contracts').select('client_id,status,total_amount,created_at'),
      this.supabase.client.from('quotations').select('client_id,status,created_at')
    ]);
    if (clientsRes.error) throw clientsRes.error;
    if (projectsRes.error) throw projectsRes.error;
    if (contractsRes.error) throw contractsRes.error;
    if (quotationsRes.error) throw quotationsRes.error;

    const projects = new Map<string, ProjectSignal[]>();
    for (const row of (projectsRes.data ?? []) as ProjectSignal[]) {
      if (!row.client_id) continue;
      projects.set(row.client_id, [...(projects.get(row.client_id) ?? []), row]);
    }

    const contracts = new Map<string, ContractSignal[]>();
    for (const row of (contractsRes.data ?? []) as ContractSignal[]) {
      if (!row.client_id) continue;
      contracts.set(row.client_id, [...(contracts.get(row.client_id) ?? []), row]);
    }

    const quotations = new Map<string, QuoteSignal[]>();
    for (const row of (quotationsRes.data ?? []) as QuoteSignal[]) {
      if (!row.client_id) continue;
      quotations.set(row.client_id, [...(quotations.get(row.client_id) ?? []), row]);
    }

    return ((clientsRes.data ?? []) as Client[]).map((c) => {
      const id = c.id as string;
      const clientProjects = projects.get(id) ?? [];
      const clientContracts = contracts.get(id) ?? [];
      const clientQuotes = quotations.get(id) ?? [];

      const activeProjectCount = clientProjects.filter(p => {
        const status = (p.status ?? '').toLowerCase();
        return status === 'en progreso' || status === 'aprobado';
      }).length;
      const avgProgress = clientProjects.length
        ? clientProjects.reduce((sum, p) => sum + clampFraction(p.progress), 0) / clientProjects.length
        : 0;
      const contractValue = clientContracts.reduce((sum, row) => {
        const amount = Number(row.total_amount ?? 0);
        return sum + (Number.isFinite(amount) ? amount : 0);
      }, 0);
      const approvedQuoteCount = clientQuotes.filter(q => q.status === 'aprobada').length;
      const openQuoteCount = clientQuotes.filter(q => q.status === 'en_revision').length;

      const dates = [
        c.created_at,
        ...clientProjects.map(p => p.created_at),
        ...clientContracts.map(row => row.created_at),
        ...clientQuotes.map(q => q.created_at)
      ]
        .filter((value): value is string => !!value)
        .map(value => new Date(value).getTime())
        .filter(value => Number.isFinite(value));
      const lastActivityAt = dates.length ? new Date(Math.max(...dates)).toISOString() : c.created_at ?? null;
      const daysSinceActivity = lastActivityAt
        ? Math.max(0, Math.floor((Date.now() - new Date(lastActivityAt).getTime()) / 86_400_000))
        : 999;

      const hasRuc = !!c.document_number;
      const hasEmail = !!c.email;
      const hasPhone = !!c.phone;
      const hasAccount = !!c.auth_user_id;

      return {
        ...c,
        projectCount: clientProjects.length,
        activeProjectCount,
        contractCount: clientContracts.length,
        quoteCount: clientQuotes.length,
        openQuoteCount,
        approvedQuoteCount,
        contractValue,
        avgProgress,
        hasAccount,
        lastActivityAt,
        displayName: displayNameOf(c),
        intelligence: clientIntelligence({
          hasAccount,
          hasRuc,
          hasEmail,
          hasPhone,
          projectCount: clientProjects.length,
          activeProjectCount,
          contractCount: clientContracts.length,
          contractValue,
          quoteCount: clientQuotes.length,
          openQuoteCount,
          approvedQuoteCount,
          avgProgress,
          daysSinceActivity
        })
      };
    });
  }

  /**
   * Crea un cliente (flujo "sistema primero"). Devuelve un mensaje de error legible o null.
   * Sin conexión (o si la red falla) el alta queda en la cola local.
   */
  async create(client: Client): Promise<string | null> {
    const now = new Date().toISOString();
    const record: Client = { ...client, id: client.id ?? newId(), created_at: client.created_at ?? now };

    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('clients').insert(record);
      if (!error) {
        await this.cache.invalidate(['clients:list', 'clients:refs']);
        return null;
      }
      if (!isOfflineLike(error)) return this.readableError(error);
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Cliente ${displayNameOf(record)}`,
      table: 'clients',
      action: 'insert',
      payload: record as unknown as Record<string, unknown>,
      invalidate: ['clients:list', 'clients:refs']
    });
    await this.cache.patch<ClientRow[]>('clients:list', current => [buildRow(record, now), ...(current ?? [])]);
    await this.cache.patch<(ClientSummary & { id: string })[]>('clients:refs', current => [
      { id: record.id as string, ...summaryOf(record) },
      ...(current ?? [])
    ]);
    return null;
  }

  async update(id: string, changes: Partial<Client>): Promise<string | null> {
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('clients').update(changes).eq('id', id);
      if (!error) {
        await this.cache.invalidate(['clients:list', 'clients:refs']);
        return null;
      }
      if (!isOfflineLike(error)) return this.readableError(error);
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Cliente actualizado',
      table: 'clients',
      action: 'update',
      payload: changes as Record<string, unknown>,
      filters: [{ column: 'id', value: id }],
      invalidate: ['clients:list', 'clients:refs']
    });
    await this.cache.patch<ClientRow[]>('clients:list', current =>
      (current ?? []).map(row => (row.id === id ? mergeRow(row, changes) : row))
    );
    await this.cache.patch<(ClientSummary & { id: string })[]>('clients:refs', current =>
      (current ?? []).map(row => (row.id === id ? { id, ...summaryOf({ ...row, ...changes } as Client) } : row))
    );
    return null;
  }

  private readableError(error: { code?: string; message: string }): string {
    if (error.code === '23505') return 'Ya existe un cliente con ese correo.';
    if (error.code === '23514') return 'El RUC o DNI no es válido.';
    if (error.code === '42501') return 'No tienes permiso para realizar esta acción.';
    return 'No se pudo guardar el cliente.';
  }
}
