import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { AuthService } from '../services/auth.service';
import { StaffRole } from '../models/staff.model';

/**
 * Uso: { path: 'usuarios', canActivate: [roleGuard(['admin'])], ... }
 * Restringe una ruta a ciertos roles. Si no cumple, lo manda al dashboard.
 */
export const roleGuard = (allowedRoles: StaffRole[]): CanActivateFn => {
  return () => {
    const auth = inject(AuthService);
    const router = inject(Router);

    if (auth.hasRole(...allowedRoles)) return true;
    router.navigate(['/dashboard']);
    return false;
  };
};
