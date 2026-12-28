import { Bluetooth, Check, ChevronRight, Mic, MicOff, SlidersHorizontal, Sun, Volume2, VolumeX, Wifi } from 'lucide-solid';
import { createSignal, For, onCleanup, onMount, Show } from 'solid-js';
import { createStore } from 'solid-js/store';
import { render } from 'solid-js/web';
import { createProviderGroup, shellExec, type AudioDevice } from 'zebar';
import { brightnessArgs, parseControls } from './brightness';
import { canSelect, controlArgs, nextRadioAction, parseRadios, program, type Action, type Radio } from './controls-model';
import { controlsEvents } from './panel-link';
import { createPopup } from './popup';
import { clampPercent } from './view-model';
import './panel.css';
import './controls.css';

const providers = createProviderGroup({ audio: { type: 'audio' } });

function Panel() {
  const [output, setOutput] = createStore(providers.outputMap);
  providers.onOutput(map => setOutput(map));
  const [network, setNetwork] = createSignal('');
  const [brightness, setBrightness] = createSignal<number | null>(null);
  const [radios, setRadios] = createSignal<ReturnType<typeof parseRadios>>();
  const [pending, setPending] = createSignal<Action | 'Brightness'>();
  const [confirm, setConfirm] = createSignal<Radio>();
  const [error, setError] = createSignal('');
  const popup = createPopup<unknown>(controlsEvents, payload => {
    const state = parseControls(payload);
    if (!state) return false;
    setNetwork(state.network);
    setBrightness(state.brightness);
    return true;
  });
  const playback = () => output.audio?.defaultPlaybackDevice;
  const mic = () => output.audio?.defaultRecordingDevice;
  let confirming: number | undefined;
  let revision = 0;

  async function run(action: Action, id?: string) {
    if (pending()) return;
    const request = ++revision;
    if (action !== 'Status') {
      setPending(action);
      setConfirm(undefined);
      setError('');
    }
    try {
      const result = await shellExec(program, controlArgs(action, id));
      if (request !== revision) return;
      if (result.code !== 0) throw new Error('Command failed');
      if (action !== 'Output' && !action.endsWith('Settings')) {
        setRadios(parseRadios(result.stdout));
      }
    } catch {
      if (action === 'Status') setRadios(null);
      else if (action === 'Output') setError('Cannot select output. Check Sound settings.');
      else setError('Windows did not allow this action. Try Settings.');
    } finally {
      if (request === revision) setPending(undefined);
    }
  }

  onMount(() => {
    void run('Status');
    const timer = window.setInterval(() => void run('Status'), 15000);
    onCleanup(() => {
      window.clearTimeout(confirming);
      window.clearInterval(timer);
    });
  });

  function toggleRadio(kind: Radio) {
    const state = radios()?.[kind] ?? 'Unknown';
    const action = nextRadioAction(kind, state);
    if (!action) return;
    if (state === 'On' && confirm() !== kind) {
      setConfirm(kind);
      window.clearTimeout(confirming);
      confirming = window.setTimeout(() => setConfirm(undefined), 5000);
      return;
    }
    void run(action);
  }

  function RadioCard(props: { kind: Radio }) {
    const state = () => radios()?.[props.kind] ?? 'Unknown';
    const name = props.kind === 'WiFi' ? 'Wi-Fi' : 'Bluetooth';
    return <div class="radio-card" classList={{ on: state() === 'On' }}>
      <button class="radio-main" disabled={!!pending() || !nextRadioAction(props.kind, state())}
        aria-label={name} aria-pressed={state() === 'On'} onClick={() => toggleRadio(props.kind)}>
        {props.kind === 'WiFi' ? <Wifi size={19} /> : <Bluetooth size={19} />}
        <span>{name}<small>{confirm() === props.kind ? 'Confirm off' :
          radios() === undefined ? 'Checking…' : state()}</small></span>
      </button>
      <button class="icon" aria-label={name + ' settings'} disabled={!!pending()}
        onClick={() => void run(`${props.kind}Settings`)}><ChevronRight size={16} /></button>
    </div>;
  }

  function audioError() {
    setError('Audio change failed. Check the device.');
  }

  function Brightness() {
    const [draft, setDraft] = createSignal<number>();
    const value = () => draft() ?? brightness() ?? 0;
    async function change(level: number) {
      if (pending() || brightness() === null) return;
      setPending('Brightness');
      setConfirm(undefined);
      setError('');
      try {
        const result = await shellExec(program, brightnessArgs(level));
        if (result.code !== 0) throw new Error('Command failed');
        // Bridge the gap until the next state sample reports the hardware level.
        setBrightness(level);
      } catch {
        setError('Brightness change failed. Check Windows display settings.');
      } finally {
        setPending(undefined);
        setDraft(undefined);
      }
    }
    return <section>
      <h2>Display</h2>
      <div class="level-control">
        <span class="icon" aria-hidden="true"><Sun size={17} /></span>
        <input type="range" aria-label="Brightness" min="0" max="100" value={value()} disabled={!!pending()}
          onInput={event => setDraft(event.currentTarget.valueAsNumber)}
          onChange={event => void change(event.currentTarget.valueAsNumber)} />
        <output>{value()}%</output>
      </div>
    </section>;
  }

  function Level(props: { device: AudioDevice; input: boolean }) {
    const device = () => props.device;
    const [draft, setDraft] = createSignal<number>();
    const label = props.input ? 'Microphone' : 'Volume';
    const muted = () => device().isMuted;
    const value = () => draft() ?? clampPercent(device().volume);
    async function change(volume: number) {
      setError('');
      try {
        await output.audio?.setVolume(volume, { deviceId: device().deviceId });
      } catch {
        audioError();
      } finally {
        setDraft(undefined);
      }
    }
    return <div class="level-control">
      <button class="icon" aria-label={(muted() ? 'Unmute ' : 'Mute ') + label}
        aria-pressed={muted()} onClick={() => {
          setError('');
          void output.audio?.setMute(!muted(), { deviceId: device().deviceId }).catch(audioError);
        }}>
        {props.input ? (muted() ? <MicOff size={17} /> : <Mic size={17} />)
          : (muted() ? <VolumeX size={17} /> : <Volume2 size={17} />)}
      </button>
      <input type="range" aria-label={label} min="0" max="100" value={value()}
        onInput={event => setDraft(event.currentTarget.valueAsNumber)}
        onChange={event => void change(event.currentTarget.valueAsNumber)} />
      <output>{value()}%</output>
    </div>;
  }

  return <main class="controls">
    <header><SlidersHorizontal size={17} /><h1>Control center</h1><popup.Controls /></header>
    <div class="list">
      <div class="radios"><RadioCard kind="WiFi" /><RadioCard kind="Bluetooth" /></div>
      <div class="connection truncate">Network · {network() || 'Checking…'}</div>
      <Show when={brightness() !== null}><Brightness /></Show>
      <section>
        <h2>Audio <button disabled={!!pending()} onClick={() => void run('SoundSettings')}>Sound settings ›</button></h2>
        <Show when={playback()} fallback={<small>No output device</small>}>
          {device => <Level input={false} device={device()} />}
        </Show>
        <Show when={mic()}>{device => <Level input={true} device={device()} />}</Show>
      </section>
      <div role="status">{error() || popup.error() || (pending() ? 'Applying…' :
        confirm() ? 'Press again to disconnect devices and turn off.' : '')}</div>
      <section>
        <h2>Output device</h2>
        <For each={output.audio?.playbackDevices ?? []}>{device =>
          <button class="row output-row" disabled={!!pending() || !canSelect(device.deviceId)}
            aria-pressed={device.deviceId === playback()?.deviceId}
            onClick={() => {
              if (device.deviceId !== playback()?.deviceId) void run('Output', device.deviceId);
            }}>
            <span class="truncate" title={device.name}>{device.name}</span>
            <Show when={device.deviceId === playback()?.deviceId}><Check size={16} /></Show>
          </button>
        }</For>
      </section>
    </div>
  </main>;
}

render(Panel, document.getElementById('root')!);
