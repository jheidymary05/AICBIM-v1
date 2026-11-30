import { Component, inject } from '@angular/core';
import { RouterOutlet } from '@angular/router';
import { AuthService } from './core/services/auth.service';
import { BrandLogoComponent } from './shared/brand-logo.component';

@Component({
  selector: 'app-root',
  standalone: true,
  imports: [RouterOutlet, BrandLogoComponent],
  template: `
    @if (auth.isLoading()) {
      <div class="fixed inset-0 z-50 grid place-items-center bg-paper" role="status" aria-label="Cargando">
        <div class="flex flex-col items-center gap-6">
          <app-brand-logo variant="color" imgClass="h-32 w-auto sm:h-40" />
          <div class="splash-track"><span></span></div>
        </div>
      </div>
    } @else {
      <router-outlet></router-outlet>
    }
  `
})
export class AppComponent {
  readonly auth = inject(AuthService);
}
