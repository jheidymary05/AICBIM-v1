import { Injectable, inject, signal } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { OfflineCacheService } from './offline-cache.service';
import { errorText } from '../ui/format';
import { newId } from '../ui/id';

const DB_NAME = 'aicbim-desktop-queue';
const STORE = 'pending-writes';
const DB_VERSION = 1;

export type QueuedAction = 'insert' | 'update' | 'delete';

export interface WriteFilter {
  column: string;
  value: string | number | boolean;
}

export interface QueuedWriteInput {
  label: string;
  table: string;
  action: QueuedAction;
  payload?: Record<string, unknown>;
  filters?: WriteFilter[];
  invalidate: string[];
}

interface QueuedWrite extends QueuedWriteInput {
  key?: number;
  id: string;
  createdAt: string;
}

/**
 * Cola de escrituras del modo offline parcial.
 * Las operaciones se guardan en IndexedDB y se reproducen en orden cuando vuelve
 * la conexión. Los inserts llevan id generado en el cliente para que reintentarlos
 * sea idempotente.
 */
@Injectable({ providedIn: 'root' })
export class OfflineQueueService {
  private readonly supabase = inject(SupabaseService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly cache = inject(OfflineCacheService);

  private readonly pendingState = signal(0);
  private readonly conflictsState = signal(0);
  private readonly syncingState = signal(false);
  private readonly lastErrorState = signal<string | null>(null);

  readonly pending = this.pendingState.asReadonly();
  readonly conflicts = this.conflictsState.asReadonly();
  readonly syncing = this.syncingState.asReadonly();
  readonly lastError = this.lastErrorState.asReadonly();

  private dbPromise: Promise<IDBDatabase> | null = null;
  private flushing: Promise<void> | null = null;
  private started = false;
  private epoch = 0;

  /** Se llama cuando la sesión ya está restaurada; evita sincronizar sin autenticación. */
  start(): void {
    if (!this.started) {
      this.started = true;
      if (typeof window !== 'undefined') {
        window.addEventListener('online', () => void this.flush());
        window.setInterval(() => {
          if (this.pendingState() > 0) void this.flush();
        }, 20_000);
      }
    }
    void this.refreshCount().then(() => this.flush());
  }

  async enqueue(input: QueuedWriteInput): Promise<void> {
    const record: QueuedWrite = {
      ...input,
      payload: cleanPayload(input.payload),
      id: newId(),
      createdAt: new Date().toISOString()
    };

    const db = await this.db();
    await new Promise<void>((resolve, reject) => {
      const tx = db.transaction(STORE, 'readwrite');
      tx.objectStore(STORE).add(record);
      tx.oncomplete = () => resolve();
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error);
    });

    this.pendingState.update(count => count + 1);
    if (this.started && this.connectivity.online()) void this.flush();
  }

  /** Reproduce la cola. Es seguro llamarlo varias veces: solo hay una sincronización activa. */
  async flush(): Promise<void> {
    if (!this.started) return;
    if (typeof navigator !== 'undefined' && !navigator.onLine) return;
    if (this.flushing) return this.flushing;

    this.flushing = this.runFlush().finally(() => {
      this.flushing = null;
    });
    return this.flushing;
  }

  dismissError(): void {
    this.lastErrorState.set(null);
  }

  /** Lo usará el motor de sincronización cuando detecte conflictos que requieren revisión. */
  setConflicts(count: number): void {
    this.conflictsState.set(Math.max(0, count));
  }

  /** Vuelve a leer la cola desde IndexedDB y devuelve cuántos cambios quedan. */
  async count(): Promise<number> {
    await this.refreshCount();
    return this.pendingState();
  }

