import { createSignal, onCleanup, onMount } from 'solid-js';
import { currentWidget, shellExec } from 'zebar';
import { program } from './controls-model';
import { notices, notificationArgs, unseen, type Notice } from './notifications-model';
import { createInfoLink, notificationEvents } from './panel-link';

const key = 'zetshell.notifications.seenThrough';
const interval = 60_000;

export function createInbox() {
  const [count, setCount] = createSignal(0);
  const [failed, setFailed] = createSignal(false);
  let rows: Notice[] = [];
  let loading = false;
  const dismissed = new Set<number>();
  let lastRead = 0;
  let seenThrough = Date.now();
  let revision = 0;
  let delivered = '';
  let deliveredRevision = -1;
  let error = false;
  let disposed = false;
  const bar = currentWidget().tauriWindow;

  function markSeen() {
    if (!lastRead || error) return;
    seenThrough = Math.max(seenThrough, lastRead);
    setCount(unseen(rows, seenThrough));
    try {
      localStorage.setItem(key, String(seenThrough));
    } catch {
      console.warn('Notification visit time is session-only');
    }
  }

  async function refresh() {
    if (loading || disposed) return;
    const started = Date.now();
    loading = true;
    revision++;
    try {
      const result = await shellExec(program, notificationArgs());
      if (disposed) return;
      if (result.code !== 0) throw new Error('Notification access failed');
      rows = notices(result.stdout).filter(row => !dismissed.has(row.id));
      lastRead = started;
      error = false;
      setCount(unseen(rows, seenThrough));
    } catch {
      error = true;
      rows = [];
      setCount(0);
    } finally {
      dismissed.clear();
      loading = false;
      revision++;
    }
  }

  const toggle = createInfoLink('notifications', label => {
    if (delivered === label && deliveredRevision === revision) return 'ready';
    if (delivered !== label && Date.now() - lastRead > 15_000) void refresh();
    delivered = label;
    deliveredRevision = -1;
    return JSON.stringify({ rows, revision, loading, error });
  }, () => setFailed(true));

  onMount(() => {
    try {
      const stored = Number(localStorage.getItem(key));
      if (Number.isSafeInteger(stored) && stored > 0) seenThrough = Math.min(stored, seenThrough);
    } catch {
      console.warn('Notification visit time unavailable');
    }

    const listener = bar.listen<{ label: string; revision: number; action: string; id?: number }>(
      notificationEvents.action, ({ payload }) => {
        if (!delivered || payload?.label !== delivered) return;
        if (payload.action === 'seen' && payload.revision === revision) {
          deliveredRevision = revision;
          markSeen();
        }
        if (payload.action === 'refresh') void refresh();
        if (payload.action === 'dismissed' && typeof payload.id === 'number' && Number.isSafeInteger(payload.id)) {
          if (loading) dismissed.add(payload.id);
          rows = rows.filter(row => row.id !== payload.id);
          setCount(unseen(rows, seenThrough));
          revision++;
        }
      });
    void listener.catch(() => setFailed(true));
    void refresh();
    const timer = window.setInterval(() => void refresh(), interval);
    onCleanup(() => {
      disposed = true;
      window.clearInterval(timer);
      void listener.then(stop => stop()).catch(() => setFailed(true));
    });
  });

  return { count, failed, toggle: (button: HTMLElement) => {
    setFailed(false);
    delivered = '';
    return toggle(button);
  } };
}
