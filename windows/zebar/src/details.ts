import { clampPercent } from './view-model';

type Child = { readonly processName: string } | { readonly children: readonly Child[] };

export function appNames(children: readonly Child[]): string[] {
  return children.flatMap(child => 'children' in child
    ? appNames(child.children)
    : [child.processName.replace(/\.exe$/i, '')]);
}

export function weekDays(today: Date): Date[] {
  const monday = today.getDate() - (today.getDay() + 6) % 7;
  return Array.from({ length: 7 }, (_, day) =>
    new Date(today.getFullYear(), today.getMonth(), monday + day, 12));
}

export function formatRate(bytes?: number): string {
  if (bytes == null || !Number.isFinite(bytes) || bytes < 0) return '—';
  const power = Math.min(3, Math.floor(Math.log10(Math.max(1, bytes)) / 3));
  const value = bytes / 1000 ** power;
  return `${value.toFixed(power && value < 10 ? 1 : 0)} ${['B', 'kB', 'MB', 'GB'][power]}/s`;
}

export function appendSample(series: readonly number[], value?: number): readonly number[] {
  return value == null || !Number.isFinite(value)
    ? series
    : [...series.slice(-29), clampPercent(value)];
}

type Level = { readonly volume: number; readonly isMuted: boolean };

export function volumeChanged(previous?: Level, current?: Level): boolean {
  return !!previous && !!current &&
    (previous.volume !== current.volume || previous.isMuted !== current.isMuted);
}

export function brightnessChanged(previous: number | null, current: number | null): boolean {
  return previous !== null && current !== null && previous !== current;
}
