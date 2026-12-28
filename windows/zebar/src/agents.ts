export const bridgeProgram = 'C:\\Windows\\System32\\wsl.exe';
export const bridgeArgs = (profile: 'desktop' | 'surface') => [
  '-d', profile === 'surface' ? 'alarm' : 'archlinux', '--cd', '~', '--exec', '/usr/bin/python3', '-I',
  'dotfiles/windows/zebar/agents.py',
];

export const labels = {
  blocked: 'Needs attention', working: 'Working', done: 'Done', idle: 'Idle', unknown: 'Unknown',
};
export type Tool = 'codex' | 'claude';
export interface Agent {
  readonly tool: Tool;
  readonly id: string;
  readonly status: keyof typeof labels;
  readonly project: string;
  readonly session: string;
  readonly workspace: string;
  readonly seq: number;
}
export type Row = Agent & { readonly since: number };

export function valid(item: unknown): item is Agent {
  if (!item || typeof item !== 'object') return false;
  const a = item as Partial<Agent>;
  return (a.tool === 'codex' || a.tool === 'claude') &&
    typeof a.id === 'string' && /^[a-f0-9]{32}$/.test(a.id) &&
    typeof a.status === 'string' && Object.hasOwn(labels, a.status) &&
    Number.isSafeInteger(a.seq) &&
    [a.project, a.workspace, a.session].every(value =>
      typeof value === 'string' && /^[^/\x00-\x1f]{1,128}$/u.test(value));
}

export function parseSnapshot(line: string): Agent[] | null {
  try {
    const data: unknown = JSON.parse(line);
    return Array.isArray(data) && data.every(valid) ? data : null;
  } catch {
    return null;
  }
}

export function reconcile(previous: readonly Row[], agents: readonly Agent[], now: number) {
  const old = new Map(previous.map(row => [row.id, row]));
  const order = Object.keys(labels);
  const rows = agents.map(agent => {
    const prior = old.get(agent.id);
    return { ...agent, since: prior?.status === agent.status ? prior.since : now };
  }).sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status) || b.since - a.since);
  const notices = rows.filter(row => old.has(row.id) && old.get(row.id)?.status !== row.status &&
    (row.status === 'blocked' || row.status === 'done'));
  return { rows, notices };
}

export function elapsed(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
}
