import assert from 'node:assert/strict';
import test from 'node:test';
import { brightnessChanged, appNames, weekDays, formatRate, appendSample, volumeChanged } from './details';

test('collects windows in nested splits, retaining repeated apps', () => {
  assert.deepEqual(appNames([{ processName: 'Code.exe' }, { children: [
    { processName: 'Code.exe' }, { processName: 'Firefox' },
  ] }]), ['Code', 'Code', 'Firefox']);
  assert.deepEqual(appNames([]), []);
});

test('Monday-based calendar spans years and leap days', () => {
  const dates = weekDays(new Date(2027, 0, 1));
  assert.deepEqual(dates.map(date => date.getDate()), [28, 29, 30, 31, 1, 2, 3]);
  assert.equal(dates[0].getFullYear(), 2026);
  assert.equal(weekDays(new Date(2024, 1, 29))[3].getDate(), 29);
});

test('traffic uses decimal units and rejects missing samples', () => {
  assert.equal(formatRate(undefined), '—');
  assert.equal(formatRate(-1), '—');
  assert.equal(formatRate(0), '0 B/s');
  assert.equal(formatRate(12345), '12 kB/s');
  assert.equal(formatRate(1250000), '1.3 MB/s');
});

test('history is bounded and ignores absent metrics', () => {
  const series = Array.from({length: 30}, (_, index) => index);
  assert.deepEqual(appendSample(series, 110), [...series.slice(1), 100]);
  assert.equal(appendSample(series, undefined), series);
  assert.equal(series[0], 0);
});

test('volume feedback ignores startup, disappearance and unrelated updates', () => {
  const initial = { volume: 50, isMuted: false };
  assert.equal(volumeChanged(undefined, initial), false);
  assert.equal(volumeChanged(initial, undefined), false);
  assert.equal(volumeChanged(initial, {...initial}), false);
  assert.equal(volumeChanged(initial, {...initial, isMuted: true}), true);
  assert.equal(volumeChanged(initial, {...initial, volume: 55}), true);
});

test('brightness feedback only follows changes between actual samples', () => {
  assert.equal(brightnessChanged(null, 20), false);
  assert.equal(brightnessChanged(60, null), false);
  assert.equal(brightnessChanged(20, 20), false);
  assert.equal(brightnessChanged(20, 0), true);
});
