import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { AuthService } from '../services/auth.service';
import { PermissionCode } from '../auth/permissions';

/**
 * Protege una ruta con un código de permiso, nunca con el nombre del rol.
 * Si el SQL nuevo todavía no está aplicado, AuthService resuelve el permiso
 * usando el mapeo legado.
 */
export const permissionGuard = (permission: PermissionCode): CanActivateFn => {
  return async () => {
    const auth = inject(AuthService);
    const router = inject(Router);
    await auth.waitForReady();
    return auth.can(permission) ? true : router.createUrlTree(['/dashboard']);
  };
};

/** La bandeja de aprobación también está abierta a delegados temporales. */
export const approvalGuard: CanActivateFn = async () => {
  const auth = inject(AuthService);
  const router = inject(Router);
  await auth.waitForReady();
  return auth.canAccessApprovals() ? true : router.createUrlTree(['/dashboard']);
};
