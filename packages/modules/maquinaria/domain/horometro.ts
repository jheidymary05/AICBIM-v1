export interface HorometroParte {
  inicial: number;
  final: number;
}

export function calculateHorasParte(parte: HorometroParte): number {
  if (!Number.isFinite(parte.inicial) || !Number.isFinite(parte.final)) {
    throw new Error('Horómetro no válido.');
  }
  if (parte.inicial < 0 || parte.final < 0) throw new Error('Horómetro no puede ser negativo.');
  if (parte.final < parte.inicial) throw new Error('Horómetro final no puede ser menor al inicial.');
  return Math.round((parte.final - parte.inicial) * 100) / 100;
}

export interface MaintenanceInput {
  lecturaActual: number;
  intervaloHoras: number;
  ultimoMantenimientoHoras: number;
  alertaHoras?: number;
}

export interface MaintenanceStatus {
  horasDesdeMantenimiento: number;
  proximoMantenimientoEn: number;
  restantes: number;
  alerta: boolean;
  vencido: boolean;
}

export function evaluateMaintenance(input: MaintenanceInput): MaintenanceStatus {
  if (!Number.isFinite(input.lecturaActual) || input.lecturaActual < 0) throw new Error('Lectura no válida.');
  if (!Number.isFinite(input.intervaloHoras) || input.intervaloHoras <= 0) throw new Error('Intervalo no válido.');
  if (!Number.isFinite(input.ultimoMantenimientoHoras) || input.ultimoMantenimientoHoras < 0) {
    throw new Error('Último mantenimiento no válido.');
  }
  const alertaHoras = input.alertaHoras ?? 20;
  const horasDesdeMantenimiento = Math.max(input.lecturaActual - input.ultimoMantenimientoHoras, 0);
  const proximoMantenimientoEn = input.ultimoMantenimientoHoras + input.intervaloHoras;
  const restantes = Math.round((proximoMantenimientoEn - input.lecturaActual) * 100) / 100;
  return {
    horasDesdeMantenimiento: Math.round(horasDesdeMantenimiento * 100) / 100,
    proximoMantenimientoEn,
    restantes,
    alerta: restantes <= alertaHoras,
    vencido: restantes <= 0
  };
}
