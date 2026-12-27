export type ImeMode = 'kana' | 'direct' | 'unknown';
export interface ImeStatus {
  readonly mode: ImeMode;
  readonly profile: string | null;
}

export const unavailableImeStatus: ImeStatus = { mode: 'unknown', profile: null };

interface ImeProcess {
  kill(): void;
  onStdout(callback: (line: string) => void): void;
  onExit(callback: () => void): void;
}

export function parseImeStatus(line: string): ImeStatus | null {
  try {
    const status: unknown = JSON.parse(line);
    if (!status || typeof status !== 'object' || !('mode' in status) || !('profile' in status)) {
      return null;
    }
    const { mode, profile } = status;
    if (mode !== 'kana' && mode !== 'direct' && mode !== 'unknown') return null;
    if (profile === null) return { mode, profile };
    if (typeof profile !== 'string' || !profile.trim() || profile.length > 256) return null;
    return { mode, profile: profile.trim() };
  } catch {
    return null;
  }
}

export function startImeMonitor(
  onStatus: (status: ImeStatus) => void,
  spawn: (program: string, args: string[]) => Promise<ImeProcess>,
): () => void {
  let closed = false;
  let process: ImeProcess | undefined;

  void spawn('C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe', [
    '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
    '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Watch-ImeStatus.ps1"',
  ]).then(started => {
    if (closed) {
      started.kill();
      return;
    }
    process = started;
    started.onStdout(line => {
      const status = parseImeStatus(line);
      if (!closed && process === started && status !== null) onStatus(status);
    });
    started.onExit(() => {
      process = undefined;
      if (!closed) onStatus(unavailableImeStatus);
    });
  }).catch(() => {
    if (!closed) onStatus(unavailableImeStatus);
  });

  return () => {
    closed = true;
    process?.kill();
    process = undefined;
  };
}
