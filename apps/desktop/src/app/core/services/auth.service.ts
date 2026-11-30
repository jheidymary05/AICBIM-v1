import { Injectable, computed, signal } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, OFFLINE_LOGIN_MESSAGE, isOfflineLike } from './connectivity.service';
import { ROLE_LABELS, StaffProfile, StaffRole } from '../models/staff.model';
import {
  ALL_PERMISSIONS,
  LEGACY_ROLE_MAP,
  PermissionCode,
  ROLE_CODES,
  ROLE_CODE_LABELS,
  RoleCode,
  UserDelegation,
  UserScope,
  permissionsForLegacyRole,
  permissionsForRoles
} from '../auth/permissions';
import { deviceId } from '../sync/device-id';

const STAFF_CACHE_KEY = 'aicbim.staffProfile';

interface MisAccesosPayload {
  roles?: unknown;
  permisos?: unknown;
  alcances?: unknown;
  delegaciones?: unknown;
}

function isRoleCode(value: unknown): value is RoleCode {
  return typeof value === 'string' && (ROLE_CODES as readonly string[]).includes(value);
}

function isPermissionCode(value: unknown): value is PermissionCode {
  return typeof value === 'string' && (ALL_PERMISSIONS as readonly string[]).includes(value);
}

/**
 * Sesión del personal interno.
 * Iniciar sesión en Supabase no basta: además debe existir su fila en `staff_profiles`
 * (si no, es un cliente de la app móvil y no puede entrar al panel).
 * El perfil se guarda localmente para que la app abra sin internet.
 */
@Injectable({ providedIn: 'root' })
export class AuthService {
  readonly currentStaff = signal<StaffProfile | null>(null);

  /** Roles efectivos: usa los nuevos y cae al mapeo legado si aún no se aplicó el SQL. */
  readonly roles = computed<RoleCode[]>(() => {
    const staff = this.currentStaff();
    if (!staff) return [];
    if (staff.roles?.length) return staff.roles;
    return LEGACY_ROLE_MAP[staff.role] ?? [];
  });

  /** Permisos efectivos con el mismo respaldo para equipos que abren sin conexión. */
  readonly permissions = computed<PermissionCode[]>(() => {
    const staff = this.currentStaff();
    if (!staff) return [];
    if (staff.permissions?.length) return staff.permissions;
    return staff.roles?.length
      ? permissionsForRoles(staff.roles)
      : permissionsForLegacyRole(staff.role);
  });

  readonly roleLabel = computed(() => {
    const staff = this.currentStaff();
    if (!staff) return '';
    const labels = this.roles().map(role => ROLE_CODE_LABELS[role]);
    return labels.length ? labels.join(' · ') : (ROLE_LABELS[staff.role] ?? '');
  });

  /** Verdadero mientras se comprueba si ya había una sesión; la app muestra una pantalla de carga. */
  readonly isLoading = signal(true);

  /** Se resuelve cuando ya se sabe si hay sesión. El guard la espera; las pantallas no necesitan reintentos. */
  private readonly ready: Promise<void>;

