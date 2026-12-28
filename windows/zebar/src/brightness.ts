import { program } from './controls-model';
import type { GpuShellProcess, SpawnGpuProcess } from './gpu-monitor';

const prefix = ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command'];
const dist = '$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist';

function validLevel(value: unknown): value is number {
  return typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= 100;
}

export function brightnessArgs(level: number) {
  if (!validLevel(level)) throw new Error('Invalid brightness');
  return [...prefix, `& "${dist}\\Set-Brightness.ps1" -Level ${level}`];
}

export function parseControls(payload: unknown): { network: string; brightness: number | null } | null {
  if (typeof payload !== 'string') return null;
  try {
    const data = JSON.parse(payload);
    if (typeof data?.network !== 'string' || typeof data.surface !== 'boolean') return null;
    return {
      network: data.network,
      brightness: data.surface && validLevel(data.brightness) ? data.brightness : null,
    };
  } catch {
    return null;
  }
}

export function startBrightnessWatch(
  onChange: (level: number | null) => void,
  spawn: SpawnGpuProcess,
) {
  let child: GpuShellProcess | undefined;
  let stopped = false;
  void spawn(program, [...prefix, `& "${dist}\\Watch-Brightness.ps1"`]).then(process => {
    if (stopped) return process.kill();
    child = process;
    process.onStdout(line => {
      if (stopped || child !== process) return;
      const sample = /^brightness:(100|[1-9]?[0-9]|unavailable)$/.exec(line.trim());
      if (sample) onChange(sample[1] === 'unavailable' ? null : Number(sample[1]));
    });
    process.onExit(() => {
      child = undefined;
      if (!stopped) onChange(null);
    });
  }).catch(() => {
    if (!stopped) onChange(null);
  });

  return () => {
    stopped = true;
    child?.kill();
    child = undefined;
  };
}
