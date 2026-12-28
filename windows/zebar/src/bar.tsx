import './index.css';
import { createInbox } from './notification-bar';
import { createToday } from './today-bar';
import { invoke } from '@tauri-apps/api/core';
import { createAgentBar } from './agent-bar';
import { createPeek, PeekPanel, trackUsage, Usage } from './peek';
import { ImeIndicator } from './ime-indicator';
import {
  Battery,
  BatteryCharging,
  Bell,
  Cable,
  Cloud,
  CloudRain,
  Moon,
  Sun,
  Cpu,
  Gpu,
  MemoryStick,
  Monitor,
  Pause,
  Play,
  SkipBack,
  SkipForward,
  SlidersHorizontal,
  Volume2,
  VolumeX,
  Wifi,
  WifiOff,
} from 'lucide-solid';
import { createSignal, For, Match, Switch, onCleanup, onMount, Show } from 'solid-js';
import { createStore } from 'solid-js/store';
import { render } from 'solid-js/web';
import * as zebar from 'zebar';
import {
  clampPercent,
  getFocusedApp,
  getSurfaceWorkspaces,
  getMediaProgress,
  getMediaText,
  getNetworkPresentation,
  sortWorkspaces,
} from './view-model';
import { createInfoLink } from './panel-link';
import { startBrightnessWatch } from './brightness';
import { startGpuMonitor, type GpuMetrics, type SpawnGpuProcess } from './gpu-monitor';
import {
  applyMonitorProfile,
  monitorProfiles,
  probeMonitorProfiles,
  type MonitorProfileName,
  type MonitorProfileStatus,
} from './monitor-profiles';

type Profile = 'desktop' | 'surface';

function BatteryStatus() {
  const providers = zebar.createProviderGroup({
    battery: { type: 'battery', refreshInterval: 30000 },
  });
  const [output, setOutput] = createStore(providers.outputMap);
  providers.onOutput(map => setOutput(map));
  return (
    <Show when={output.battery}>
      {battery => (
        <div
          class="island battery-card"
          title={`Battery ${clampPercent(battery().chargePercent)}%`}
          aria-label={`Battery ${clampPercent(battery().chargePercent)} percent`}
        >
          {battery().isCharging
            ? <BatteryCharging size={14} />
            : <Battery size={14} />}
          <span>{clampPercent(battery().chargePercent)}%</span>
        </div>
      )}
    </Show>
  );
}

function createProviders() {
  return zebar.createProviderGroup({
    audio: { type: 'audio' },
    cpu: { type: 'cpu', refreshInterval: 2000 },
    clock: {
      type: 'date',
      formatting: 'HH:mm:ss',
      refreshInterval: 1000,
    },
    date: {
      type: 'date',
      formatting: 'yyyy/MM/dd (ccc)',
      refreshInterval: 1000,
    },
    glazewm: { type: 'glazewm' },
    media: { type: 'media' },
    memory: { type: 'memory', refreshInterval: 2000 },
    network: { type: 'network', refreshInterval: 2000 },
    weather: { type: 'weather', refreshInterval: 1800000 },
  });
}

