export type ImeStatus = 'kana' | 'direct' | 'unknown';

interface ImeProcess {
  kill(): void;
  onStdout(callback: (line: string) => void): void;
  onExit(callback: () => void): void;
}

export function parseImeStatus(line: string): ImeStatus | null {
  const status = line.trim();
  return status === 'kana' || status === 'direct' || status === 'unknown' ? status : null;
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
      if (!closed) onStatus('unknown');
    });
  }).catch(() => {
    if (!closed) onStatus('unknown');
  });

  return () => {
    closed = true;
    process?.kill();
    process = undefined;
  };
}