  async clearAll(): Promise<void> {
    this.epoch += 1;
    try {
      const db = await this.db();
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).clear();
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } catch {
      // Sin almacenamiento disponible no hay nada que limpiar.
    }
    this.pendingState.set(0);
    this.conflictsState.set(0);
    this.lastErrorState.set(null);
  }

  private async runFlush(): Promise<void> {
    const records = await this.all();
    if (records.length === 0) return;

    const epoch = this.epoch;
    this.syncingState.set(true);
    this.lastErrorState.set(null);
    const invalidate = new Set<string>();
    const failures: string[] = [];
    let remaining = records.length;
    let stoppedByNetwork = false;
    let stoppedByAuth = false;

    for (const record of records) {
      if (this.epoch !== epoch) {
        this.syncingState.set(false);
        return;
      }
      try {
        await this.apply(record);
        for (const key of record.invalidate) invalidate.add(key);
        await this.remove(record);
        remaining -= 1;
        this.pendingState.set(remaining);
      } catch (error) {
        if (isOfflineLike(error)) {
          this.connectivity.markOffline();
          stoppedByNetwork = true;
          break;
        }
        if (isAuthLike(error)) {
          stoppedByAuth = true;
          this.lastErrorState.set('La sesión venció. Vuelve a iniciar sesión para sincronizar los cambios.');
          break;
        }

        failures.push(`${record.label}: ${errorText(error, 'no se pudo sincronizar')}`);
        for (const key of record.invalidate) invalidate.add(key);
        await this.remove(record);
        remaining -= 1;
        this.pendingState.set(remaining);
      }
    }

    this.syncingState.set(false);

    if (remaining === 0) {
      if (invalidate.size > 0) await this.cache.invalidate([...invalidate]);
      this.connectivity.markSynced();
    }

    if (failures.length > 0 && !stoppedByAuth) {
      this.lastErrorState.set(
        failures.length === 1
          ? failures[0]
          : `${failures.length} cambios no se pudieron sincronizar. ${failures[0]}`
      );
    } else if (!stoppedByNetwork && !stoppedByAuth && remaining > 0) {
      this.lastErrorState.set('Quedaron cambios pendientes de sincronizar.');
    }
  }

  private async apply(record: QueuedWrite): Promise<void> {
    const table = this.supabase.client.from(record.table);

    if (record.action === 'insert') {
      const payload = record.payload ?? {};
      const query = 'id' in payload
        ? table.upsert(payload, { onConflict: 'id', ignoreDuplicates: true })
        : table.insert(payload);
      const { error } = await query;
      if (error) throw error;
      return;
    }

    if (!record.filters || record.filters.length === 0) {
      throw new Error('Operación sin filtros: se cancela para no afectar otras filas.');
    }

    const match = this.matchOf(record.filters);
    if (record.action === 'update') {
      const { data, error } = await table.update(record.payload ?? {}).match(match).select('id');
      if (error) throw error;
      if (!data || data.length === 0) {
        throw new Error('La fila ya no existe o cambió de estado; el cambio no se aplicó.');
      }
      return;
    }

    const { error } = await table.delete().match(match);
    if (error) throw error;
  }

  private matchOf(filters?: WriteFilter[]): Record<string, string | number | boolean> {
    const match: Record<string, string | number | boolean> = {};
    for (const filter of filters ?? []) match[filter.column] = filter.value;
    return match;
  }

  private async refreshCount(): Promise<void> {
    const records = await this.all();
    this.pendingState.set(records.length);
  }

  private async all(): Promise<QueuedWrite[]> {
    try {
      const db = await this.db();
      return await new Promise<QueuedWrite[]>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readonly');
        const request = tx.objectStore(STORE).getAll();
        request.onsuccess = () => resolve((request.result as QueuedWrite[] | undefined) ?? []);
        request.onerror = () => reject(request.error);
      });
    } catch {
      return [];
    }
  }

  private async remove(record: QueuedWrite): Promise<void> {
    if (record.key === undefined) return;
    try {
      const db = await this.db();
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).delete(record.key as number);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } catch {
      // Si no se borra, la operación es idempotente y se reintentará.
    }
  }

  private db(): Promise<IDBDatabase> {
    if (this.dbPromise) return this.dbPromise;

    this.dbPromise = new Promise<IDBDatabase>((resolve, reject) => {
      if (typeof indexedDB === 'undefined') {
        reject(new Error('IndexedDB no está disponible.'));
        return;
      }

      const request = indexedDB.open(DB_NAME, DB_VERSION);
      request.onupgradeneeded = () => {
        const db = request.result;
        if (!db.objectStoreNames.contains(STORE)) {
          db.createObjectStore(STORE, { keyPath: 'key', autoIncrement: true });
        }
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
      request.onblocked = () => reject(new Error('La cola local está bloqueada por otra ventana.'));
    });

    return this.dbPromise;
  }
}

function isAuthLike(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const candidate = error as { code?: unknown; message?: unknown };
  const code = typeof candidate.code === 'string' ? candidate.code : '';
  const message = typeof candidate.message === 'string' ? candidate.message : '';
  return code === 'PGRST301'
    || code === '401'
    || /jwt|not authenticated|auth session missing|invalid claim|session.*expired/i.test(message);
}

function cleanPayload(payload?: Record<string, unknown>): Record<string, unknown> | undefined {
  if (!payload) return undefined;
  const clean: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(payload)) {
    if (value !== undefined) clean[key] = value;
  }
  return clean;
}
