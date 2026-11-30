import { Component, Inject, OnDestroy, OnInit, inject, signal } from '@angular/core';
import { DomSanitizer, SafeResourceUrl } from '@angular/platform-browser';
import { MAT_DIALOG_DATA, MatDialogModule, MatDialogRef } from '@angular/material/dialog';
import { MatIconModule } from '@angular/material/icon';
import { DocumentViewerService } from '../core/services/document-viewer.service';
import { errorText } from '../core/ui/format';

export interface DocumentViewerData {
  bucket: string;
  path: string;
  fileName?: string | null;
  mime?: string | null;
}

@Component({
  selector: 'app-document-viewer',
  standalone: true,
  imports: [MatDialogModule, MatIconModule],
  template: `
    <section class="flex h-[85vh] w-full flex-col overflow-hidden bg-white">
      <header class="flex flex-wrap items-center gap-3 border-b border-line px-4 py-3">
        <mat-icon class="!h-5 !w-5 !text-xl text-aicNavy">visibility</mat-icon>
        <div class="min-w-0 flex-1">
          <p class="truncate text-sm font-medium text-aicNavy">{{ fileName() }}</p>
          @if (fromCache()) {
            <p class="text-xs text-amber-700">Vista desde la copia guardada en este equipo.</p>
          }
        </div>
        @if (url()) {
          <a class="btn-ghost btn-sm" [href]="url()" target="_blank" rel="noopener">
            <mat-icon class="!h-4 !w-4 !text-base">open_in_new</mat-icon>
            Abrir fuera
          </a>
        }
        <button type="button" class="icon-btn" aria-label="Cerrar visor" (click)="close()">
          <mat-icon>close</mat-icon>
        </button>
      </header>

      @if (loading()) {
        <div class="grid flex-1 place-items-center bg-slate-50">
          <div class="text-center">
            <div class="mx-auto h-8 w-8 animate-spin rounded-full border-2 border-slate-200 border-t-aicTeal"></div>
            <p class="mt-3 text-sm text-slate-500">Cargando documento…</p>
          </div>
        </div>
      } @else if (error()) {
        <div class="grid flex-1 place-items-center bg-slate-50 px-6 text-center">
          <div>
            <mat-icon class="!h-10 !w-10 !text-4xl text-slate-300">cloud_off</mat-icon>
            <p class="mt-3 text-sm font-medium text-aicNavy">{{ error() }}</p>
          </div>
        </div>
      } @else if (isImage()) {
        <div class="grid min-h-0 flex-1 place-items-center overflow-auto bg-slate-100 p-4">
          <img [src]="url()" [alt]="fileName()" class="max-h-full max-w-full object-contain shadow-lg" />
        </div>
      } @else if (isPdf()) {
        <iframe [src]="safeUrl()" class="min-h-0 w-full flex-1 bg-slate-100" [title]="fileName()"></iframe>
      } @else {
        <div class="grid flex-1 place-items-center bg-slate-50 px-6 text-center">
          <div>
            <mat-icon class="!h-10 !w-10 !text-4xl text-slate-300">description</mat-icon>
            <p class="mt-3 text-sm font-medium text-aicNavy">Vista previa no disponible para este formato.</p>
            <p class="mt-1 text-sm text-slate-500">Puedes abrirlo con la aplicación instalada en tu equipo.</p>
            @if (url()) {
              <a class="btn-primary btn-sm mt-4" [href]="url()" target="_blank" rel="noopener">Abrir archivo</a>
            }
          </div>
        </div>
      }
    </section>
  `
})
export class DocumentViewerComponent implements OnInit, OnDestroy {
  private readonly service = inject(DocumentViewerService);
  private readonly sanitizer = inject(DomSanitizer);
  private readonly dialogRef = inject(MatDialogRef<DocumentViewerComponent>);
  private revoke: (() => void) | null = null;

  readonly loading = signal(true);
  readonly error = signal<string | null>(null);
  readonly url = signal<string | null>(null);
  readonly safeUrl = signal<SafeResourceUrl | null>(null);
  readonly fileName = signal('Documento');
  readonly mime = signal('');
  readonly fromCache = signal(false);

  constructor(@Inject(MAT_DIALOG_DATA) private readonly data: DocumentViewerData) {}

  async ngOnInit(): Promise<void> {
    this.fileName.set(this.data.fileName || this.data.path.split('/').pop() || 'Documento');
    try {
      const result = await this.service.open(this.data.bucket, this.data.path, this.data.fileName, this.data.mime);
      this.revoke = result.revoke;
      this.url.set(result.url);
      this.safeUrl.set(this.sanitizer.bypassSecurityTrustResourceUrl(result.url));
      this.fileName.set(result.fileName);
      this.mime.set(result.mime);
      this.fromCache.set(result.fromCache);
    } catch (error) {
      this.error.set(errorText(error, 'No se pudo abrir el documento.'));
    } finally {
      this.loading.set(false);
    }
  }

  isImage(): boolean {
    return this.mime().startsWith('image/');
  }

  isPdf(): boolean {
    return this.mime() === 'application/pdf' || this.fileName().toLowerCase().endsWith('.pdf');
  }

  close(): void {
    this.dialogRef.close();
  }

  ngOnDestroy(): void {
    this.revoke?.();
  }
}
