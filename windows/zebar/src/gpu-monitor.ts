import { clampPercent } from './view-model';

export const NVIDIA_SMI_PROGRAM = 'C:\\Windows\\System32\\nvidia-smi.exe';
export const NVIDIA_SMI_ARGS = [
  '--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,power.limit',
  '--format=csv,noheader,nounits',
  '--id=0',
  '--loop-ms=2000',
] as const;

export interface GpuShellProcess {
  readonly kill: () => void;
  readonly onExit: (
    callback: (status: { exitCode: number | null; signal: number | null }) => void,
  ) => void;
  readonly onStderr: (callback: (line: string) => void) => void;
  readonly onStdout: (callback: (line: string) => void) => void;
}

export type SpawnGpuProcess = (
  program: string,
  args: readonly string[],
) => Promise<GpuShellProcess>;

export interface GpuMetrics {
  readonly usedMiB?: number | null;
  readonly totalMiB?: number | null;
  readonly watts?: number | null;
  readonly limit?: number | null;
  readonly temperature: number | null;
  readonly usage: number;
}

export function parseGpuMetrics(line: string): GpuMetrics | null {
  const normalized = line.trim();
  if (!normalized) return null;
  const engine = /^engine:(\d{1,3})$/.exec(normalized);
  if (engine) {
    const usage = Number(engine[1]);
    return usage <= 100 ? { usage, temperature: null } : null;
  }

  const fields = normalized.split(',').map(field => field.trim());
  if (![2, 6].includes(fields.length) || fields.slice(0, 2).some(field => field.length === 0)) return null;

  const usage = Number(fields[0]);
  const temperature = Number(fields[1]);
  if (
    !Number.isFinite(usage) || usage < 0 || usage > 100 ||
    !Number.isFinite(temperature) || temperature < 0 || temperature > 150
  ) return null;

  function optional(index: number) {
    const value = Number(fields[index]);
    return fields[index] && Number.isFinite(value) && value >= 0 ? value : null;
  }

  return {
    ...(fields.length === 6 ? {
      usedMiB: optional(2), totalMiB: optional(3), watts: optional(4), limit: optional(5),
    } : {}),
    usage: clampPercent(usage),
    temperature: Math.round(temperature),
  };
}

export function startGpuMonitor(
  onMetrics: (metrics: GpuMetrics | null) => void,
  spawn: SpawnGpuProcess,
  profile: 'desktop' | 'surface' = 'desktop',
): () => void {
  let stopped = false;
  let process: GpuShellProcess | undefined;

  const sampling = profile === 'surface'
    ? spawn('C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe', [
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
        '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Watch-GpuUsage.ps1"',
      ])
    : spawn(NVIDIA_SMI_PROGRAM, NVIDIA_SMI_ARGS);

  void sampling
    .then(startedProcess => {
      if (stopped) {
        startedProcess.kill();
        return;
      }

      process = startedProcess;
      startedProcess.onStdout(line => {
        const metrics = parseGpuMetrics(line);
        if (!stopped && (metrics !== null || line.trim() === 'engine:unavailable')) {
          onMetrics(metrics);
        }
      });
      startedProcess.onExit(() => {
        if (process === startedProcess) process = undefined;
        if (!stopped) onMetrics(null);
      });
    })
    .catch(() => {
      process = undefined;
      if (!stopped) onMetrics(null);
    });

  return () => {
    stopped = true;
    process?.kill();
    process = undefined;
  };
}
