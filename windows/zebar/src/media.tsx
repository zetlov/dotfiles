import { Disc3, Music2, Pause, Play, RefreshCw, SkipBack, SkipForward } from 'lucide-solid';
import { createEffect, createMemo, createSignal, on, onCleanup, Show } from 'solid-js';
import { createStore } from 'solid-js/store';
import { render } from 'solid-js/web';
import { createProviderGroup, shellExec } from 'zebar';
import { program } from './controls-model';
import { elapsedText, mediaArgs, parseArtwork, timeline } from './media-model';
import { mediaEvents } from './panel-link';
import { createPopup } from './popup';
import './panel.css';
import './media.css';

const providers = createProviderGroup({ media: { type: 'media' } });

function Panel() {
  const [output, setOutput] = createStore(providers.outputMap);
  providers.onOutput(map => setOutput(map));
  const popup = createPopup(mediaEvents, payload => payload === 'ready');
  const song = () => output.media?.currentSession;
  const [details, setDetails] = createSignal<ReturnType<typeof parseArtwork>>();
  const [loading, setLoading] = createSignal(false);
  const [revision, reload] = createSignal(0);
  const [draft, setDraft] = createSignal<number>();
  const [seeking, setSeeking] = createSignal(false);
  const [error, setError] = createSignal('');
  const [failedCover, setFailedCover] = createSignal(false);

  // Re-read WinRT only on a session, track, or duration change.
  const identity = createMemo(() => {
    const s = song();
    return s && JSON.stringify([s.sessionId, s.title, s.artist, s.albumTitle, s.trackNumber,
      s.startTime, s.endTime]);
  });
  createEffect(on([identity, revision], () => {
    const current = song();
    setDetails(undefined);
    setLoading(!!current);
    setError('');
    setFailedCover(false);
    setDraft(undefined);
    setSeeking(false);
    if (!current) return;
    const expected = { sessionId: current.sessionId, title: current.title, artist: current.artist };
    let active = true;
    onCleanup(() => { active = false; });
    void shellExec(program, mediaArgs()).then(result => {
      if (!active) return;
      if (result.code !== 0) throw new Error('Media helper unavailable');
      setDetails(parseArtwork(result.stdout, expected));
    }).catch(() => {
      if (active) setError('Extra media details unavailable. Try refresh.');
    }).finally(() => {
      if (active) setLoading(false);
    });
  }));

  const times = createMemo(() => {
    const s = song();
    return timeline(s?.startTime ?? 0, s?.endTime ?? 0, s?.position ?? 0);
  });
  const progress = () => draft() ?? times().progress;
  const elapsed = () => elapsedText(times().duration * progress() / 10000);
  const available = () => !!details()?.seek && times().duration > 0;

  async function seek(value: number) {
    const expected = details();
    if (!expected || !available() || seeking()) return;
    setSeeking(true);
    setError('');
    try {
      const result = await shellExec(program, mediaArgs(value, expected.track));
      if (result.code !== 0) throw new Error('Seek failed');
    } catch {
      if (expected === details()) setError('Could not seek. Refresh and try again.');
    } finally {
      if (expected === details()) {
        setSeeking(false);
        setDraft(undefined);
      }
    }
  }

  async function control(action: 'previous' | 'next' | 'togglePlayPause') {
    const sessionId = song()?.sessionId;
    if (!sessionId) return;
    setError('');
    try {
      await output.media?.[action]({ sessionId });
    } catch {
      setError('Playback control failed.');
    }
  }

  return <main class="media-panel">
    <header>
      <Music2 size={17} /><h1>Now playing</h1>
      <button class="icon" aria-label="Refresh" disabled={loading() || seeking() || !song()}
        onClick={() => reload(n => n + 1)}><RefreshCw size={15} /></button>
      <popup.Controls />
    </header>
    <Show when={song()} fallback={<div class="empty"><Disc3 size={54} />No active media</div>}>
      {item => <div class="player">
        <div class="sleeve">
          <Show when={!failedCover() && details()?.image} fallback={<Disc3 size={106} strokeWidth={1} />}>
            {src => <img src={src()} alt="" onError={() => setFailedCover(true)} />}
          </Show>
        </div>
        <div class="track">
          <strong class="truncate" title={item().title ?? ''}>{item().title || 'Unknown track'}</strong>
          <span class="truncate">{item().artist || item().albumArtist || 'Unknown artist'}</span>
          <small class="truncate">{item().albumTitle}</small>
        </div>
        <div class="scrub">
          <input type="range" aria-label="Seek" min="0" max="10000"
            step={1} value={progress()} disabled={!available() || seeking()}
            aria-valuetext={elapsed()} onPointerCancel={() => setDraft(undefined)}
            onInput={event => setDraft(event.currentTarget.valueAsNumber)}
            onChange={event => void seek(event.currentTarget.valueAsNumber)} />
          <time>{elapsed()}</time>
          <time>{times().duration ? elapsedText(times().duration) : '–:––'}</time>
        </div>
        <div class="transport">
          <button aria-label="Previous" onClick={() => void control('previous')}><SkipBack size={19} /></button>
          <button class="play" aria-label={item().isPlaying ? 'Pause' : 'Play'}
            onClick={() => void control('togglePlayPause')}>
            {item().isPlaying ? <Pause size={22} /> : <Play size={22} />}
          </button>
          <button aria-label="Next" onClick={() => void control('next')}><SkipForward size={19} /></button>
        </div>
        <small role="status">{error() || popup.error() || (loading() ? 'Loading media…' :
          seeking() ? 'Seeking…' : available() ? '' : 'Seeking unavailable')}</small>
      </div>}
    </Show>
  </main>;
}

render(Panel, document.getElementById('root')!);
