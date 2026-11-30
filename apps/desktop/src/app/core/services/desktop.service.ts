import { Injectable } from '@angular/core';
import { isTauri } from '@tauri-apps/api/core';
import { openUrl } from '@tauri-apps/plugin-opener';

/** Integraciones nativas que solo tienen efecto dentro de la app de escritorio. */
@Injectable({ providedIn: 'root' })
export class DesktopService {
  readonly isDesktop = isTauri();

  async openExternal(url: string): Promise<void> {
    if (this.isDesktop) {
      await openUrl(url);
      return;
    }
    window.open(url, '_blank', 'noopener');
  }
}
