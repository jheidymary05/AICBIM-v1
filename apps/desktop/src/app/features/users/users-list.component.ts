import { Component } from '@angular/core';
import { CommonModule } from '@angular/common';

@Component({
  selector: 'app-users-list',
  standalone: true,
  imports: [CommonModule],
  template: `
    <div class="p-6">
      <h1 class="text-2xl font-bold">Usuarios / Clientes</h1>
      <p class="mt-2 text-gray-600">Listado de usuarios en construcción.</p>
    </div>
  `
})
export class UsersListComponent {}
