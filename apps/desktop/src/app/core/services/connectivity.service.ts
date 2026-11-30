import { Injectable, signal } from '@angular/core';

const LAST_SYNC_KEY = 'aicbim.lastSyncAt';

export const OFFLINE_WRITE_MESSAGE = 'Sin conexión. Conéctate a internet para guardar cambios.';
export const OFFLINE_LOGIN_MESSAGE = 'Sin conexión. Inicia sesión cuando tengas internet.';

export class OfflineError extends Error {
  constructor(message = OFFLINE_WRITE_MESSAGE) {
    super(message);
    this.name = 'OfflineError';
  }
}

/** Detecta fallos que en la práctica significan "no hay red" y no un error de permisos o datos. */
export function isOfflineLike(error: unknown): boolean {
  if (error instanceof OfflineError) return true;
  if (typeof navigator !== 'undefined' && !navigator.onLine) return true;

  const text = error instanceof Error
    ? error.message
    : typeof error === 'string'
      ? error
      : error && typeof error === 'object' && 'message' in error && typeof (error as { message: unknown }).message === 'string'
        ? (error as { message: string }).message
        : '';

  return /failed to fetch|fetch failed|networkerror|network request failed|load failed|err_internet_disconnected|network connection|network_error|timed out|timeout/i.test(text);
}

@Injectable({ providedIn: 'root' })
export class ConnectivityService {
  private readonly onlineState = signal(this.readOnline());
  private readonly lastSyncState = signal<string | null>(this.readLastSync());

  readonly online = this.onlineState.asReadonly();
  readonly lastSyncAt = this.lastSyncState.asReadonly();

  constructor() {
    if (typeof window === 'undefined') return;
    window.addEventListener('online', () => this.onlineState.set(true));
    window.addEventListener('offline', () => this.onlineState.set(false));
  }

  markOnline(): void {
    this.onlineState.set(true);
  }

  markOffline(): void {
    this.onlineState.set(false);
  }

  markSynced(): void {
    const iso = new Date().toISOString();
    this.onlineState.set(true);
    this.lastSyncState.set(iso);
    try {
      localStorage.setItem(LAST_SYNC_KEY, iso);
    } catch {
      // Sin almacenamiento disponible: la app sigue funcionando en memoria.
    }
  }

  assertOnline(message?: string): void {
    if (!this.onlineState()) throw new OfflineError(message);
  }

  private readOnline(): boolean {
    return typeof navigator === 'undefined' ? true : navigator.onLine;
  }

  private readLastSync(): string | null {
    try {
      return localStorage.getItem(LAST_SYNC_KEY);
    } catch {
      return null;
    }
  }
}
