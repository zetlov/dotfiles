const leftCenter = { name: 'left-center', label: 'Left + center' } as const;
export const monitorProfiles = {
  three: [
    { name: 'all', label: '3 displays' },
    leftCenter,
    { name: 'right-only', label: 'Right only' },
  ],
  four: [
    { name: 'all', label: '4 displays' },
    { name: 'center-only', label: 'Center only' },
    { name: 'left-only', label: 'Left only' },
    leftCenter,
  ],
} as const;

type MonitorLayout = keyof typeof monitorProfiles;
export type MonitorProfileName = (typeof monitorProfiles)[MonitorLayout][number]['name'];
export interface MonitorProfileStatus {
  readonly layout: MonitorLayout;
  readonly current: MonitorProfileName | null;
}

type ExecuteMonitorProfileCommand = (
  program: string,
  args: readonly string[],
) => Promise<{ readonly code: number | null; readonly stdout?: string | Uint8Array }>;

const powershellPath =
  'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
const switchScriptPath =
  '$env:LOCALAPPDATA\\dotfiles\\monitor-profiles\\' +
  'Switch-MonitorProfile.ps1';

function createPowerShellCommand(command: string): {
  readonly program: string;
  readonly args: readonly string[];
} {
  return {
    program: powershellPath,
    args: [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      command,
    ],
  };
}

function isMonitorProfileName(name: string): name is MonitorProfileName {
  return Object.values(monitorProfiles).some(profiles =>
    profiles.some(profile => profile.name === name),
  );
}

export function createMonitorProfileCommand(name: string): {
  readonly program: string;
  readonly args: readonly string[];
} {
  if (!isMonitorProfileName(name)) {
    throw new Error(`Unknown monitor profile: ${name}`);
  }
  return createPowerShellCommand(`& "${switchScriptPath}" -Name ${name}`);
}

export function createMonitorProfileProbeCommand(): {
  readonly program: string;
  readonly args: readonly string[];
} {
  return createPowerShellCommand(`& "${switchScriptPath}" -Status`);
}

export async function applyMonitorProfile(
  name: string,
  execute: ExecuteMonitorProfileCommand,
): Promise<void> {
  const command = createMonitorProfileCommand(name);
  const result = await execute(command.program, command.args);
  if (result.code !== 0) {
    throw new Error('Monitor profile switch failed');
  }
}

export async function probeMonitorProfiles(
  execute: ExecuteMonitorProfileCommand,
): Promise<MonitorProfileStatus | null> {
  const command = createMonitorProfileProbeCommand();
  try {
    const result = await execute(command.program, command.args);
    if (result.code !== 0 || typeof result.stdout !== 'string') return null;
    const { Layout: layout, Current: current }: { Layout?: unknown; Current?: unknown } =
      JSON.parse(result.stdout);
    if (layout !== 'three' && layout !== 'four') return null;
    const profiles = monitorProfiles[layout];
    return {
      layout,
      current: profiles.find(profile => profile.name === current)?.name ?? null,
    };
  } catch {
    return null;
  }
}
