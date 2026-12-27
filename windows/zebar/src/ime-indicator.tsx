import { createSignal, onCleanup, Show } from 'solid-js';
import { shellSpawn } from 'zebar';
import { startImeMonitor, unavailableImeStatus, type ImeMode } from './ime-status';

const modes = {
  kana: { symbol: 'あ', label: 'Japanese IME on' },
  direct: { symbol: 'A', label: 'Direct input' },
  unknown: { symbol: '—', label: 'IME state unavailable' },
} satisfies Record<ImeMode, { symbol: string; label: string }>;

export function ImeIndicator() {
  const [status, setStatus] = createSignal(unavailableImeStatus, {
    equals: (previous, next) => previous.mode === next.mode && previous.profile === next.profile,
  });
  onCleanup(startImeMonitor(setStatus, shellSpawn));
  const mode = () => modes[status().mode];
  const profile = () => status().profile;
  const label = () => [profile(), mode().label].filter(Boolean).join(' · ');

  return (
    <div class="island ime-card" title={label()} aria-label={label()} role="img">
      <span class="ime-mode" classList={{ 'ime-active': status().mode === 'kana' }}>
        {mode().symbol}
      </span>
      <Show when={profile()}>{name => (
        <span class="ime-profile ellipsis">{name()}</span>
      )}</Show>
    </div>
  );
}
