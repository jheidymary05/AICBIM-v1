import { newId } from '../ui/id';

const DEVICE_KEY = 'aicbim.deviceId';

export function deviceId(): string {
  try {
    const existing = localStorage.getItem(DEVICE_KEY);
    if (existing) return existing;
    const created = newId();
    localStorage.setItem(DEVICE_KEY, created);
    return created;
  } catch {
    return newId();
  }
}
