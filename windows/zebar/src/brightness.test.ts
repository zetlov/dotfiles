import assert from 'node:assert/strict';
import test from 'node:test';
import { brightnessArgs, parseControls, startBrightnessWatch } from './brightness';
import { program } from './controls-model';

test('brightness commands only accept whole percentages', () => {
  assert.match(brightnessArgs(0).at(-1)!, /Set-Brightness\.ps1" -Level 0$/);
  assert.match(brightnessArgs(100).at(-1)!, / -Level 100$/);
  for (const bad of [-1, 101, 1.5, Infinity, NaN, '90; exit']) {
    assert.throws(() => brightnessArgs(bad as number));
  }
});

test('only a valid Surface sample offers brightness, including zero', () => {
  const snapshot = { network: 'Ethernet', surface: true, brightness: 0 };
  assert.equal(parseControls(JSON.stringify(snapshot))?.brightness, 0);
  assert.equal(parseControls(JSON.stringify({ ...snapshot, surface: false }))?.brightness, null);
  for (const brightness of [null, 101, -1, '80']) {
    assert.equal(parseControls(JSON.stringify({ ...snapshot, brightness }))?.brightness, null);
  }
  assert.equal(parseControls('bad'), null);
  assert.equal(parseControls('{}'), null);
});

test('watcher reports unavailable and releases its process exactly once', async () => {
  const samples: Array<number | null> = [];
  let stops = 0;
  let output!: (line: string) => void;
  const stop = startBrightnessWatch(x => samples.push(x), async (path, args) => {
    assert.equal(path, program);
    assert.match(args.at(-1)!, /Watch-Brightness\.ps1"$/);
    return {
      kill: () => { stops++; },
      onStdout: cb => { output = cb; },
      onExit() {}, onStderr() {},
    };
  });
  await Promise.resolve();
  for (const line of ['brightness:70\r\n', 'foo', 'brightness:110', 'brightness:unavailable', 'brightness:0']) {
    output(line);
  }
  stop();
  stop();
  output('brightness:10');
  assert.equal(stops, 1);
  assert.deepEqual(samples, [70, null, 0]);
});

test('watcher hides controls on a failed spawn and on exit', async () => {
  const samples: Array<number | null> = [];
  const report = (x: number | null) => samples.push(x);
  startBrightnessWatch(report, async () => { throw new Error('unavailable'); });
  startBrightnessWatch(report, async () => ({
    kill() {}, onStdout() {}, onStderr() {},
    onExit(cb) { cb({ exitCode: 1, signal: null }); },
  }));
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(samples, [null, null]);
});

test('cleanup before the watcher starts prevents any later subscriptions', async () => {
  let killed = false;
  const stop = startBrightnessWatch(() => assert.fail('Unexpected reading'), async () => ({
    kill() { killed = true; },
    onStdout() { assert.fail('Unexpected subscription'); },
    onExit() {}, onStderr() {},
  }));
  stop();
  await Promise.resolve();
  assert.equal(killed, true);
});
