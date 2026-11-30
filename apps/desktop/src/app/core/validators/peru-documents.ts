/**
 * Validación de documentos peruanos.
 * - RUC: 11 dígitos, con dígito verificador (algoritmo módulo 11 de SUNAT).
 * - DNI: 8 dígitos.
 * La base de datos aplica la misma regla (función is_valid_ruc), así que
 * esto es solo para avisar al usuario antes de enviar el formulario.
 */
export function isValidRuc(value: string | null | undefined): boolean {
  if (!value || !/^\d{11}$/.test(value)) return false;
  const weights = [5, 4, 3, 2, 7, 6, 5, 4, 3, 2];
  const sum = weights.reduce((acc, w, i) => acc + Number(value[i]) * w, 0);
  let check = 11 - (sum % 11);
  if (check === 10) check = 0;
  if (check === 11) check = 1;
  return check === Number(value[10]);
}

export function isValidDni(value: string | null | undefined): boolean {
  return !!value && /^\d{8}$/.test(value);
}

export function isValidEmail(value: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(value);
}

export function onlyDigits(value: string, maxLength: number): string {
  return value.replace(/\D/g, '').slice(0, maxLength);
}
