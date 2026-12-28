import { valid, type Row } from './agents';

export type Filter = 'all' | 'working' | 'blocked' | 'done';

export function groupsFor(rows: readonly Row[], filter: Filter) {
  const visible = rows.filter(row => filter === 'all' || row.status === filter);
  return [...new Set(visible.map(row => row.project))].map(project => {
    const members = visible.filter(row => row.project === project);
    const running = members.filter(row => row.status === 'working');
    return {
      project,
      rows: members,
      workingSince: running.length ? Math.min(...running.map(row => row.since)) : null,
    };
  });
}

export function panelPlacement(x: number, width: number, height: number, count: number, display?: string) {
  const size = Math.min(420, width - 16);
  const left = Math.max(8, Math.min(width - size - 8, Math.round(x - size / 2)));
  const frame = Math.min(540, height - 64, Math.max(264, 146 + count * 83));
  return {
    anchor: 'top_left' as const,
    offsetX: `${left}px`, offsetY: '48px',
    width: `${size}px`, height: `${frame}px`,
    monitorSelection: display ? { type: 'name' as const, match: display } : { type: 'primary' as const },
    dockToEdge: { enabled: false, edge: null, windowMargin: '0px' },
  };
}

export function parsePanelRows(value: unknown): Row[] | null {
  if (!Array.isArray(value) || !value.every(row =>
    valid(row) && 'since' in row && Number.isSafeInteger(row.since))) return null;
  return new Set(value.map(row => row.id)).size === value.length ? value : null;
}
