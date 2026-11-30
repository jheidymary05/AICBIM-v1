import { Component, OnInit, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { Router } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { COMPANY } from '../../core/config/company.config';
import { AuthService } from '../../core/services/auth.service';
import { BrandLogoComponent } from '../../shared/brand-logo.component';

@Component({
  selector: 'app-login',
  standalone: true,
  imports: [FormsModule, MatIconModule, BrandLogoComponent],
  templateUrl: './login.component.html'
})
export class LoginComponent implements OnInit {
  readonly company = COMPANY;
  private auth = inject(AuthService);
  private router = inject(Router);

  email = '';
  password = '';
  showPassword = signal(false);
  isLoading = signal(false);
  errorMessage = signal<string | null>(null);

  async ngOnInit(): Promise<void> {
    // Si ya hay una sesión del personal, no se vuelve a pedir el login
    await this.auth.waitForReady();
    if (this.auth.currentStaff()) this.router.navigate(['/dashboard']);
  }

  async onSubmit(): Promise<void> {
    if (!this.email.trim() || !this.password) {
      this.errorMessage.set('Ingresa tu correo y tu contraseña.');
      return;
    }
    this.isLoading.set(true);
    this.errorMessage.set(null);

    const error = await this.auth.signIn(this.email.trim(), this.password);

    this.isLoading.set(false);
    if (error) {
      this.errorMessage.set(error);
      return;
    }
    this.router.navigate(['/dashboard']);
  }
}
