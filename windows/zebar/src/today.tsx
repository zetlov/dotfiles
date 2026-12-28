import { CalendarDays, ChevronLeft, ChevronRight, Circle, RefreshCw } from 'lucide-solid';
import { createMemo, createSignal, For, Show } from 'solid-js';
import { render } from 'solid-js/web';
import { currentWidget, shellExec } from 'zebar';
import { bridgeProgram } from './agents';
import { program } from './controls-model';
import { todayEvents } from './panel-link';
import { createPopup } from './popup';
import { agenda, clock, dayKey, monthGrid, nextEvent, onDay, shiftMonth, todayArgs,
  type Agenda, type Task } from './today-model';
import './panel.css';
import './today.css';

function Panel() {
  const [data, setData] = createSignal<Agenda>();
  const [loading, setLoading] = createSignal(true);
  const [selected, select] = createSignal<string>();
  const [error, setError] = createSignal('');
  const [confirm, setConfirm] = createSignal<Task>();
  const [pending, setPending] = createSignal(false);
  let profile: 'desktop' | 'surface';
  let last = '';
  const popup = createPopup<string>(todayEvents, text => {
    if (last === text) return true;
    try {
      const value = JSON.parse(text);
      if (!['desktop', 'surface'].includes(value.profile)) return false;
      profile = value.profile;
      if (value.data) setData(agenda(JSON.stringify(value.data)));
      setLoading(value.loading);
      last = text;
      return true;
    } catch {
      return false;
    }
  });
  const today = createMemo(() => dayKey(popup.time()));
  const day = () => selected() ?? today();
  const month = () => day().slice(0, 7);
  const grid = createMemo(() => monthGrid(day()));
  const events = createMemo(() => data()?.events.filter(e => onDay(e, day())) ?? []);
  const next = createMemo(() => nextEvent(data()?.events ?? [], popup.time()));
  const offset = () => next() ? Math.ceil((next()!.start - popup.time()) / 60000) : 0;

  async function refresh() {
    setError('');
    try {
      await currentWidget().tauriWindow.emitTo(popup.owner(), todayEvents.refresh);
    } catch {
      setError('Refresh failed. Reopen Today.');
    }
  }

  async function taskAction(task: Task, complete: boolean) {
    if (pending() || !data()?.tasks.includes(task)) return;
    setConfirm(undefined);
    setPending(true);
    setError('');
    try {
      const result = complete
        ? await shellExec(bridgeProgram, [...todayArgs(profile), 'close', task.id])
        : await shellExec(program, ['-NoProfile', '-NonInteractive', '-Command',
          'Start-Process "todoist://task?id=' + task.id + '"']);
      if (result.code !== 0) throw new Error('Task action failed');
      if (complete) {
        setData(value => value && { ...value, tasks: value.tasks.filter(t => t !== task) });
        await refresh();
      }
    } catch {
      setError('Check Todoist before retrying.');
    } finally {
      setPending(false);
    }
  }

  return <main class="today">
    <header><CalendarDays size={17} /><h1>Today</h1>
      <button class="icon" aria-label="Refresh" disabled={loading() || pending()} onClick={refresh}>
        <RefreshCw size={15} />
      </button>
      <popup.Controls />
    </header>
    <Show when={next()}>{item =>
      <div class="upcoming"><b>In {offset()} min</b><span class="truncate">{clock(item().start)} · {item().title}</span></div>
    }</Show>
    <nav>
      <button aria-label="Previous month" disabled={month() <= shiftMonth(today(), -1).slice(0, 7)}
        onClick={() => select(shiftMonth(day(), -1))}><ChevronLeft size={16} /></button>
      <button onClick={() => select(undefined)} title="Return to today">{month()}</button>
      <button aria-label="Next month" disabled={month() >= shiftMonth(today(), 1).slice(0, 7)}
        onClick={() => select(shiftMonth(day(), 1))}><ChevronRight size={16} /></button>
    </nav>
    <div class="month">
      <For each={['Mo','Tu','We','Th','Fr','Sa','Su']}>{name => <small>{name}</small>}</For>
      <For each={grid()}>{date =>
        <button disabled={!date.startsWith(month())} aria-label={date} aria-pressed={date === day()}
          classList={{ current: date === today(), booked: data()?.events.some(e => onDay(e, date)) }}
          onClick={() => select(date)}>{Number(date.slice(-2))}</button>
      }</For>
    </div>
    <div role="status">{error() || popup.error() || (loading() ? 'Syncing…' : '')}</div>
    <div class="list">
      <Show when={data()}>{value => <>
        <section>
          <h2>Google Calendar <small>{day()}</small></h2>
          <Show when={value().google === 'ok'} fallback={<Note status={value().google} />}>
            <For each={events()} fallback={<small>No events</small>}>{item =>
              <div class="entry"><time>{item.allDay ? 'All day' :
                dayKey(item.start) === day() ? clock(item.start) : 'Ongoing'}</time>{item.title}</div>
            }</For>
          </Show>
        </section>
        <section>
          <h2>Todoist <small>Today &amp; overdue · {value().tasks.length}</small></h2>
          <Show when={value().todoist === 'ok'} fallback={<Note status={value().todoist} />}>
            <For each={value().tasks} fallback={<small>All caught up</small>}>{task => <>
              <div class="entry">
                <button class="icon" aria-label="Complete task" disabled={pending() || loading()}
                  onClick={() => setConfirm(task)}><Circle size={14} /></button>
                <button class="task" disabled={pending()} title="Open in Todoist"
                  onClick={() => void taskAction(task, false)}>{task.title}</button>
                <Show when={task.due < today()}><small class="late">{task.due.slice(5)}</small></Show>
              </div>
              <Show when={confirm() === task}>
                <div class="verify">Complete in Todoist?
                  <button onClick={() => setConfirm(undefined)}>Cancel</button>
                  <button onClick={() => void taskAction(task, true)}>Complete</button>
                </div>
              </Show>
            </>}</For>
          </Show>
        </section>
      </>}</Show>
    </div>
  </main>;
}

function Note(props: { status: string }) {
  return <small>{props.status === 'setup' ? 'Connect in WSL · mise run today:setup' :
    'Unavailable. Check connection and credentials.'}</small>;
}

render(Panel, document.getElementById('root')!);