function App(props: { profile: Profile }) {
  const surface = props.profile === 'surface';
  const providers = createProviders();
  const workspaces = surface ? getSurfaceWorkspaces : sortWorkspaces;
  const [output, setOutput] = createStore(providers.outputMap);
  const [gpuMetrics, setGpuMetrics] = createSignal<GpuMetrics | null>(null);
  const [pendingMonitorProfile, setPendingMonitorProfile] =
    createSignal<MonitorProfileName | null>(null);
  const [monitorProfileError, setMonitorProfileError] =
    createSignal<string | null>(null);
  const [monitorStatus, setMonitorStatus] = createSignal<MonitorProfileStatus | null>(null);
  providers.onOutput(outputMap => setOutput(outputMap));
  const spawnMonitor: SpawnGpuProcess = async (program, args) => {
    const child = await zebar.shellSpawn(program, [...args]);
    return {
      ...child,
      // Zebar 3.3.1 expects pid rather than the JS wrapper's processId.
      kill: () => void invoke('shell_kill', { pid: child.processId })
        .catch(() => console.warn('Monitor cleanup failed')),
    };
  };
  const [brightness, setBrightness] = createSignal<number | null>(null);
  const stopGpu = startGpuMonitor(setGpuMetrics, spawnMonitor, props.profile);
  const stopBrightness = surface ? startBrightnessWatch(setBrightness, spawnMonitor) : undefined;
  const stopMonitors = () => { stopGpu(); stopBrightness?.(); };
  window.addEventListener('pagehide', stopMonitors, { once: true });
  onCleanup(() => {
    window.removeEventListener('pagehide', stopMonitors);
    stopMonitors();
  });
  const refreshMonitorStatus = async () => {
    setMonitorStatus(await probeMonitorProfiles(
      (program, args) => zebar.shellExec(program, [...args]),
    ));
  };
  if (!surface) onMount(() => void refreshMonitorStatus());

  const peek = createPeek(() => output.audio?.defaultPlaybackDevice, brightness);
  const today = createToday(props.profile);
  const agents = createAgentBar(() => output.glazewm, props.profile);
  const cpuHistory = trackUsage(() => output.cpu?.usage);
  const gpuHistory = trackUsage(() => gpuMetrics()?.usage);
  const ramHistory = trackUsage(() => output.memory?.usage);

  const [systemError, setSystemError] = createSignal(false);
  const toggleSystem = createInfoLink('system', () => ({
    cpu: output.cpu?.usage ?? null,
    cores: output.cpu?.physicalCoreCount ?? null,
    threads: output.cpu?.logicalCoreCount ?? null,
    gpu: gpuMetrics(),
    ram: output.memory?.usage ?? null,
    used: output.memory?.usedMemory ?? null,
    total: output.memory?.totalMemory ?? null,
    cpuHistory: cpuHistory(), gpuHistory: gpuHistory(), ramHistory: ramHistory(),
  }), () => setSystemError(true));

  const [mediaError, setMediaError] = createSignal(false);
  const toggleMedia = createInfoLink('media', () => 'ready', () => setMediaError(true));
  function openMedia(event: MouseEvent & { currentTarget: HTMLElement }) {
    event.preventDefault();
    setMediaError(false);
    void toggleMedia(event.currentTarget);
  }

  const inbox = createInbox();
  const [controlsError, setControlsError] = createSignal(false);
  const toggleControls = createInfoLink('controls', () => JSON.stringify({
    network: getNetworkPresentation(output.network?.defaultInterface?.type, output.network?.defaultGateway?.ssid).label,
    surface, brightness: brightness(),
  }), () => setControlsError(true));

  const adjustVolume = (delta: number) => {
    const volume = output.audio?.defaultPlaybackDevice?.volume;
    if (volume === undefined) return;
    void output.audio?.setVolume(clampPercent(volume + delta));
  };

  const switchMonitorProfile = async (name: string) => {
    if (pendingMonitorProfile()) return;
    setPendingMonitorProfile(name as MonitorProfileName);
    setMonitorProfileError(null);
    try {
      await applyMonitorProfile(
        name,
        (program, args) => zebar.shellExec(program, [...args]),
      );
    } catch {
      setMonitorProfileError('Monitor profile switch failed');
    } finally {
      await refreshMonitorStatus();
      setPendingMonitorProfile(null);
    }
  };

  return (
    <main class={'bar-shell ' + props.profile}>
      <section class="cluster left-cluster">
        <Show when={output.glazewm}>
          {glazewm => (
            <div class="island workspaces" aria-label="Workspaces">
              <For each={workspaces(glazewm().currentWorkspaces)}>
                {workspace => (
                  <button
                    class="workspace-button"
                    {...peek.trigger({ workspace: workspace.name })}
                    classList={{
                      displayed: workspace.isDisplayed,
                      focused: workspace.hasFocus,
                    }}
                    onClick={() =>
                      void glazewm().runCommand(
                        `focus --workspace ${workspace.name}`,
                      )
                    }
                    title={`Workspace ${workspace.name}`}
                    aria-current={workspace.hasFocus ? 'page' : undefined}
                  >
                    {workspace.displayName ?? workspace.name}
                  </button>
                )}
              </For>
            </div>
          )}
        </Show>

        <Show when={monitorStatus()}>{status => (
          <div
            class="island monitor-profile-card"
            classList={{ error: monitorProfileError() !== null }}
            title={monitorProfileError() ?? 'Monitor profile'}
            aria-busy={pendingMonitorProfile() !== null}
          >
            <Monitor size={14} />
            <select
              class="monitor-profile-select"
              aria-label="Monitor profile"
              value={pendingMonitorProfile() ?? ''}
              disabled={pendingMonitorProfile() !== null}
              onChange={event => void switchMonitorProfile(event.currentTarget.value)}
            >
              <option value="" disabled>
                {monitorProfiles[status().layout].find(profile => profile.name === status().current)?.label
                  ?? 'Unknown layout'}
              </option>
              <For each={monitorProfiles[status().layout]}>
                {profile => <option value={profile.name}>{profile.label}</option>}
              </For>
            </select>
          </div>
        )}</Show>

        <Show when={output.weather}>
          {weather => (
            <span class="island weather-card" {...peek.trigger('weather')} tabIndex={0}>
              <Switch fallback={<Cloud size={14} />}>
                <Match when={weather().status === 'clear_day'}><Sun size={14} /></Match>
                <Match when={weather().status === 'clear_night'}><Moon size={14} /></Match>
                <Match when={weather().status.includes('rain')}><CloudRain size={14} /></Match>
              </Switch>
              {Math.round(weather().celsiusTemp)}°C
            </span>
          )}
        </Show>

        <agents.Badges />
        <Show when={getFocusedApp(output.glazewm?.focusedContainer)}>
          {app => <span class="app-name ellipsis" title={app()}>{app()}</span>}
        </Show>
      </section>

      <section
        class="cluster clock-card"
        onMouseLeave={peek.closeWeek}
        onKeyDown={event => { if (event.key === 'Escape') peek.show(undefined); }}
      >
        <button
          class="calendar-trigger"
          aria-label="Today" aria-haspopup="dialog" title={today.hint()}
          onClick={event => { peek.closeWeek(); void today.toggle(event.currentTarget); }}
          onContextMenu={event => {
            event.preventDefault();
            peek.show(peek.active() === 'week' ? undefined : 'week');
          }}
          onBlur={peek.closeWeek}
        >
          <span class="clock-time">{output.clock?.formatted ?? '--:--:--'}</span>
          <span class="clock-divider" aria-hidden="true" />
          <span class="clock-date">{output.date?.formatted ?? '----/--/--'}</span>
          <Show when={today.label()}>
            <span class="agenda-summary ellipsis">{today.label()}</span>
          </Show>
        </button>
        <Show when={output.media?.currentSession}>
          {session => (
            <div class="island media-card" classList={{ playing: session().isPlaying }}>
              <div class="media-controls">
                <button
                  class="icon-button media-control"
                  onClick={() => void output.media?.previous()}
                  title="Previous track"
                  aria-label="Previous track"
                >
                  <SkipBack size={13} strokeWidth={2.2} />
                </button>
                <button
                  class="icon-button media-control media-play"
                  onContextMenu={openMedia}
                  onClick={() => void output.media?.togglePlayPause()}
                  title={mediaError() ? 'Panel unavailable · retry' : 'Right-click for Now playing'}
                  aria-label={session().isPlaying ? 'Pause' : 'Play'}
                >
                  <Show when={session().isPlaying} fallback={<Play size={13} fill="currentColor" />}>
                    <Pause size={13} fill="currentColor" />
                  </Show>
                </button>
                <button
                  class="icon-button media-control"
                  onClick={() => void output.media?.next()}
                  title="Next track"
                  aria-label="Next track"
                >
                  <SkipForward size={13} strokeWidth={2.2} />
                </button>
              </div>
              <button class="media-copy" aria-label="Now playing" aria-haspopup="dialog"
                onClick={openMedia} title={mediaError() ? 'Panel unavailable · retry' : 'Now playing'}>
                <span class="media-text" title={getMediaText(session().title, session().artist)}>
                  {getMediaText(session().title, session().artist)}
                </span>
                <span class="media-progress" aria-hidden="true">
                  <span
                    class="media-progress-fill"
                    style={{
                      width: `${getMediaProgress(
                        session().position,
                        session().endTime,
                      )}%`,
                    }}
                  />
                </span>
              </button>
            </div>
          )}
        </Show>
        <Show when={!peek.feedback() && !peek.active()}><agents.Detail /></Show>
        <PeekPanel
          peek={peek}
          device={output.audio?.defaultPlaybackDevice}
          network={output.network}
          wm={output.glazewm}
        >
          <Match when={peek.active() === 'weather' && output.weather}>
            {weather => <>
              <strong>{Math.round(weather().celsiusTemp)}°C</strong>
              {weather().status.replaceAll('_', ' ')}
            </>}
          </Match>
          <Match when={peek.active() === 'CPU'}>
            <Usage label="CPU" history={cpuHistory()}
              info={`${output.cpu?.physicalCoreCount ?? '—'} cores · ${output.cpu?.logicalCoreCount ?? '—'} threads`} />
          </Match>
          <Match when={peek.active() === 'GPU'}>
            <Usage label="GPU" history={gpuHistory()}
              info={gpuLabel(gpuMetrics())} />
          </Match>
          <Match when={peek.active() === 'RAM' && output.memory}>
            {ram => <Usage label="RAM" history={ramHistory()}
              info={`${(ram().usedMemory / 2 ** 30).toFixed(1)} / ${(ram().totalMemory / 2 ** 30).toFixed(1)} GiB`} />}
          </Match>
        </PeekPanel>
      </section>

      <section class="cluster right-cluster">
        <ImeIndicator />
        <Show when={surface}><BatteryStatus /></Show>

        <button class="island stat-card" aria-label="System monitor" aria-haspopup="dialog"
          title={systemError() ? 'Panel unavailable · retry' : 'System monitor'}
          onClick={event => {
            setSystemError(false);
            void toggleSystem(event.currentTarget);
          }}
        >
          <span
            class="metric"
            {...peek.trigger('CPU')}
            aria-label={`CPU ${clampPercent(output.cpu?.usage ?? 0)} percent`}
          >
            <Cpu size={13} />
            <span>{clampPercent(output.cpu?.usage ?? 0)}%</span>
          </span>
          <span class="metric-separator" aria-hidden="true" />
          <Show when={gpuMetrics()}>
            {metrics => (
              <>
                <span
                  class="metric"
                  {...peek.trigger('GPU')}
                  aria-label={
                    `GPU ${metrics().usage} percent` +
                    (metrics().temperature == null ? "" : ", " + metrics().temperature + " degrees Celsius")
                  }
                >
                  <Gpu size={13} />
                  <span>{gpuLabel(metrics())}</span>
                </span>
                <span class="metric-separator" aria-hidden="true" />
              </>
            )}
          </Show>
          <span
            class="metric"
            {...peek.trigger('RAM')}
            aria-label={`Memory ${clampPercent(output.memory?.usage ?? 0)} percent`}
          >
            <MemoryStick size={13} />
            <span>{clampPercent(output.memory?.usage ?? 0)}%</span>
          </span>
        </button>

        {(() => {
          const network = () =>
            getNetworkPresentation(
              output.network?.defaultInterface?.type,
              output.network?.defaultGateway?.ssid,
            );
          return (
            <div class={`island network-card ${network().className}`} {...peek.trigger('network')} tabIndex={0}>
              {network().className === 'wifi' ? (
                <Wifi size={14} />
              ) : network().className === 'ethernet' ? (
                <Cable size={14} />
              ) : network().className === 'vpn' ? (
                <Wifi size={14} />
              ) : (
                <WifiOff size={14} />
              )}
              <span class="ellipsis">{network().label}</span>
            </div>
          );
        })()}

        <Show when={output.audio?.defaultPlaybackDevice}>
          {device => (
            <button
              class="island volume-card"
              {...peek.trigger('audio')}
              onContextMenu={event => {
                event.preventDefault();
                void output.glazewm?.runCommand('shell-exec explorer.exe ms-settings:sound');
              }}
              onWheel={event => {
                event.preventDefault();
                adjustVolume(event.deltaY < 0 ? 5 : -5);
              }}
              onClick={() =>
                void output.audio?.setMute(!device().isMuted, {
                  deviceId: device().deviceId,
                })
              }
              title={device().name}
              aria-label={device().isMuted ? 'Unmute audio' : 'Mute audio'}
            >
              {device().isMuted ? <VolumeX size={14} /> : <Volume2 size={14} />}
              <span>{clampPercent(device().volume)}%</span>
            </button>
          )}
        </Show>
        <button class="icon-button controls-toggle inbox" aria-label="Notifications"
          aria-haspopup="dialog" title={inbox.failed() ? 'Panel unavailable · retry' :
            inbox.count() ? inbox.count() + ' new notifications' : 'Notifications'}
          onClick={event => void inbox.toggle(event.currentTarget)}>
          <Bell size={15} />
          <Show when={inbox.count() > 0}>
            <span class="unseen">{inbox.count() > 99 ? '99+' : inbox.count()}</span>
          </Show>
        </button>
        <button class="icon-button controls-toggle" aria-label="Control center" onContextMenu={openMedia}
          aria-haspopup="dialog" title={controlsError() ? 'Panel unavailable · retry' : 'Control center · Right-click for media'}
          onClick={event => {
            setControlsError(false);
            void toggleControls(event.currentTarget);
          }}>
          <SlidersHorizontal size={15} />
        </button>
      </section>
    </main>
  );
}

function gpuLabel(metrics: GpuMetrics | null) {
  if (!metrics) return '—';
  const temperature = metrics.temperature == null ? '' : ' ' + metrics.temperature + '°C';
  return metrics.usage + '%' + temperature;
}

export function mountBar(profile: Profile) {
  const root = document.getElementById('root');
  if (!root) throw new Error('Zebar root element is missing.');
  render(() => <App profile={profile} />, root);
}
