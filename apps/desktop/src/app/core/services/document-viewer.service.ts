import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { ConnectivityService } from './connectivity.service';

export interface DocumentViewerResult {
  url: string;
  fileName: string;
  mime: string;
  fromCache: boolean;
  revoke: () => void;
}

interface CachedFile {
  blob: Blob;
  fileName: string;
  mime: string;
  savedAt: string;
}

const DB_NAME = 'aicbim-document-cache';
const STORE = 'files';
const DB_VERSION = 1;

@Injectable({ providedIn: 'root' })
export class DocumentViewerService {
  private readonly supabase = inject(SupabaseService);
  private readonly connectivity = inject(ConnectivityService);
  private dbPromise: Promise<IDBDatabase> | null = null;

  async open(bucket: string, path: string, fileName?: string | null, mime?: string | null): Promise<DocumentViewerResult> {
    const cached = await this.readCache(bucket, path);
    let blob: Blob | null = null;
    let fromCache = false;

    if (this.connectivity.online()) {
      const { data, error } = await this.supabase.client.storage.from(bucket).download(path);
      if (!error && data) {
        blob = data;
        await this.writeCache(bucket, path, {
          blob,
          fileName: fileName || this.baseName(path),
          mime: mime || blob.type || this.mimeFromName(fileName || path),
          savedAt: new Date().toISOString()
        });
      }
    }

    if (!blob && cached) {
      blob = cached.blob;
      fromCache = true;
    }

    if (!blob) {
      throw new Error(
        this.connectivity.online()
          ? 'No se pudo descargar el documento.'
          : 'Este documento no está guardado en el equipo. Conéctate para verlo por primera vez.'
      );
    }

    const url = URL.createObjectURL(blob);
    return {
      url,
      fileName: fileName || cached?.fileName || this.baseName(path),
      mime: mime || cached?.mime || blob.type || this.mimeFromName(fileName || path),
      fromCache,
      revoke: () => URL.revokeObjectURL(url)
    };
  }

  async upload(bucket: string, folder: string, file: File): Promise<string> {
    if (!this.connectivity.online()) {
      throw new Error('Subir un archivo requiere conexión.');
    }
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]+/g, '-');
    const path = `${folder.replace(/\/+$/, '')}/${Date.now()}-${safeName}`;
    const { error } = await this.supabase.client.storage
      .from(bucket)
      .upload(path, file, { upsert: false, contentType: file.type || undefined });
    if (error) throw error;
    await this.writeCache(bucket, path, {
      blob: file,
      fileName: file.name,
      mime: file.type || this.mimeFromName(file.name),
      savedAt: new Date().toISOString()
    });
    return path;
  }

  async remove(bucket: string, path: string): Promise<void> {
    if (this.connectivity.online()) {
      await this.supabase.client.storage.from(bucket).remove([path]);
    }
    await this.deleteCache(bucket, path);
  }

  private baseName(path: string): string {
    return path.split('/').pop() ?? 'documento';
  }

  private mimeFromName(name: string): string {
    const lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.ifc')) return 'application/octet-stream';
    return 'application/octet-stream';
  }

  private key(bucket: string, path: string): string {
    return `${bucket}:${path}`;
  }

  private async readCache(bucket: string, path: string): Promise<CachedFile | null> {
    try {
      const db = await this.db();
      return await new Promise<CachedFile | null>((resolve, reject) => {
        const request = db.transaction(STORE, 'readonly').objectStore(STORE).get(this.key(bucket, path));
        request.onsuccess = () => resolve((request.result as CachedFile | undefined) ?? null);
        request.onerror = () => reject(request.error);
      });
    } catch {
      return null;
    }
  }

  private async writeCache(bucket: string, path: string, value: CachedFile): Promise<void> {
    try {
      const db = await this.db();
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).put(value, this.key(bucket, path));
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      });
    } catch {
      // La caché documental es una optimización.
    }
  }

  private async deleteCache(bucket: string, path: string): Promise<void> {
    try {
      const db = await this.db();
      await new Promise<void>((resolve, reject) => {
        const tx = db.transaction(STORE, 'readwrite');
        tx.objectStore(STORE).delete(this.key(bucket, path));
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      });
    } catch {
      // Sin caché no hay nada que borrar.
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
    });
    return this.dbPromise;
  }
}
