import { Bot, Layers3, Sparkles } from 'lucide-solid';
import { createMemo, createSignal, For, Show } from 'solid-js';
import { render } from 'solid-js/web';
import { currentWidget } from 'zebar';
import { elapsed, labels, type Row } from './agents';
import { createPopup } from './popup';
import { events } from './panel-link';
import { groupsFor, parsePanelRows, type Filter } from './panel-model';
import './panel.css';

const tabs = [
  ['all', 'All'], ['blocked', 'Attention'], ['working', 'Working'], ['done', 'Done'],
] as const;

function Panel() {
  const panel = currentWidget();
  const [rows, setRows] = createSignal<Row[]>([]);
  const [filter, setFilter] = createSignal<Filter>('all');
  const [session, setSession] = createSignal('');
  const [ready, setReady] = createSignal(false);
  const sessions = createMemo(() => [...new Set(rows().map(row => row.session))]);
  const scoped = createMemo(() => rows().filter(row => !session() || row.session === session()));
  const groups = createMemo(() => groupsFor(scoped(), filter()));
  let key = '';
  let lastData = '';

  const popup = createPopup(events, receive);
  const { time, error, setError, close } = popup;

  async function select(id: string) {
    if (!key || !popup.owner() || popup.closing()) return;
    try {
      await panel.tauriWindow.emitTo(popup.owner(), events.select, { id, key });
      await close();
    } catch {
      setError('Could not contact the bar');
    }
  }

  function receive(payload: { key: string; rows: unknown }) {
    if (!payload || typeof payload.key !== 'string') return false;
    const next = parsePanelRows(payload.rows);
    if (!next) return false;
    key = payload.key;
    setReady(true);
    const data = JSON.stringify(next);
    if (data === lastData) return true;
    lastData = data;
    setRows(next);
    if (!sessions().includes(session())) setSession('');
    return true;
  }

  return <main>
    <header>
      <Layers3 size={17} />
      <h1>Agents</h1>
      <select aria-label="Session" value={session()} onChange={e => setSession(e.currentTarget.value)}>
        <option value="">All sessions</option>
        <For each={sessions()}>{name => <option>{name}</option>}</For>
      </select>
      <popup.Controls />
    </header>
    <nav aria-label="Agent status">
      <For each={tabs}>{([status, title]) => (
        <button aria-pressed={filter() === status} onClick={() => setFilter(status)}>
          {title} <b>{scoped().filter(row => status === 'all' || row.status === status).length}</b>
        </button>
      )}</For>
    </nav>
    <div class="list">
      <Show when={ready() && !error()} fallback={<p>{error() || 'Connecting…'}</p>}>
        <For each={groups().map(group => group.project)} fallback={<p>No matching agents</p>}>
          {project => {
            const group = () => groups().find(item => item.project === project);
            return <section>
              <h2>
                <span class="truncate" title={project}>{project}</span>
                <Show when={group()?.workingSince}>{since =>
                  <small title="Longest current working state">Active {elapsed(time() - since())}</small>
                }</Show>
              </h2>
              <For each={group()?.rows.map(row => row.id)}>{id => {
                const row = () => rows().find(item => item.id === id);
                return <Show when={row()}>{item =>
                  <button class={`row ${item().status}`} onClick={() => void select(id)}>
                    {item().tool === 'codex' ? <Bot size={17} /> : <Sparkles size={16} />}
                    <span class="copy">
                      {item().tool === 'codex' ? 'Codex' : 'Claude'}
                      <small class="truncate" title={item().session}>
                        {item().session} · WS {item().workspace}
                      </small>
                    </span>
                    <span class="status">{labels[item().status]}</span>
                    <time>{elapsed(time() - item().since)}</time>
                  </button>
                }</Show>;
              }}</For>
            </section>;
          }}
        </For>
      </Show>
    </div>
  </main>;
}

render(Panel, document.getElementById('root')!);
