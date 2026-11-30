import { Injectable, inject } from '@angular/core';
import { ConnectivityService, OfflineError, isOfflineLike } from './connectivity.service';

interface CacheRecord<T> {
  savedAt: string;
  value: T;
}

const DB_NAME = 'aicbim-desktop';
const STORE = 'read-cache';
const DB_VERSION = 1;
const KEY_PREFIX = 'v1:';

/**
 * Caché de lectura para el modo offline parcial.
 * Las consultas exitosas se guardan en IndexedDB; si no hay red se devuelve
 * la última copia disponible. Las escrituras nunca se encolan: requieren internet.
 */
@Injectable({ providedIn: 'root' })
export class OfflineCacheService {
  private readonly connectivity = inject(ConnectivityService);
  private dbPromise: Promise<IDBDatabase> | null = null;

  async readThrough<T>(key: string, loader: () => Promise<T>, emptyMessage?: string): Promise<T> {
    const cacheKey = this.cacheKey(key);

    if (!this.connectivity.online()) {
      const cached = await this.read<T>(cacheKey);
      if (cached) return cached.value;
      throw new OfflineError(emptyMessage ?? 'Sin conexión y sin datos guardados para esta pantalla.');
    }

    try {
      const value = await loader();
      this.connectivity.markSynced();
      await this.write(cacheKey, value);
      return value;
    } catch (error) {
      if (!isOfflineLike(error)) throw error;

      this.connectivity.markOffline();
      const cached = await this.read<T>(cacheKey);
      if (cached) return cached.value;
      throw new OfflineError(emptyMessage ?? 'Sin conexión y sin datos guardados para esta pantalla.');
    }
  }

  /** Devuelve la última copia guardada, sin intentar la red. */
  async peek<T>(key: string): Promise<T | null> {
    const cached = await this.read<T>(this.cacheKey(key));
    return cached ? cached.value : null;
  }

  /**
   * Modifica la copia guardada para reflejar un cambio pendiente de sincronizar.
   * Si no hay copia previa, el mutador recibe null.
   */
  async patch<T>(key: string, mutator: (current: T | null) => T | null): Promise<void> {
    const cacheKey = this.cacheKey(key);
    const cached = await this.read<T>(cacheKey);
    const next = mutator(cached ? cached.value : null);
    if (next === null) return;
    await this.write(cacheKey, next);
  }

  async invalidate(keys: string[]): Promise<void> {
    if (keys.length === 0) return;
    try {
      const db = await this.db();
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        const store = tx.objectStore(STORE);
        for (const key of keys) store.delete(this.cacheKey(key));
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } catch {
      // La caché es una optimización: un fallo aquí no debe romper la operación principal.
    }
  }

  /** Elimina todas las claves de lectura que empiezan con el prefijo indicado. */
  async invalidatePrefix(prefix: string): Promise<void> {
    try {
      const db = await this.db();
      const from = this.cacheKey(prefix);
      const range = IDBKeyRange.bound(from, from + '\uffff');
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).delete(range);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } catch {
      // La caché es una optimización: un fallo aquí no debe romper la operación principal.
    }
  }

  async clearAll(): Promise<void> {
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
      // Sin caché disponible no hay nada que limpiar.
    }
  }

  private async read<T>(cacheKey: string): Promise<CacheRecord<T> | null> {
    try {
      const db = await this.db();
      return await new Promise<CacheRecord<T> | null>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readonly');
        const request = tx.objectStore(STORE).get(cacheKey);
        request.onsuccess = () => resolve((request.result as CacheRecord<T> | undefined) ?? null);
        request.onerror = () => reject(request.error);
      });
    } catch {
      return null;
    }
  }

  private async write<T>(cacheKey: string, value: T): Promise<void> {
    try {
      const db = await this.db();
      const record: CacheRecord<T> = { savedAt: new Date().toISOString(), value };
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).put(record, cacheKey);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } catch {
      // Si IndexedDB falla, la app sigue operando online.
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
        if (!db.objectStoreNames.contains(STORE)) db.createObjectStore(STORE);
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
      request.onblocked = () => reject(new Error('La caché local está bloqueada por otra ventana.'));
    });

    return this.dbPromise;
  }

  private cacheKey(key: string): string {
    return `${KEY_PREFIX}${key}`;
  }
}
