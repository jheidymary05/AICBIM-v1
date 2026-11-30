/** Identificador UUID v7 generado en el dispositivo, ordenable por tiempo. */
export function newId(): string {
  const bytes = new Uint8Array(16);
  let timestamp = Date.now();
  for (let i = 5; i >= 0; i -= 1) {
    bytes[i] = timestamp % 256;
    timestamp = Math.floor(timestamp / 256);
  }

  fillRandom(bytes.subarray(6));
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;

  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function fillRandom(target: Uint8Array<ArrayBuffer>): void {
  const cryptoApi = typeof globalThis !== 'undefined' ? globalThis.crypto : undefined;
  if (cryptoApi && typeof cryptoApi.getRandomValues === 'function') {
    cryptoApi.getRandomValues(target);
    return;
  }
  for (let i = 0; i < target.length; i += 1) target[i] = Math.floor(Math.random() * 256);
}
