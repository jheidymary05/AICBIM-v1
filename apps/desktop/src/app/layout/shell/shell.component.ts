import { Component, ElementRef, ViewChild, computed, inject, signal } from '@angular/core';
import { BreakpointObserver } from '@angular/cdk/layout';
import { toSignal } from '@angular/core/rxjs-interop';
import { ActivatedRoute, NavigationEnd, Router, RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatMenuModule } from '@angular/material/menu';
import { MatSidenavModule } from '@angular/material/sidenav';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { filter, map } from 'rxjs';
import { COMPANY } from '../../core/config/company.config';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import { OfflineQueueService } from '../../core/services/offline-queue.service';
import { NotificacionesService } from '../../core/services/notificaciones.service';
import { initialsOf } from '../../core/ui/format';
import { BrandLogoComponent } from '../../shared/brand-logo.component';

@Component({
  selector: 'app-shell',
  standalone: true,
  imports: [RouterOutlet, RouterLink, RouterLinkActive, MatSidenavModule, MatIconModule, MatMenuModule, MatSnackBarModule, BrandLogoComponent],
  templateUrl: './shell.component.html',
  styleUrl: './shell.component.scss'
})
export class ShellComponent {
  readonly company = COMPANY;
  readonly auth = inject(AuthService);
  readonly connectivity = inject(ConnectivityService);
  readonly queue = inject(OfflineQueueService);
  private snack = inject(MatSnackBar);
  private notificaciones = inject(NotificacionesService);
  private router = inject(Router);
  private route = inject(ActivatedRoute);
  private breakpoint = inject(BreakpointObserver);

  @ViewChild('content', { read: ElementRef }) private contentRef?: ElementRef<HTMLElement>;
  private lastPath = '';

  readonly initials = initialsOf;
  readonly menuOpen = signal(false);
  readonly unread = signal(0);

  readonly isMobile = toSignal(
    this.breakpoint.observe('(max-width: 1023px)').pipe(map(state => state.matches)),
    { initialValue: false }
  );

  readonly pageTitle = toSignal(
    this.router.events.pipe(filter(e => e instanceof NavigationEnd), map(() => this.currentTitle())),
    { initialValue: '' }
  );

  readonly roleLabel = computed(() => this.auth.roleLabel());

  readonly canSeeQuotes = computed(() => this.auth.can('cotizacion.leer'));
  readonly canSeeServiceRequests = computed(() => this.auth.can('solicitud.leer'));
  readonly canSeeProjects = computed(() => this.auth.can('proyecto.leer'));
  readonly canSeeObras = computed(() => this.auth.can('ejecucion.leer'));
  readonly canSeeMaquinaria = computed(() => this.auth.can('maquinaria.leer'));
  readonly canSeeLogistica = computed(() => this.auth.can('logistica.leer'));
  readonly canSeeFinanzas = computed(() => this.auth.can('finanzas.leer'));
  readonly canSeeReports = computed(() => this.auth.can('reporte.leer'));
  readonly canSeePersonal = computed(() => this.auth.can('personal.leer'));
  readonly canSeeClients = computed(() => this.auth.can('cliente.leer'));
  readonly canSeeContracts = computed(() => this.auth.can('contrato.leer'));
  readonly canSeeSettings = computed(() => this.auth.can('configuracion.leer'));
  readonly canSeeApprovals = computed(() => this.auth.canAccessApprovals());
  readonly canSeeServicios = computed(() => this.auth.can('servicio.leer') || this.auth.can('servicio.ver'));
  readonly canSeeNotificaciones = computed(() => this.auth.can('notificacion.leer') || this.auth.can('notificacion.ver'));

  readonly lastSyncLabel = computed(() => {
    const iso = this.connectivity.lastSyncAt();
    if (!iso) return '';
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return '';
    return date.toLocaleString('es-PE', { dateStyle: 'short', timeStyle: 'short' });
  });

  readonly syncState = computed(() => {
    const pending = this.queue.pending();
    const conflicts = this.queue.conflicts();
    const lastSync = this.lastSyncLabel();

    if (!this.connectivity.online()) {
      return {
        tone: 'offline',
        icon: 'cloud_off',
        label: 'Sin conexión',
        detail: pending > 0 ? `${pending} cambio(s) pendiente(s) de sincronizar.` : 'Trabajando con datos locales.'
      };
    }
    if (conflicts > 0) {
      return {
        tone: 'conflict',
        icon: 'sync_problem',
        label: `${conflicts} conflicto(s)`,
        detail: 'Hay conflictos que requieren revisión de Gerencia.'
      };
    }
    if (pending > 0) {
      return {
        tone: 'pending',
        icon: 'cloud_upload',
        label: `${pending} pendiente(s)`,
        detail: 'Los cambios se enviarán en orden al servidor.'
      };
    }
    return {
      tone: 'online',
      icon: 'cloud_done',
      label: 'En línea',
      detail: lastSync ? `Última sincronización: ${lastSync}.` : 'Sin cambios pendientes.'
    };
  });

  constructor() {
    this.router.events
      .pipe(filter((event): event is NavigationEnd => event instanceof NavigationEnd))
      .subscribe(event => {
        this.onNavigated(event.urlAfterRedirects);
        void this.refreshUnread();
      });
    void this.refreshUnread();
  }

  async refreshUnread(): Promise<void> {
    if (!this.canSeeNotificaciones()) return;
    try {
      this.unread.set(await this.notificaciones.unreadCount());
    } catch {
      // El contador no debe bloquear la navegacion.
    }
  }

  /** Título de la pantalla actual, tomado de `data.title` de la ruta. */
  private currentTitle(): string {
    let r = this.route;
    while (r.firstChild) r = r.firstChild;
    return (r.snapshot.data['title'] as string) ?? '';
  }

  /**
   * El panel no desplaza la ventana sino `mat-sidenav-content`, así que el
   * anclaje nativo de Angular no mueve nada. Aquí se resuelve a mano.
   */
  private onNavigated(url: string): void {
    const fragment = this.router.parseUrl(url).fragment;
    const path = url.split(/[?#]/)[0];

    setTimeout(() => {
      if (fragment) {
        this.scrollToFragment(fragment);
      } else if (path !== this.lastPath) {
        this.contentRef?.nativeElement.scrollTo({ top: 0 });
      }
      this.lastPath = path;
    }, 0);
  }

  private scrollToFragment(id: string, attempt = 0): void {
    const container = this.contentRef?.nativeElement;
    const target = document.getElementById(id);

    if (!container || !target) {
      if (attempt < 20) setTimeout(() => this.scrollToFragment(id, attempt + 1), 50);
      return;
    }

    const top = target.getBoundingClientRect().top
      - container.getBoundingClientRect().top
      + container.scrollTop
      - 72;

    container.scrollTo({ top: Math.max(top, 0), behavior: 'smooth' });
  }

  closeOnMobile(): void {
    if (this.isMobile()) this.menuOpen.set(false);
  }

  async logout(): Promise<void> {
    const error = await this.auth.signOut();
    if (error) {
      this.snack.open(error, 'Cerrar', { duration: 6000 });
      return;
    }
    this.router.navigate(['/login']);
  }
}
