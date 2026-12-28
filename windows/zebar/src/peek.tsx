import { Sun, Volume2, VolumeX } from 'lucide-solid';
import { Match, Switch, type JSX, createEffect, createSignal, For, onCleanup, Show } from 'solid-js';
import type { AudioDevice, NetworkOutput, GlazeWmOutput } from 'zebar';
import { appNames, brightnessChanged, formatRate, appendSample, volumeChanged, weekDays } from './details';
import { clampPercent } from './view-model';
import './peek.css';

export type Peek = 'CPU' | 'GPU' | 'RAM' | 'network' | 'weather' | 'audio' | 'week'
  | { readonly workspace: string };

type Feedback = { label: 'Volume' | 'Muted' | 'Brightness'; level: number };

export function createPeek(
  device: () => AudioDevice | null | undefined,
  brightness: () => number | null,
) {
  const [active, show] = createSignal<Peek>();
  const [feedback, flash] = createSignal<Feedback>();
  let timer: number | undefined;
  function display(label: Feedback['label'], level: number) {
    window.clearTimeout(timer);
    flash({ label, level: clampPercent(level) });
    timer = window.setTimeout(() => flash(undefined), 1450);
  }

  let previous: Pick<AudioDevice, 'volume' | 'isMuted'> | undefined;
  createEffect(() => {
    const audio = device();
    const current = audio ? { volume: audio.volume, isMuted: audio.isMuted } : undefined;
    if (current && volumeChanged(previous, current)) {
      display(current.isMuted ? 'Muted' : 'Volume', current.volume);
    }
    previous = current;
  });
  let previousLevel: number | null = null;
  createEffect(() => {
    const current = brightness();
    if (current !== null && brightnessChanged(previousLevel, current)) display('Brightness', current);
    previousLevel = current;
  });
  onCleanup(() => window.clearTimeout(timer));

  function trigger(value: Peek) {
    const open = () => show(value);
    const close = () => { if (active() === value) show(undefined); };
    return { onMouseEnter: open, onMouseLeave: close, onFocus: open, onBlur: close };
  }
  function closeWeek() {
    if (active() === 'week') show(undefined);
  }
  return { active, show, trigger, feedback, closeWeek };
}

export function trackUsage(read: () => number | undefined) {
  const [history, setHistory] = createSignal<readonly number[]>([]);
  const timer = window.setInterval(() => setHistory(series => appendSample(series, read())), 2000);
  onCleanup(() => window.clearInterval(timer));
  return history;
}

export function Usage(props: { label: string; history: readonly number[]; info: string }) {
  return <>
    <strong>{props.label}</strong>
    <div class="spark" aria-hidden="true">
      <For each={props.history}>{point =>
        <i style={{ height: `${Math.max(6, point)}%` }} />
      }</For>
    </div>
    <span class="ellipsis">{props.info}</span>
  </>;
}

function Meter(props: { value: Feedback }) {
  return <div class="osd" role="status" classList={{ muted: props.value.label === 'Muted' }}>
    <Switch fallback={<Volume2 size={16} />}>
      <Match when={props.value.label === 'Brightness'}><Sun size={16} /></Match>
      <Match when={props.value.label === 'Muted'}><VolumeX size={16} /></Match>
    </Switch>
    <strong>{props.value.label}</strong>
    <span class="level"><i style={{
      width: `${props.value.label === 'Muted' ? 0 : props.value.level}%`,
    }} /></span>
    <b>{props.value.level}%</b>
  </div>;
}

function Week() {
  const today = new Date();
  return <For each={weekDays(today)}>{(date, index) =>
    <span class="day" classList={{ today: date.getDate() === today.getDate() }}>
      <small>{['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'][index()]}</small>
      {date.getDate()}
    </span>
  }</For>;
}

function WorkspaceApps(props: { name: string; apps: string[] }) {
  return <>
    <strong>WS {props.name}</strong>
    <span class="ellipsis">{props.apps.join('  ·  ') || 'Empty'}</span>
    <Show when={props.apps.length > 1}><strong>{props.apps.length}</strong></Show>
  </>;
}


export function PeekPanel(props: {
  peek: ReturnType<typeof createPeek>;
  device?: AudioDevice | null;
  network?: NetworkOutput | null;
  wm?: GlazeWmOutput | null;
  children?: JSX.Element;
}) {
  const peek = props.peek;
  const hoveredWorkspace = () => {
    const target = peek.active();
    return typeof target === 'object'
      ? props.wm?.currentWorkspaces.find(ws => ws.name === target.workspace)
      : undefined;
  };
  const traffic = () => props.network?.traffic;
  return (
    <Show when={peek.active() || peek.feedback()}>
      <div class="peek" onClick={() => peek.show(undefined)}>
        <Switch>
          <Match when={peek.feedback()}>
            {value => <Meter value={value()} />}
          </Match>
          <Match when={hoveredWorkspace()}>
            {ws => <WorkspaceApps name={ws().name} apps={appNames(ws().children)} />}
          </Match>
          <Match when={peek.active() === 'week'}><Week /></Match>
          <Match when={peek.active() === 'network'}>
            <strong>↓ {formatRate(traffic()?.received.bytes)}</strong>
            <span>↑ {formatRate(traffic()?.transmitted.bytes)}</span>
            <span class="ellipsis">{props.network?.defaultGateway?.ssid}</span>
          </Match>
          <Match when={peek.active() === 'audio'}>
            <strong>Audio</strong>
            <span class="ellipsis">{props.device?.name}</span>
          </Match>
          {props.children ?? []}
        </Switch>
      </div>
    </Show>
  );
}
