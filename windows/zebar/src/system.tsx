import { Activity, Cpu, Gpu, MemoryStick } from 'lucide-solid';
import { createSignal, For, onCleanup, onMount, Show, type JSX } from 'solid-js';
import { render } from 'solid-js/web';
import { shellExec } from 'zebar';
import { systemEvents } from './panel-link';
import { createPopup } from './popup';
import { chartPath, gib, isTelemetry, parseProcesses, topProcesses, type Telemetry } from './system-model';
import './panel.css';
import './system.css';

const powershell = 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
const sampler = [
  '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
  '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Read-SystemProcesses.ps1"',
];

function Processes() {
  const [rows, setRows] = createSignal<ReturnType<typeof parseProcesses>>();
  const [sort, setSort] = createSignal<'cpu' | 'bytes'>('cpu');
  let stopped = false;
  let timer: number | undefined;

  async function refresh() {
    try {
      const result = await shellExec(powershell, sampler);
      if (!stopped) setRows(result.code === 0 ? parseProcesses(result.stdout) : null);
    } catch {
      if (!stopped) setRows(null);
    } finally {
      if (!stopped) timer = window.setTimeout(refresh, 5000);
    }
  }

  onMount(() => void refresh());
  onCleanup(() => {
    stopped = true;
    window.clearTimeout(timer);
  });

  return <section class="processes">
    <div class="process-head">
      <h2>Top processes</h2>
      <nav aria-label="Rank processes by">
        <button aria-pressed={sort() === 'cpu'} onClick={() => setSort('cpu')}>CPU</button>
        <button aria-pressed={sort() === 'bytes'} onClick={() => setSort('bytes')}>RAM</button>
      </nav>
    </div>
    <Show when={rows()?.length} fallback={<p>{rows() === undefined ? 'Sampling…' : 'Process data unavailable'}</p>}>
      <table>
        <thead><tr><th>Name</th><th>PID</th><th>CPU</th><th title="Private working set">Private RAM</th></tr></thead>
        <tbody>
          <For each={topProcesses(rows() ?? [], sort())}>{row =>
            <tr>
              <td class="truncate" title={row.name}>{row.name}</td>
              <td>{row.pid}</td>
              <td classList={{ selected: sort() === 'cpu' }}>{row.cpu.toFixed(1)}%</td>
              <td classList={{ selected: sort() === 'bytes' }}>{Math.round(row.bytes / 2 ** 20)} MiB</td>
            </tr>
          }</For>
        </tbody>
      </table>
    </Show>
  </section>;
}

function Metric(props: {
  name: string; icon: JSX.Element; usage?: number | null; history: readonly number[];
  children: JSX.Element;
}) {
  const path = () => chartPath(props.history);
  return <section class={`metric-card ${props.name}`}>
    <div class="metric-summary">
      {props.icon}<b>{props.name}</b>
      <strong>{props.usage == null ? '—' : Math.round(props.usage) + '%'}</strong>
      <svg viewBox="0 0 290 100" preserveAspectRatio="none" aria-hidden="true">
        <defs>
          <linearGradient id={props.name} x1="0" y1="0" x2="0" y2="1">
            <stop stop-color="currentColor" stop-opacity=".34" />
            <stop offset="1" stop-color="currentColor" stop-opacity=".02" />
          </linearGradient>
        </defs>
        <path d="M0 50H290" stroke="#333c49" stroke-dasharray="3 4" vector-effect="non-scaling-stroke" />
        <Show when={props.usage != null && props.history.length > 0}>
          <path d={`${path()} V100 H${(30 - props.history.length) * 10} Z`} fill={`url(#${props.name})`} />
          <path d={path()} fill="none" stroke="currentColor" stroke-width="1.8" vector-effect="non-scaling-stroke" />
        </Show>
      </svg>
    </div>
    <div class="details">{props.children}</div>
  </section>;
}

function Panel() {
  const [data, setData] = createSignal<Telemetry>();
  const popup = createPopup<unknown>(systemEvents, value => {
    if (!isTelemetry(value)) return false;
    setData(value);
    return true;
  });
  const gpu = () => data()?.gpu;
  return <main class="system">
    <header>
      <Activity size={18} /><h1>System monitor</h1><small>Last 60 s</small>
      <popup.Controls />
    </header>
    <div class="list">
      <Show when={!popup.error() && data()} fallback={<p>{popup.error() || 'Connecting…'}</p>}>
        {sample => <>
          <Metric name="CPU" icon={<Cpu size={17} />} usage={sample().cpu} history={sample().cpuHistory}>
            <span>{sample().cores ?? '—'} cores · {sample().threads ?? '—'} threads</span>
          </Metric>
          <Metric name="GPU" icon={<Gpu size={17} />} usage={gpu()?.usage} history={sample().gpuHistory}>
            <Show when={gpu()} fallback={<span>GPU unavailable</span>}>
              <span>VRAM {gpu()?.usedMiB ?? '—'} / {gpu()?.totalMiB ?? '—'} MiB</span>
              <Show when={gpu()?.temperature != null}><span>{gpu()?.temperature}°C</span></Show>
              <span>Draw {gpu()?.watts?.toFixed(1) ?? '—'} W</span>
              <span>Limit {gpu()?.limit ?? '—'} W</span>
            </Show>
          </Metric>
          <Metric name="RAM" icon={<MemoryStick size={17} />} usage={sample().ram} history={sample().ramHistory}>
            <span>{gib(sample().used)} / {gib(sample().total)} GiB</span>
            <span>{sample().total != null && sample().used != null
              ? gib(sample().total! - sample().used!) : '—'} GiB available</span>
          </Metric>
        </>}
      </Show>
      <Processes />
    </div>
  </main>;
}

render(Panel, document.getElementById('root')!);
