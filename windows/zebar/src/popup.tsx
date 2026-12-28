import { Pin, X } from 'lucide-solid';
import { createSignal, onCleanup, onMount } from 'solid-js';
import { currentWidget } from 'zebar';
import { findWidget } from './panel-link';

export function createPopup<T>(
  events: { request: string; state: string; dismiss: string },
  receive: (payload: T) => boolean,
) {
  const panel = currentWidget();
  const [pinned, pin] = createSignal(false);
  const [error, setError] = createSignal('');
  const [time, setTime] = createSignal(Date.now());
  let owner = '';
  let lastUpdate = Date.now();
  let closing = false;

  async function close() {
    if (closing) return;
    closing = true;
    try {
      await panel.close();
    } catch {
      closing = false;
      setError('Could not close the panel');
    }
  }

  async function refresh() {
    setTime(Date.now());
    if (closing) return;
    if (Date.now() - lastUpdate > 9000) return close();
    try {
      if (!owner) {
        const bar = await findWidget('bar') ?? await findWidget('surface-bar');
        owner = bar?.label ?? '';
      }
      if (!owner) throw new Error('Missing bar');
      await panel.tauriWindow.emitTo(owner, events.request, panel.id);
    } catch {
      setError('Waiting for the bar');
    }
  }

  onMount(() => {
    // WebView2 can deliver a blur immediately before a panel button click.
    let dismiss: number | undefined;
    const cancelDismiss = () => window.clearTimeout(dismiss);
    window.addEventListener('click', cancelDismiss, true);
    const listeners = [
      panel.tauriWindow.listen<T>(events.state, e => {
        if (receive(e.payload)) {
          lastUpdate = Date.now();
          setError('');
        }
      }),
      panel.tauriWindow.listen(events.dismiss, () => void close()),
      panel.tauriWindow.onFocusChanged(e => {
        cancelDismiss();
        if (!e.payload && !pinned()) {
          dismiss = window.setTimeout(() => {
            if (!pinned() && !document.hasFocus()) void close();
          }, 250);
        }
      }),
    ];
    const escape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') void close();
    };
    window.addEventListener('keydown', escape);
    const timer = window.setInterval(refresh, 1000);
    void Promise.all(listeners).then(refresh).catch(() => setError('Panel connection failed'));
    onCleanup(() => {
      cancelDismiss();
      window.removeEventListener('click', cancelDismiss, true);
      window.clearInterval(timer);
      window.removeEventListener('keydown', escape);
      for (const listener of listeners) void listener.then(stop => stop()).catch(() => void close());
    });
  });

  function Controls() {
    return <>
      <button class="icon" aria-label="Keep open" aria-pressed={pinned()}
        title="Keep open when switching windows" onClick={() => pin(!pinned())}>
        <Pin size={15} />
      </button>
      <button class="icon" aria-label="Close" onClick={() => void close()}><X size={17} /></button>
    </>;
  }

  return { Controls, time, error, setError, close, owner: () => owner, closing: () => closing };
}
