export type Radio = 'Bluetooth' | 'WiFi';
export type RadioState = 'On' | 'Off' | 'Disabled' | 'Unknown';
export type Action = 'Status' | 'Output' | 'SoundSettings' | `${Radio}${'On' | 'Off' | 'Settings'}`;
export const program = 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';

export function canSelect(id: string): boolean {
  return /^\{0\.0\.0\.00000000\}\.\{[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}\}$/i.test(id);
}

export function controlArgs(action: Action, id = '') {
  if (action === 'Output' && !canSelect(id)) throw new Error('Invalid playback device');
  const device = action === 'Output' ? ` -Device "${id}"` : '';
  return [
    '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
    '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Control-Desktop.ps1"' +
      ` -Action ${action}${device}`,
  ];
}

export function nextRadioAction(kind: Radio, state: RadioState): Action | null {
  if (state === 'On') return `${kind}Off`;
  if (state === 'Off') return `${kind}On`;
  return null;
}

export function parseRadios(text: string): Record<Radio, RadioState> | null {
  try {
    const value = JSON.parse(text);
    const states = ['On', 'Off', 'Disabled', 'Unknown'];
    return states.includes(value?.WiFi) && states.includes(value?.Bluetooth) ? value : null;
  } catch {
    return null;
  }
}