  constructor(
    private supabase: SupabaseService,
    private offlineCache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {
    this.ready = this.restoreSession();
    this.supabase.client.auth.onAuthStateChange((event) => {
      if (event !== 'SIGNED_OUT') return;
      if (typeof navigator !== 'undefined' && !navigator.onLine) return;
      this.currentStaff.set(null);
      this.clearCachedStaff();
      void this.offlineCache.clearAll();
      void this.queue.clearAll();
    });
  }

  waitForReady(): Promise<void> {
    return this.ready;
  }

  private async restoreSession(): Promise<void> {
    try {
      const { data } = await this.supabase.client.auth.getSession();
      if (data.session) {
        const cached = this.readCachedStaff();
        if (cached && cached.id === data.session.user.id) this.currentStaff.set(cached);
        await this.loadStaffProfile(data.session.user);
      }
    } catch {
      const cached = this.readCachedStaff();
      if (cached) this.currentStaff.set(cached);
      else this.currentStaff.set(null);
    } finally {
      this.isLoading.set(false);
      if (this.currentStaff()) this.queue.start();
    }
  }

  private async loadStaffProfile(user: { id: string; email?: string | null }): Promise<void> {
    const cached = this.readCachedStaff();
    const hasCachedProfile = !!cached && cached.id === user.id;
    if (hasCachedProfile) this.currentStaff.set(cached);

    try {
      const { data, error } = await this.supabase.client
        .from('staff_profiles')
        .select('id, full_name, role')
        .eq('id', user.id)
        .maybeSingle();

      if (error) {
        if (!hasCachedProfile) this.currentStaff.set(null);
        return;
      }
      if (!data) {
        this.currentStaff.set(null);
        this.clearCachedStaff();
        return;
      }

      const profile = { ...data, email: user.email ?? (hasCachedProfile ? cached?.email : undefined) } as StaffProfile;
      this.currentStaff.set(profile);
      this.saveCachedStaff(profile);
      await this.loadAccess(user.id);
    } catch {
      if (!hasCachedProfile) this.currentStaff.set(null);
    }
  }

  /**
   * Descarga roles, permisos, alcances y delegaciones en una sola llamada.
   * Si el SQL nuevo aún no está aplicado, se conserva el perfil y los helpers
   * de permisos usan el mapeo legado.
   */
  async loadAccess(userId?: string): Promise<void> {
    const staff = this.currentStaff();
    if (!staff || (userId && staff.id !== userId)) return;

    try {
      const { data, error } = await this.supabase.client.rpc('mis_accesos');
      if (error || !data) return;

      const payload = data as MisAccesosPayload;
      const roles = Array.isArray(payload.roles) ? payload.roles.filter(isRoleCode) : [];
      const permissions = Array.isArray(payload.permisos)
        ? payload.permisos.filter(isPermissionCode)
        : [];
      const scopes: UserScope[] = Array.isArray(payload.alcances)
        ? payload.alcances
            .map(item => this.parseScope(item))
            .filter((item): item is UserScope => item !== null)
        : [];
      const delegations: UserDelegation[] = Array.isArray(payload.delegaciones)
        ? payload.delegaciones
            .map(item => this.parseDelegation(item))
            .filter((item): item is UserDelegation => item !== null)
        : [];

      const merged: StaffProfile = {
        ...staff,
        roles,
        permissions,
        scopes,
        delegations
      };
      this.currentStaff.set(merged);
      this.saveCachedStaff(merged);
    } catch {
      // Sin conexión o SQL pendiente: se mantienen los datos cacheados/legados.
    }
  }

  private parseScope(value: unknown): UserScope | null {
    if (!value || typeof value !== 'object') return null;
    const item = value as { tipo?: unknown; referencia_id?: unknown };
    if (item.tipo !== 'OBRA' && item.tipo !== 'PROYECTO') return null;
    const referencia = Number(item.referencia_id);
    if (!Number.isFinite(referencia)) return null;
    return { tipo: item.tipo, referencia_id: referencia };
  }

  private parseDelegation(value: unknown): UserDelegation | null {
    if (!value || typeof value !== 'object') return null;
    const item = value as { de_usuario?: unknown; tipo_documento?: unknown; fecha_fin?: unknown };
    if (typeof item.tipo_documento !== 'string' || typeof item.fecha_fin !== 'string') return null;
    return {
      de_usuario: typeof item.de_usuario === 'string' ? item.de_usuario : undefined,
      tipo_documento: item.tipo_documento,
      fecha_fin: item.fecha_fin
    };
  }

  /** Devuelve null si entró bien, o un mensaje listo para mostrar. */
  async signIn(email: string, password: string): Promise<string | null> {
    if (!this.connectivity.online()) return OFFLINE_LOGIN_MESSAGE;

    const { data, error } = await this.supabase.client.auth.signInWithPassword({ email, password });
    if (error) return isOfflineLike(error) ? OFFLINE_LOGIN_MESSAGE : 'Correo o contraseña incorrectos.';
    if (!data.session) return 'Correo o contraseña incorrectos.';

    await this.offlineCache.clearAll();
    await this.loadStaffProfile(data.session.user);
    if (!this.currentStaff()) {
      await this.supabase.client.auth.signOut();
      this.clearCachedStaff();
      return 'Esta cuenta no tiene acceso al panel interno.';
    }
    this.queue.start();
    try {
      const { error } = await this.supabase.client.rpc('registrar_inicio_sesion', {
        p_device_id: deviceId()
      });
      if (error) console.warn('No se pudo registrar el inicio de sesión:', error.message);
    } catch {
      // La auditoría no debe impedir el acceso.
    }
    return null;
  }

  /** Devuelve null si cerró sesión, o un mensaje si hay cambios pendientes de sincronizar. */
  async signOut(): Promise<string | null> {
    const pending = await this.queue.count();
    if (pending > 0) {
      if (!this.connectivity.online()) {
        return 'Tienes cambios guardados sin sincronizar. Conéctate a internet antes de cerrar sesión.';
      }
      await this.queue.flush();
      if ((await this.queue.count()) > 0) {
        return 'No se pudieron sincronizar los cambios pendientes. Intenta de nuevo antes de cerrar sesión.';
      }
    }

    try {
      await this.supabase.client.auth.signOut();
    } finally {
      this.currentStaff.set(null);
      this.clearCachedStaff();
      await this.offlineCache.clearAll();
      await this.queue.clearAll();
    }
    return null;
  }

  /** Se mantiene solo por compatibilidad con pantallas antiguas. */
  hasRole(...roles: StaffRole[]): boolean {
    const staff = this.currentStaff();
    return !!staff && roles.includes(staff.role);
  }

  can(permission: PermissionCode): boolean {
    return this.permissions().includes(permission);
  }

  canAny(...permissions: PermissionCode[]): boolean {
    const granted = this.permissions();
    return permissions.some(permission => granted.includes(permission));
  }

  canAll(...permissions: PermissionCode[]): boolean {
    const granted = this.permissions();
    return permissions.every(permission => granted.includes(permission));
  }

  /**
   * Regla clave: nadie aprueba lo que creó, salvo Gerencia.
   * Los delegados solo aprueban su tipo de documento mientras la delegación esté vigente.
   */
  canApprove(tipoDocumento: string, createdBy?: string | null): boolean {
    const staff = this.currentStaff();
    if (!staff) return false;
    if (this.roles().includes('GER')) return true;
    if (createdBy && createdBy === staff.id) return false;

    const permission = `${tipoDocumento}.aprobar` as PermissionCode;
    if (this.can(permission)) return true;

    const now = Date.now();
    return (staff.delegations ?? []).some(delegation =>
      delegation.tipo_documento === tipoDocumento
      && new Date(delegation.fecha_fin).getTime() >= now
    );
  }

  /** Publicar exige Gerencia y conexión; el servicio de aprobación valida lo segundo. */
  canPublish(tipoDocumento: string): boolean {
    return this.roles().includes('GER') && this.can(`${tipoDocumento}.publicar` as PermissionCode);
  }

  /** Gerencia y Administración ven todo; los demás, solo sus obras/proyectos asignados. */
  hasScope(tipo: 'OBRA' | 'PROYECTO', referenciaId: number | string): boolean {
    const roles = this.roles();
    if (roles.includes('GER') || roles.includes('ADM')) return true;
    const target = Number(referenciaId);
    if (!Number.isFinite(target)) return false;
    return (this.currentStaff()?.scopes ?? []).some(scope =>
      scope.tipo === tipo && scope.referencia_id === target
    );
  }

  canAccessApprovals(): boolean {
    return this.roles().includes('GER')
      || this.can('aprobacion.leer')
      || (this.currentStaff()?.delegations?.length ?? 0) > 0;
  }

  private readCachedStaff(): StaffProfile | null {
    try {
      const raw = localStorage.getItem(STAFF_CACHE_KEY);
      return raw ? (JSON.parse(raw) as StaffProfile) : null;
    } catch {
      return null;
    }
  }

  private saveCachedStaff(profile: StaffProfile): void {
    try {
      localStorage.setItem(STAFF_CACHE_KEY, JSON.stringify(profile));
    } catch {
      // Sin almacenamiento disponible: la sesión sigue funcionando en memoria.
    }
  }

  private clearCachedStaff(): void {
    try {
      localStorage.removeItem(STAFF_CACHE_KEY);
    } catch {
      // Nada que limpiar.
    }
  }
}
