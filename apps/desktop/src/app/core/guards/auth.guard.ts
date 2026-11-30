import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { AuthService } from '../services/auth.service';

/** Deja pasar solo a personal con sesión. Espera a que la sesión esté lista antes de decidir. */
export const authGuard: CanActivateFn = async () => {
  const auth = inject(AuthService);
  const router = inject(Router);

  await auth.waitForReady();
  return auth.currentStaff() ? true : router.createUrlTree(['/login']);
};
