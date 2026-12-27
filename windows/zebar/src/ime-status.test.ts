import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseImeStatus, startImeMonitor } from './ime-status';

test('accepts only the Windows IME probe states', () => {
  assert.deepEqual(parseImeStatus('{"mode":"kana","profile":"Google 日本語入力"}\r\n'), {
    mode: 'kana', profile: 'Google 日本語入力',
  });
  assert.deepEqual(parseImeStatus('{"mode":"direct","profile":"Google 日本語入力"}'), {
    mode: 'direct', profile: 'Google 日本語入力',
  });
  assert.deepEqual(parseImeStatus('{"mode":"direct","profile":"English"}'), {
    mode: 'direct', profile: 'English',
  });
  assert.deepEqual(parseImeStatus('{"mode":"unknown","profile":null}'), {
    mode: 'unknown', profile: null,
  });
  assert.equal(parseImeStatus('garbage'), null);
  assert.equal(parseImeStatus('null'), null);
  assert.equal(parseImeStatus('{"mode":"kana","profile":12}'), null);
});

test('updates the indicator from the probe and clears it on exit', async () => {
  let emit = (_line: string) => {};
  let exit = () => {};
  let killed = 0;
  const states: string[] = [];
  const stop = startImeMonitor(status => states.push(status.mode), async () => ({
    onStdout(callback) { emit = callback; },
    onExit(callback) { exit = callback; },
    kill() { killed++; },
  }));
  await Promise.resolve();
  emit('{"mode":"kana","profile":"Google Japanese Input"}');
  emit('invalid');
  emit('{"mode":"direct","profile":"English"}');
  exit();
  stop();
  emit('{"mode":"kana","profile":"Google Japanese Input"}');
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
