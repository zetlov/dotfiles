import test from 'node:test';
import assert from 'node:assert/strict';
import { isTelemetry, parseProcesses, topProcesses, chartPath, gib } from './system-model';

test('CPU and private memory rank independently, preserving input order', () => {
  const a = { name: 'a', pid: 1, cpu: 5, bytes: 1024 };
  const b = { name: 'b', pid: 2, cpu: 90, bytes: 32 };
  const rows = parseProcesses(JSON.stringify([a, b]));
  assert.deepEqual(rows, [a, b]);
  assert.equal(topProcesses(rows!, 'cpu')[0].name, 'b');
  assert.equal(topProcesses(rows!, 'bytes')[0].name, 'a');
  assert.deepEqual(rows, [a, b]);
  assert.equal(gib(2 ** 30), '1.0');
  assert.equal(gib(undefined), '—');
  for (const invalid of [{cpu:101}, {pid:0}, {bytes:-5}, {name:''}]) {
    assert.equal(parseProcesses(JSON.stringify([{...a,...invalid}])), null);
  }
  assert.equal(parseProcesses('oops'), null);
});

test('chart keeps latest sample on right and scale fixed across startup', () => {
  assert.equal(chartPath([]), '');
  assert.equal(chartPath([0, 100]), 'M280 100 L290 0');
  assert.equal(chartPath(Array(31).fill(50)).startsWith('M0 50 '), true);
});

test('accepts integrated graphics usage without temperature', () => {
  const sample = {
    cpu: 2, cores: 8, threads: 8, ram: 34, used: 4, total: 12,
    gpu: { usage: 43, temperature: null }, cpuHistory: [], ramHistory: [], gpuHistory: [43],
  };
  assert.ok(isTelemetry(sample));
  assert.ok(!isTelemetry({ ...sample, gpu: { usage: 135, temperature: null } }));
});
