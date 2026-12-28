import { Bell, RefreshCw, X } from 'lucide-solid';
import { createMemo, createSignal, For, onMount, Show } from 'solid-js';
import { render } from 'solid-js/web';
import { shellExec } from 'zebar';
import { program } from './controls-model';
import { notices, notificationArgs, type Notice } from './notifications-model';
import { notificationEvents } from './panel-link';
import { createPopup } from './popup';
import './panel.css';
import './notifications.css';

const date = new Intl.DateTimeFormat(undefined, {
  month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
});

function Panel() {
  const popup = createPopup(notificationEvents, payload => payload === 'ready');
  const [rows, setRows] = createSignal<Notice[]>([]);
  const [busy, setBusy] = createSignal(false);
  const [error, setError] = createSignal('');
  const [app, setApp] = createSignal('');
  const [confirm, setConfirm] = createSignal<Notice>();
  const apps = createMemo(() => [...new Set(rows().map(row => row.app))].sort());
  const visible = createMemo(() => rows().filter(row => !app() || app() === row.app));

  function filter(value: string) {
    setApp(value);
    setConfirm(undefined);
  }

  async function run(target?: Notice) {
    if (busy()) return;
    setBusy(true);
    setError('');
    setConfirm(undefined);
    try {
      const result = await shellExec(program, notificationArgs(target?.id));
      if (result.code !== 0) throw new Error('Notification command failed');
      setRows(target ? rows().filter(row => row !== target) : notices(result.stdout));
      if (!apps().includes(app())) filter('');
    } catch {
      setError(target ? 'Could not dismiss. Refresh and try again.' :
        'Cannot load notifications. Check Windows notification access and retry.');
    } finally {
      setBusy(false);
    }
  }

  onMount(() => void run());

  return <main class="notifications">
    <header><Bell size={17} /><h1>Notifications</h1>
      <button class="icon" aria-label="Refresh" disabled={busy()} onClick={() => void run()}>
        <RefreshCw size={15} />
      </button>
      <popup.Controls />
    </header>
    <nav>
      <select aria-label="Filter by app" value={app()} onChange={event => filter(event.currentTarget.value)}>
        <option value="">All apps</option>
        <For each={apps()}>{name => <option value={name}>{name}</option>}</For>
      </select>
      <small role="status">{busy() ? 'Syncing…' : visible().length + ' shown'}</small>
    </nav>
    <Show when={error() || popup.error()}>{message => <div role="alert">{message()}</div>}</Show>
    <div class="list">
      <Show when={!visible().length && !error()}>
        <p>{busy() ? 'Loading Windows notifications…' : 'No notifications'}</p>
      </Show>
      <For each={visible()}>{row =>
        <article>
          <div class="source">
            <strong class="truncate">{row.app}</strong>
            <time>{date.format(row.time)}</time>
            <button class="icon" aria-label="Dismiss" title="Dismiss from Windows" disabled={busy()}
              onClick={() => setConfirm(row)}><X size={14} /></button>
          </div>
          <details>
            <summary>{row.title}</summary>
            <div class="message">{row.body || 'No additional text'}</div>
          </details>
          <Show when={confirm() === row}>
            <div class="confirm">Dismiss from Windows?
              <button onClick={() => setConfirm(undefined)}>Cancel</button>
              <button onClick={() => void run(row)}>Remove</button>
            </div>
          </Show>
        </article>
      }</For>
    </div>
  </main>;
}

render(Panel, document.getElementById('root')!);
