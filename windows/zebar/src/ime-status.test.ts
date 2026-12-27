import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseImeStatus, startImeMonitor } from './ime-status';

test('accepts only the Windows IME probe states', () => {
  assert.equal(parseImeStatus('kana\r\n'), 'kana');
  assert.equal(parseImeStatus('direct'), 'direct');
  assert.equal(parseImeStatus('unknown'), 'unknown');
  assert.equal(parseImeStatus('garbage'), null);
});

test('updates the indicator from the probe and clears it on exit', async () => {
  let emit = (_line: string) => {};
  let exit = () => {};
  let killed = 0;
  const states: string[] = [];
  const stop = startImeMonitor(status => states.push(status), async () => ({
    onStdout(callback) { emit = callback; },
    onExit(callback) { exit = callback; },
    kill() { killed++; },
  }));
  await Promise.resolve();
  emit('kana');
  emit('invalid');
  emit('direct');
  exit();
  stop();
  emit('kana');
  assert.deepEqual(states, ['kana', 'direct', 'unknown']);
  assert.equal(killed, 0);
});

test('stops a probe that starts after the bar has already closed', async () => {
  let killed = 0;
  const stop = startImeMonitor(() => assert.fail('Bar already closed'), async () => ({
    onStdout() { assert.fail('Unexpected subscription'); },
    onExit() { assert.fail('Unexpected subscription'); },
    kill() { killed++; },
  }));
  stop();
  await Promise.resolve();
  assert.equal(killed, 1);
});
