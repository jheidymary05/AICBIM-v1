import { Routes } from '@angular/router';
import { authGuard } from './core/guards/auth.guard';
import { approvalGuard, permissionGuard } from './core/guards/permission.guard';

export const routes: Routes = [
  { path: 'login', loadComponent: () => import('./features/login/login.component').then(m => m.LoginComponent) },
  {
    path: '',
    loadComponent: () => import('./layout/shell/shell.component').then(m => m.ShellComponent),
    canActivate: [authGuard],
    children: [
      { path: 'dashboard', data: { title: 'Resumen' }, loadComponent: () => import('./features/dashboard/dashboard.component').then(m => m.DashboardComponent) },
      {
        path: 'cotizaciones',
        data: { title: 'Cotizaciones' },
        loadComponent: () => import('./features/quotes/quotes-list.component').then(m => m.QuotesListComponent),
        canActivate: [permissionGuard('cotizacion.leer')]
      },
      {
        path: 'solicitudes',
        data: { title: 'Solicitudes de servicio' },
        loadComponent: () => import('./features/solicitudes-servicio/solicitudes-servicio-list.component').then(m => m.SolicitudesServicioListComponent),
        canActivate: [permissionGuard('solicitud.leer')]
      },
      {
        path: 'servicios',
        data: { title: 'Catálogo de servicios' },
        loadComponent: () => import('./features/servicios/servicios-list.component').then(m => m.ServiciosListComponent),
        canActivate: [permissionGuard('servicio.leer')]
      },
      {
        path: 'notificaciones',
        data: { title: 'Notificaciones' },
        loadComponent: () => import('./features/notificaciones/notificaciones.component').then(m => m.NotificacionesComponent),
        canActivate: [permissionGuard('notificacion.leer')]
      },
      {
        path: 'proyectos',
        data: { title: 'Proyectos' },
        loadComponent: () => import('./features/projects/projects-list.component').then(m => m.ProjectsListComponent),
        canActivate: [permissionGuard('proyecto.leer')]
      },
      {
        path: 'proyectos/:id',
        data: { title: 'Ficha de proyecto' },
        loadComponent: () => import('./features/projects/project-detail.component').then(m => m.ProjectDetailComponent),
        canActivate: [permissionGuard('proyecto.leer')]
      },
      {
        path: 'obras',
        data: { title: 'Obras civiles' },
        loadComponent: () => import('./features/obras/obras-list.component').then(m => m.ObrasListComponent),
        canActivate: [permissionGuard('ejecucion.leer')]
      },
      {
        path: 'obras/:id',
        data: { title: 'Ficha de obra' },
        loadComponent: () => import('./features/obras/obra-detail.component').then(m => m.ObraDetailComponent),
        canActivate: [permissionGuard('ejecucion.leer')]
      },
      {
        path: 'maquinaria',
        data: { title: 'Maquinaria y equipos' },
        loadComponent: () => import('./features/maquinaria/maquinaria-list.component').then(m => m.MaquinariaListComponent),
        canActivate: [permissionGuard('maquinaria.leer')]
      },
      {
        path: 'maquinaria/:id',
        data: { title: 'Ficha de equipo' },
        loadComponent: () => import('./features/maquinaria/equipo-detail.component').then(m => m.EquipoDetailComponent),
        canActivate: [permissionGuard('maquinaria.leer')]
      },
      {
        path: 'logistica',
        data: { title: 'Logística y almacén' },
        loadComponent: () => import('./features/logistica/logistica-list.component').then(m => m.LogisticaListComponent),
        canActivate: [permissionGuard('logistica.leer')]
      },
      {
        path: 'personal',
        data: { title: 'Personal y tareas' },
        loadComponent: () => import('./features/personal/personal-list.component').then(m => m.PersonalListComponent),
        canActivate: [permissionGuard('personal.leer')]
      },
      {
        path: 'finanzas',
        data: { title: 'Finanzas y reportes' },
        loadComponent: () => import('./features/finanzas/finanzas-list.component').then(m => m.FinanzasListComponent),
        canActivate: [permissionGuard('finanzas.leer')]
      },
      {
        path: 'reportes',
        data: { title: 'Reportes' },
        loadComponent: () => import('./features/reportes/reportes.component').then(m => m.ReportesComponent),
        canActivate: [permissionGuard('reporte.leer')]
      },
      {
        path: 'clientes',
        data: { title: 'Clientes' },
        loadComponent: () => import('./features/clients/clients-list.component').then(m => m.ClientsListComponent),
        canActivate: [permissionGuard('cliente.leer')]
      },
      {
        path: 'contratos',
        data: { title: 'Contratos' },
        loadComponent: () => import('./features/contracts/contracts-list.component').then(m => m.ContractsListComponent),
        canActivate: [permissionGuard('contrato.leer')]
      },
      {
        path: 'por-aprobar',
        data: { title: 'Por aprobar' },
        loadComponent: () => import('./features/approvals/approvals-list.component').then(m => m.ApprovalsListComponent),
        canActivate: [approvalGuard]
      },
      { path: 'modulos', data: { title: 'Módulos' }, loadComponent: () => import('./features/modules/modules-list.component').then(m => m.ModulesListComponent) },
      {
        path: 'configuracion',
        data: { title: 'Configuración' },
        loadComponent: () => import('./features/settings/settings.component').then(m => m.SettingsComponent),
        canActivate: [permissionGuard('configuracion.leer')]
      },
      {
        path: 'usuarios',
        data: { title: 'Usuarios' },
        loadComponent: () => import('./features/users/users-list.component').then(m => m.UsersListComponent),
        canActivate: [permissionGuard('usuario.leer')]
      },
      { path: '', pathMatch: 'full', redirectTo: 'dashboard' }
    ]
  },
  { path: '**', redirectTo: 'login' }
];
