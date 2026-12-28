import type { MediaSession } from 'zebar';

type Song = Pick<MediaSession, 'sessionId' | 'title' | 'artist'>;
type Artwork = Song & { seek: boolean; track: string; image: string | null };
const fingerprint = /^[a-f0-9]{64}$/;
const raster = /^data:image\/(?:png|jpeg);base64,[A-Za-z0-9+/]+={0,2}$/;

export function mediaArgs(position?: number, track = '') {
  if (position !== undefined && (
    !Number.isInteger(position) || position < 0 || position > 10000 || !fingerprint.test(track)
  )) throw new Error('Invalid seek request');
  const suffix = position === undefined ? '' : ` -SeekBasisPoints ${position} -Track ${track}`;
  return [
    '-Mta', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command',
    '& "$env:USERPROFILE\\.glzr\\zebar\\zetshell\\dist\\Media.ps1"' + suffix,
  ];
}

export function parseArtwork(text: string, song: Song): Artwork {
  const result = JSON.parse(text);
  if (result?.sessionId !== song.sessionId || result.title !== (song.title ?? '') ||
    result.artist !== (song.artist ?? '') || typeof result.seek !== 'boolean' ||
    typeof result.track !== 'string' || !fingerprint.test(result.track) ||
    (result.image !== null && (typeof result.image !== 'string' ||
      result.image.length > 2097200 || !raster.test(result.image)))) {
    throw new Error('Invalid or stale media details');
  }
  return result;
}

export function elapsedText(seconds: number): string {
  const value = Math.max(0, Math.floor(seconds));
  const pad = (n: number) => String(n).padStart(2, '0');
  const minutes = Math.floor(value / 60);
  const head = minutes >= 60 ? `${Math.floor(minutes / 60)}:${pad(minutes % 60)}` : String(minutes);
  return `${head}:${pad(value % 60)}`;
}

export function timeline(start: number, end: number, position: number) {
  const duration = Number.isSafeInteger(end - start) ? Math.max(0, end - start) : 0;
  const elapsed = Number.isFinite(position) ? Math.min(duration, Math.max(0, position - start)) : 0;
  return { elapsed, duration, progress: duration ? Math.round(10000 * elapsed / duration) : 0 };
}
