export type Notice = { id: number; time: number; app: string; title: string; body: string };

function validId(id: number) {
  return Number.isInteger(id) && id >= 0 && id <= 0xffffffff;
}

export function notificationArgs(id?: number) {
  if (id !== undefined && !validId(id)) throw new Error('Invalid notification ID');
  return [
    '-Mta', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
    '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Notifications.ps1"' +
      (id === undefined ? '' : ' -Dismiss ' + id),
  ];
}

export function notices(text: string): Notice[] {
  const rows: unknown = JSON.parse(text);
  if (!Array.isArray(rows) || rows.length > 200 || !rows.every(row =>
    validId(row?.id) && Number.isSafeInteger(row.time) && row.time >= 0 &&
    row.time <= 8640000000000000 && typeof row.app === 'string' &&
    typeof row.title === 'string' && typeof row.body === 'string')) {
    throw new Error('Invalid notification list');
  }
  return rows.sort((a, b) => b.time - a.time);
}
