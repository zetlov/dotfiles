import { getAllWindows } from '@tauri-apps/api/window';
import { onCleanup, onMount } from 'solid-js';
import { currentWidget, startWidget } from 'zebar';
import type { Telemetry } from './system-model';
import type { Row } from './agents';
import { panelPlacement } from './panel-model';

export const events = {
  request: 'zetshell:request-agents',
  state: 'zetshell:agents',
  select: 'zetshell:select-agent',
  dismiss: 'zetshell:dismiss-agents',
};

export const systemEvents = {
  request: 'zetshell:request-system',
  state: 'zetshell:system',
  dismiss: 'zetshell:dismiss-system',
};

export const controlsEvents = {
  request: 'zetshell:request-controls',
  state: 'zetshell:controls',
  dismiss: 'zetshell:dismiss-controls',
};

export const notificationEvents = {
  request: 'zetshell:request-notifications',
  state: 'zetshell:notifications',
  dismiss: 'zetshell:dismiss-notifications',
  action: 'zetshell:notification-action',
};

export const todayEvents = {
  request: 'zetshell:request-today',
  state: 'zetshell:today',
  dismiss: 'zetshell:dismiss-today',
  refresh: 'zetshell:refresh-today',
};

export const mediaEvents = {
  request: 'zetshell:request-media',
  state: 'zetshell:media',
  dismiss: 'zetshell:dismiss-media',
};

const infoChannels = {
  system: systemEvents, controls: controlsEvents, notifications: notificationEvents,
  today: todayEvents, media: mediaEvents,
};
type PanelName = 'agents' | keyof typeof infoChannels;

export async function findWidget(name: PanelName | 'bar' | 'surface-bar') {
  const title = `Zebar - ${currentWidget().packId} / ${name}`;
  for (const candidate of await getAllWindows()) {
    if (candidate.label.startsWith('widget-') && await candidate.title() === title) {
      return candidate;
    }
  }
  return undefined;
}

export function createPanelLink(
  rows: () => readonly Row[],
  focus: (row: Row) => void,
  report: (message: string) => void,
) {
  let key = '';
  const failed = () => report('Agent panel unavailable');

  onMount(() => {
    const bar = currentWidget().tauriWindow;
    const request = bar.listen<string>(events.request, async ({ payload }) => {
      try {
        const panel = await findWidget('agents');
        if (!panel || panel.label !== payload) return;
        if (!key) key = crypto.randomUUID();
        await bar.emitTo(panel.label, events.state, { key, rows: rows() });
      } catch {
        failed();
      }
    });
    const select = bar.listen<{ key: string; id: string }>(events.select, ({ payload }) => {
      if (!key || payload?.key !== key) return;
      const row = rows().find(item => item.id === payload.id);
      key = '';
      if (row) focus(row);
      else report('Agent no longer available');
    });
    for (const listener of [request, select]) {
      void listener.catch(failed);
      onCleanup(() => { void listener.then(unlisten => unlisten()).catch(failed); });
    }
  });

  return makeToggle('agents', () => rows().length, failed, () => { key = ''; });
}

export function createInfoLink(
  name: keyof typeof infoChannels, snapshot: (label: string) => Telemetry | string, failed: () => void,
) {
  const channel = infoChannels[name];
  onMount(() => {
    const bar = currentWidget().tauriWindow;
    const listener = bar.listen<string>(channel.request, async ({ payload }) => {
      try {
        const panel = await findWidget(name);
        if (panel && panel.label === payload) {
          await bar.emitTo(panel.label, channel.state, snapshot(panel.label));
        }
      } catch {
        failed();
      }
    });
    void listener.catch(failed);
    onCleanup(() => { void listener.then(stop => stop()).catch(failed); });
  });
  return makeToggle(name, () => 5, failed);
}

function makeToggle(
  name: PanelName, count: () => number, failed: () => void, reset?: () => void,
) {
  let opening = false;
  const dismiss = { agents: events, ...infoChannels }[name].dismiss;
  return async (button: HTMLElement) => {
    if (opening) return;
    opening = true;
    try {
      const existing = await findWidget(name);
      reset?.();
      if (existing) {
        await existing.emitTo(existing.label, dismiss);
        return;
      }
      const bounds = button.getBoundingClientRect();
      const display = document.querySelector<HTMLMetaElement>('meta[name="surface-monitor"]')?.content;
      const placement = panelPlacement(
        bounds.x + bounds.width / 2, innerWidth, screen.height, count(), display,
      );
      await startWidget(name, name === 'agents' ? placement : {
        ...placement, height: `${Math.min(570, screen.height - 64)}px`,
      });
    } catch {
      failed();
    } finally {
      opening = false;
    }
  };
}
