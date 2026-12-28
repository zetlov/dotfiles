import { createSignal, onCleanup, onMount } from 'solid-js';
import { currentWidget, shellExec } from 'zebar';
import { bridgeProgram } from './agents';
import { createInfoLink, todayEvents } from './panel-link';
import { agenda, clock, nextEvent, todayArgs, type Agenda } from './today-model';

export function createToday(profile: 'desktop' | 'surface') {
  const [data, setData] = createSignal<Agenda>();
  const [now, setNow] = createSignal(Date.now());
  const [failed, setFailed] = createSignal(false);
  let loading = false;
  let queued = false;
  let stamp = 0;
  let snapshot = '';
  function publish() {
    snapshot = JSON.stringify({ profile, loading, stamp, data: data() });
  }
  const toggle = createInfoLink('today', () => snapshot, () => setFailed(true));
  async function refresh() {
    if (loading) { queued = true; return; }
    loading = true;
    publish();
    try {
      const result = await shellExec(bridgeProgram, todayArgs(profile));
      if (result.code !== 0) throw new Error('Today unavailable');
      setData(agenda(result.stdout));
    } catch {
      setData({ google: 'error', todoist: 'error', events: [], tasks: [] });
    } finally {
      stamp = Date.now();
      loading = false;
      publish();
      if (queued) { queued = false; void refresh(); }
    }
  }
  onMount(() => {
    const listener = currentWidget().tauriWindow.listen(todayEvents.refresh, () => void refresh());
    void listener.catch(() => setFailed(true));
    void refresh();
    const timer = window.setInterval(() => {
      setNow(Date.now());
      if (!loading && Date.now() - stamp >= 300000) void refresh();
    }, 15000);
    onCleanup(() => {
      window.clearInterval(timer);
      void listener.then(stop => stop()).catch(() => setFailed(true));
    });
  });
  const label = () => {
    const value = data();
    if (!value) return '';
    const next = nextEvent(value.events, now());
    return [value.todoist === 'ok' ? value.tasks.length + ' tasks' : '',
      next ? clock(next.start) + ' ' + next.title : ''].filter(Boolean).join(' · ');
  };
  return { toggle, label, hint: () => failed() ? 'Panel unavailable · retry' :
    (label() || 'Today') + ' · Right-click for this week' };
}
