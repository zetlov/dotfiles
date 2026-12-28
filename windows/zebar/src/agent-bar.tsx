import { invoke } from '@tauri-apps/api/core';
import { createPanelLink } from './panel-link';
import { Bot, ChevronDown, Sparkles } from 'lucide-solid';
import { createSignal, For, onCleanup, onMount, Show } from 'solid-js';
import { shellSpawn, type GlazeWmOutput } from 'zebar';
import { bridgeArgs, bridgeProgram, elapsed, labels, parseSnapshot, reconcile, type Row, type Tool } from './agents';
import './agent-bar.css';

const tools = ['codex', 'claude'] as const;
const names = { codex: 'Codex', claude: 'Claude' };

export function createAgentBar(wm: () => GlazeWmOutput | null | undefined, profile: 'desktop' | 'surface') {
  const [rows, setRows] = createSignal<Row[]>([]);
  const [preview, setPreview] = createSignal<string>();
  const [notice, setNotice] = createSignal<Row>();
  const [message, setMessage] = createSignal('');
  const [now, setNow] = createSignal(Date.now());
  let queue: Row[] = [];
  let process: Awaited<ReturnType<typeof shellSpawn<string>>> | undefined;
  let disposed = false;
  let retry: number | undefined;
  let expires = 0;
  let messageUntil = 0;
  let lastUpdate = 0;
  let waiting = false;
  let heartbeat = 0;

  // Zebar 3.3.1's Rust shell_write command expects pid. The JS wrapper sends processId.
  async function write(buffer: string) {
    const child = process;
    if (!child) return;
    try {
      await invoke('shell_write', { pid: child.processId, buffer });
    } catch {
      if (process === child) {
        waiting = false;
        report('Agent bridge unavailable');
        disconnect();
      }
    }
  }

  function report(text: string, duration = 3000) {
    messageUntil = Date.now() + duration;
    setMessage(text);
  }

  function tick() {
    const time = Date.now();
    setNow(time);
    if (time >= messageUntil) {
      waiting = false;
      setMessage('');
    }
    if (time - lastUpdate > 12000 && process) {
      disconnect();
    }
    if (process && time >= heartbeat) {
      heartbeat = time + 10000;
      void write('ping\n');
    }
    if (time >= expires && !preview() && !message()) {
      const [next, ...rest] = queue;
      queue = rest;
      setNotice(next);
      expires = next ? time + 4500 : 0;
    }
  }

  async function focusWindow(handle: number) {
    const glaze = wm();
    const target = glaze?.allWindows.find(win =>
      win.handle === handle && /^wezterm-gui(\.exe)?$/i.test(win.processName));
    if (handle < 0) return report('Agent no longer available');
    if (!glaze || !target || !/^[a-f\d-]{36}$/i.test(target.id)) {
      return report('Pane selected · WezTerm window unavailable');
    }
    try {
      await glaze.runCommand(`focus --container-id ${target.id}`);
      report('Pane selected', 1000);
    } catch {
      report('Pane selected · Windows focus failed');
    }
  }

  function receive(line: string) {
    const data = parseSnapshot(line);
    if (!data) {
      const match = /^\{"handle":\s*(-?\d+)\}$/.exec(line.trim());
      if (match && waiting) {
        waiting = false;
        void focusWindow(Number(match[1]));
      }
      return;
    }
    lastUpdate = Date.now();
    const update = reconcile(rows(), data, lastUpdate);
    const current = (row: Row) => update.rows.some(a => a.id === row.id && a.status === row.status);
    queue = [...queue.filter(current), ...update.notices]
      .sort((a, b) => Number(b.status === 'blocked') - Number(a.status === 'blocked'));
    const shown = notice();
    if (shown && !current(shown)) {
      expires = 0;
      setNotice(undefined);
    }
    setRows(update.rows);
    if (!rows().some(row => row.id === preview())) setPreview(undefined);
    tick();
  }

  function disconnect() {
    process = undefined;
    queue = [];
    setRows([]);
    setPreview(undefined);
    setNotice(undefined);
    if (!disposed && retry === undefined) retry = window.setTimeout(connect, 10000);
  }

  async function connect() {
    retry = undefined;
    try {
      const child = await shellSpawn(bridgeProgram, bridgeArgs(profile));
      if (disposed) return;
      process = child;
      lastUpdate = Date.now();
      child.onStdout(line => { if (process === child) receive(line); });
      child.onExit(() => { if (process === child) disconnect(); });
    } catch {
      disconnect();
    }
  }

  onMount(() => {
    void connect();
    const timer = window.setInterval(tick, 1000);
    onCleanup(() => {
      disposed = true;
      window.clearInterval(timer);
      window.clearTimeout(retry);
      void write('quit\n');
    });
  });

  function focus(row: Row) {
    if (!process || waiting) return;
    waiting = true;
    report('Selecting pane…', 8000);
    setNotice(undefined);
    setPreview(undefined);
    void write(row.id + '\n');
  }

  const detail = () => rows().find(row => row.id === preview()) ?? notice();
  function badge(tool: Tool) {
    const group = () => rows().filter(row => row.tool === tool);
    const selected = () => group().find(row => row.id === preview()) ?? group()[0];
    const open = () => setPreview(selected()?.id);
    const close = () => setPreview(undefined);
    function cycle(step: number) {
      const items = group();
      const index = (items.indexOf(selected()) + step + items.length) % items.length;
      setPreview(items[index]?.id);
    }
    return <Show when={selected()}>{row =>
      <button
        class={`agent-badge ${row().status}`}
        aria-label={`${names[tool]} · ${group().length} · ${labels[row().status]}`}
        onMouseEnter={open} onMouseLeave={close} onFocus={open} onBlur={close}
        onWheel={event => { event.preventDefault(); cycle(Math.sign(event.deltaY)); }}
        onKeyDown={event => {
          if (event.key === 'ArrowRight') cycle(1);
          if (event.key === 'ArrowLeft') cycle(-1);
        }}
        onClick={() => focus(row())}
      >
        {tool === 'codex' ? <Bot size={15} /> : <Sparkles size={14} />}
        {group().length}
      </button>
    }</Show>;
  }

  const toggle = createPanelLink(rows, focus, report);
  function Badges() {
    return <>
      <For each={tools}>{badge}</For>
      <Show when={rows().length}>
        <button
          class="agent-badge panel-toggle"
          aria-label="Agent overview"
          aria-haspopup="dialog"
          title="Agent overview"
          onClick={event => void toggle(event.currentTarget)}
        >
          <ChevronDown size={14} />
        </button>
      </Show>
    </>;
  }

  function Detail() {
    return <Show when={message() || detail()}>
      <div class="peek agent-peek" aria-live="polite">
        <Show when={!message() && detail()} fallback={message()}>{row =>
          <button class={`agent-detail ${row().status}`} onClick={() => focus(row())}>
            <b>{names[row().tool]}</b>
            <span class="ellipsis">{row().project}</span>
            <span class="agent-session ellipsis">{row().session} · {row().workspace}</span>
            <b>{labels[row().status]}</b>
            <span class="agent-time">{elapsed(now() - row().since)}</span>
          </button>
        }</Show>
      </div>
    </Show>;
  }
  return { Badges, Detail };
}
