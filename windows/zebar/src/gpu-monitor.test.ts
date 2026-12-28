import assert from 'node:assert/strict';
import test from 'node:test';
import {
  NVIDIA_SMI_ARGS,
  NVIDIA_SMI_PROGRAM,
  parseGpuMetrics,
  startGpuMonitor,
  type GpuShellProcess,
} from './gpu-monitor';

test('parseGpuMetrics accepts safe NVIDIA usage and temperature output', () => {
  assert.deepEqual(parseGpuMetrics('47, 62\n'), { usage: 47, temperature: 62 });
  assert.deepEqual(parseGpuMetrics('100, 0'), { usage: 100, temperature: 0 });
  assert.equal(parseGpuMetrics('-1, 50'), null);
  assert.equal(parseGpuMetrics('101, 50'), null);
  assert.equal(parseGpuMetrics('50, 151'), null);
  assert.equal(parseGpuMetrics('not supported'), null);
});

test('parseGpuMetrics rejects missing CSV values instead of reporting zero', () => {
  for (const line of [', 60', '40, ', ',', ' , ']) {
    assert.equal(parseGpuMetrics(line), null, line);
  }
});

test('startGpuMonitor uses the pinned command and stops its process', async () => {
  let stdout: ((line: string) => void) | undefined;
  let killed = false;
  const process: GpuShellProcess = {
    kill: () => { killed = true; },
    onExit: () => undefined,
    onStderr: () => undefined,
    onStdout: callback => { stdout = callback; },
  };
  const calls: Array<{ program: string; args: readonly string[] }> = [];
  const values: Array<{ usage: number; temperature: number | null } | null> = [];

  const stop = startGpuMonitor(values.push.bind(values), async (program, args) => {
    calls.push({ program, args });
    return process;
  });
  await Promise.resolve();
  stdout?.('73, 61');

  assert.deepEqual(calls, [{ program: NVIDIA_SMI_PROGRAM, args: NVIDIA_SMI_ARGS }]);
  assert.deepEqual(values, [{ usage: 73, temperature: 61 }]);
  stop();
  stop();
  assert.equal(killed, true);
});

test('startGpuMonitor clears stale usage when the process exits', async () => {
  let exit: ((status: {
    exitCode: number | null;
    signal: number | null;
  }) => void) | undefined;
  const values: Array<{ usage: number; temperature: number | null } | null> = [];
  startGpuMonitor(values.push.bind(values), async () => ({
    kill: () => undefined,
    onExit: callback => { exit = callback; },
    onStderr: () => undefined,
    onStdout: () => undefined,
  }));
  await Promise.resolve();
  exit?.({ exitCode: 1, signal: null });

  assert.deepEqual(values, [null]);
});

test('startGpuMonitor reports unavailable when spawning fails', async () => {
  const values: Array<{ usage: number; temperature: number | null } | null> = [];
  startGpuMonitor(values.push.bind(values), async () => {
    throw new Error('unavailable');
  });
  await Promise.resolve();
  await Promise.resolve();

  assert.deepEqual(values, [null]);
});

test('startGpuMonitor kills a process that resolves after cleanup', async () => {
  let resolveProcess: ((process: GpuShellProcess) => void) | undefined;
  let killed = false;
  const spawned = new Promise<GpuShellProcess>(resolve => { resolveProcess = resolve; });
  const stop = startGpuMonitor(() => undefined, async () => spawned);

  stop();
  resolveProcess?.({
    kill: () => { killed = true; },
    onExit: () => undefined,
    onStderr: () => undefined,
    onStdout: () => undefined,
  });
  await spawned;
  await new Promise(resolve => setImmediate(resolve));

  assert.equal(killed, true);
});

test('GPU telemetry separates unsupported power from the enforced limit', () => {
  assert.deepEqual(parseGpuMetrics('41, 50.84, 5649, 8188, [N/A], 115.00'), {
    usage: 41, temperature: 51, usedMiB: 5649, totalMiB: 8188, watts: null, limit: 115,
  });
  assert.equal(parseGpuMetrics('20, 48, 4000, 8100, 43.52, 115')?.watts, 43.52);
  assert.equal(parseGpuMetrics('20, 48, -1, 8100, , 115')?.usedMiB, null);
  assert.equal(parseGpuMetrics('20, 48, 4000, 8100, , 115')?.watts, null);
});

test('Surface samples expose usage without inventing a temperature', () => {
  assert.deepEqual(parseGpuMetrics('engine:38'), { usage: 38, temperature: null });
  for (const sample of ['engine:', 'engine:-1', 'engine:101', 'engine:NaN', '38']) {
    assert.equal(parseGpuMetrics(sample), null);
  }
});

test('Surface monitor clears stale usage and resumes after counter loss', async () => {
  const values: unknown[] = [];
  let send = (_line: string) => {};
  const stop = startGpuMonitor(value => values.push(value), async (program, args) => {
    assert.ok(program.endsWith('powershell.exe'));
    assert.ok(args.at(-1)?.endsWith('Watch-GpuUsage.ps1"'));
    return {
      kill() {}, onExit() {}, onStderr() {},
      onStdout(callback) { send = callback; },
    };
  }, 'surface');
  await Promise.resolve();
  send('engine:9');
  send('engine:unavailable');
  send('engine:16');
  stop();
  assert.deepEqual(values, [{ usage: 9, temperature: null }, null, { usage: 16, temperature: null }]);
});
