import './index.css';
import { createPeek, PeekPanel } from './peek';
import { ImeIndicator } from './ime-indicator';
import {
  Battery,
  BatteryCharging,
  Cable,
  Volume2,
  VolumeX,
  Wifi,
  WifiOff,
} from 'lucide-solid';
import { For, Show } from 'solid-js';
import { createStore } from 'solid-js/store';
import { render } from 'solid-js/web';
import * as zebar from 'zebar';
import {
  clampPercent,
  getFocusedApp,
  getNetworkPresentation,
  getSurfaceWorkspaces,
} from './view-model';

const providers = zebar.createProviderGroup({
  audio: { type: 'audio' },
  battery: { type: 'battery', refreshInterval: 30000 },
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
  network: { type: 'network', refreshInterval: 7000 },
});

function SurfaceApp() {
  const [output, setOutput] = createStore(providers.outputMap);
  providers.onOutput(outputMap => setOutput(outputMap));

  const peek = createPeek(() => output.audio?.defaultPlaybackDevice);

  const adjustVolume = (delta: number) => {
    const volume = output.audio?.defaultPlaybackDevice?.volume;
    if (volume === undefined) return;
    void output.audio?.setVolume(clampPercent(volume + delta));
  };

  return (
    <main class="bar-shell surface">
      <section class="cluster left-cluster">
        <Show when={output.glazewm}>
          {glazewm => (
            <div class="island workspaces" aria-label="Workspaces">
              <For each={getSurfaceWorkspaces(glazewm().currentWorkspaces)}>
                {workspace => (
                  <button
                    class="workspace-button"
                    {...peek.trigger({ workspace: workspace.name })}
                    classList={{
                      displayed: workspace.isDisplayed,
                      focused: workspace.hasFocus,
                    }}
                    onClick={() => void glazewm().runCommand(
                      `focus --workspace ${workspace.name}`,
                    )}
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
          aria-label="Show this week"
          onClick={() => peek.show(peek.active() === 'week' ? undefined : 'week')}
          onBlur={peek.closeWeek}
        >
          <span class="clock-time">{output.clock?.formatted ?? '--:--:--'}</span>
          <span class="clock-divider" aria-hidden="true" />
          <span class="clock-date">{output.date?.formatted ?? '----/--/--'}</span>
        </button>
        <PeekPanel
          peek={peek}
          device={output.audio?.defaultPlaybackDevice}
          network={output.network}
          wm={output.glazewm}
        />
      </section>

      <section class="cluster right-cluster">
        <ImeIndicator />

        <Show when={output.battery}>
          {battery => (
            <div
              class="island volume-card"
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

        {(() => {
          const network = () => getNetworkPresentation(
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
              onClick={() => void output.audio?.setMute(!device().isMuted, {
                deviceId: device().deviceId,
              })}
              title={device().name}
              aria-label={device().isMuted ? 'Unmute audio' : 'Mute audio'}
            >
              {device().isMuted ? <VolumeX size={14} /> : <Volume2 size={14} />}
              <span>{clampPercent(device().volume)}%</span>
            </button>
          )}
        </Show>
      </section>
    </main>
  );
}

const root = document.getElementById('root');
if (!root) throw new Error('Zebar root element is missing.');
render(() => <SurfaceApp />, root);
