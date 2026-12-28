import type { GpuMetrics } from './gpu-monitor';

export interface Telemetry {
  cpu: number | null;
  cores: number | null;
  threads: number | null;
  gpu: GpuMetrics | null;
  ram: number | null;
  used: number | null;
  total: number | null;
  cpuHistory: readonly number[];
  gpuHistory: readonly number[];
  ramHistory: readonly number[];
}

interface ProcessRow {
  name: string;
  pid: number;
  cpu: number;
  bytes: number;
}

export function parseProcesses(text: string): ProcessRow[] | null {
  try {
    const rows: unknown = JSON.parse(text);
    return Array.isArray(rows) && rows.length <= 10 && rows.every(row =>
      row && typeof row.name === 'string' && row.name.length > 0 && row.name.length <= 256 &&
      Number.isSafeInteger(row.pid) && row.pid > 0 &&
      Number.isFinite(row.cpu) && row.cpu >= 0 && row.cpu <= 100 &&
      Number.isSafeInteger(row.bytes) && row.bytes >= 0) ? rows : null;
  } catch {
    return null;
  }
}

export function topProcesses(rows: readonly ProcessRow[], by: 'cpu' | 'bytes') {
  return [...rows].sort((a, b) => b[by] - a[by]).slice(0, 5);
}

export function gib(bytes?: number | null) {
  return bytes == null ? '—' : (bytes / 2 ** 30).toFixed(1);
}

export function chartPath(history: readonly number[]) {
  const samples = history.slice(-30);
  return samples.map((v, index) =>
    `${index ? 'L' : 'M'}${(30 - samples.length + index) * 10} ${100 - v}`).join(' ');
}

export function isTelemetry(data: unknown): data is Telemetry {
  if (!data || typeof data !== 'object') return false;
  const t = data as Telemetry;
  const valid = (n: unknown) => n === null || (typeof n === 'number' && Number.isFinite(n) && n >= 0);
  return [t.cpu, t.ram, t.used, t.total, t.cores, t.threads].every(valid) &&
    (t.gpu === null || (!!t.gpu && Number.isFinite(t.gpu.usage)
      && t.gpu.usage >= 0 && t.gpu.usage <= 100 && valid(t.gpu.temperature)
      && [t.gpu.usedMiB, t.gpu.totalMiB, t.gpu.watts, t.gpu.limit].every(n => n === undefined || valid(n)))) &&
    [t.cpuHistory, t.gpuHistory, t.ramHistory].every(values => Array.isArray(values) &&
      values.length <= 30 && values.every(n => Number.isFinite(n) && n >= 0 && n <= 100));
}
