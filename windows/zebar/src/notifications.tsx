import { Bell, RefreshCw, X } from 'lucide-solid';
import { createMemo, createSignal, For, Show } from 'solid-js';
import { render } from 'solid-js/web';
import { currentWidget, shellExec } from 'zebar';
import { program } from './controls-model';
import { mergeNotices, notices, notificationArgs, type Notice } from './notifications-model';
import { notificationEvents } from './panel-link';
import { createPopup } from './popup';
import './panel.css';
import './notifications.css';

const date = new Intl.DateTimeFormat(undefined, {
  month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
});

function Panel() {

  const [rows, setRows] = createSignal<Notice[]>([]);
  const [syncing, setSyncing] = createSignal(true);
  const [removing, setRemoving] = createSignal(false);
  const busy = () => removing() || syncing();
  const [error, setError] = createSignal('');
  const [app, setApp] = createSignal('');
  const [confirm, setConfirm] = createSignal<Notice>();
  const apps = createMemo(() => [...new Set(rows().map(row => row.app))].sort());
  const visible = createMemo(() => rows().filter(row => !app() || app() === row.app));

  function filter(value: string) {
    setApp(value);
    setConfirm(undefined);
  }

  const panel = currentWidget();
  let revision = -1;
  const popup = createPopup<string>(notificationEvents, text => {
    if (text === 'ready') return true;
    try {
      const packet = JSON.parse(text);
      if (!Number.isSafeInteger(packet.revision)) return false;
      if (packet.revision < revision) return true;
      const next = mergeNotices(rows(), notices(JSON.stringify(packet.rows)));
      revision = packet.revision;
      setRows(next);
      if (confirm() && !next.includes(confirm()!)) setConfirm(undefined);
      if (app() && !apps().includes(app())) filter('');
      setSyncing(packet.loading);
      setError(packet.error ? 'Cannot load notifications. Check Windows notification access and retry.' : '');
      void notify('seen');
      return true;
    } catch {
      setError('Invalid notification response.');
      return false;
    }
  });

  async function notify(action: 'seen' | 'refresh' | 'dismissed', id?: number) {
    try {
      await panel.tauriWindow.emitTo(popup.owner(), notificationEvents.action,
        { action, label: panel.id, revision, id });
    } catch {
      setError('Bar connection failed. Reopen notifications.');
    }
  }

  async function dismiss(target: Notice) {
    if (removing() || !rows().includes(target)) return;
    setRemoving(true);
    setConfirm(undefined);
    try {
      const result = await shellExec(program, notificationArgs(target.id));
      if (result.code !== 0) throw new Error('Notification command failed');
      setRows(rows().filter(row => row !== target));
      if (!apps().includes(app())) filter('');
      await notify('dismissed', target.id);
    } catch {
      setError('Could not dismiss. Refresh and try again.');
    } finally {
      setRemoving(false);
    }
  }

  return <main class="notifications">
    <header><Bell size={17} /><h1>Notifications</h1>
      <button class="icon" aria-label="Refresh" disabled={busy()} onClick={() => void notify('refresh')}>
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
            <button class="icon" aria-label="Dismiss" title="Dismiss from Windows" disabled={removing()}
              onClick={() => setConfirm(row)}><X size={14} /></button>
          </div>
          <details>
            <summary>{row.title}</summary>
            <div class="message">{row.body || 'No additional text'}</div>
          </details>
          <Show when={confirm() === row}>
            <div class="confirm">Dismiss from Windows?
              <button onClick={() => setConfirm(undefined)}>Cancel</button>
              <button disabled={removing()} onClick={() => void dismiss(row)}>Remove</button>
            </div>
          </Show>
        </article>
      }</For>
    </div>
  </main>;
}

render(Panel, document.getElementById('root')!);
