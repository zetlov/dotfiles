import { createSignal, onCleanup } from 'solid-js';
import { shellSpawn } from 'zebar';
import { startImeMonitor, type ImeStatus } from './ime-status';

const modes = {
  kana: { symbol: 'あ', label: 'Japanese IME on' },
  direct: { symbol: 'A', label: 'Direct input' },
  unknown: { symbol: '—', label: 'IME state unavailable' },
} satisfies Record<ImeStatus, { symbol: string; label: string }>;

export function ImeIndicator() {
  const [status, setStatus] = createSignal<ImeStatus>('unknown');
  onCleanup(startImeMonitor(setStatus, shellSpawn));
  const mode = () => modes[status()];

  return (
    <div class="island ime-card" classList={{ 'ime-active': status() === 'kana' }}
      title={mode().label} aria-label={mode().label} role="img">
      {mode().symbol}
    </div>
  );
}
