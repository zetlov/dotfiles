import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  createMonitorProfileCommand,
  createMonitorProfileProbeCommand,

  monitorProfiles,
  probeMonitorProfiles,
  applyMonitorProfile,
} from './monitor-profiles';

test('applyMonitorProfile waits for command completion and allows reapplying', async () => {
  const calls: Array<{ program: string; args: readonly string[] }> = [];
  let complete: ((result: { code: number }) => void) | undefined;
  const pending = new Promise<{ code: number }>(resolve => { complete = resolve; });
  let settled = false;
  const execute = async (program: string, args: readonly string[]) => {
    calls.push({ program, args });
    return pending;
  };

  const applied = applyMonitorProfile('right-only', execute).then(() => {
    settled = true;
  });
  await Promise.resolve();
  assert.equal(settled, false);
  complete?.({ code: 0 });
  await applied;
  await applyMonitorProfile('right-only', execute);
  assert.deepEqual(calls, [
    createMonitorProfileCommand('right-only'),
    createMonitorProfileCommand('right-only'),
  ]);
});

test('applyMonitorProfile rejects command failures and invalid profiles', async () => {
  for (const code of [1, null]) {
    await assert.rejects(
      applyMonitorProfile('all', async () => ({ code })),
      /Monitor profile switch failed/,
    );
  }
  await assert.rejects(
    applyMonitorProfile('all', async () => { throw new Error('unavailable'); }),
    /unavailable/,
  );
  await assert.rejects(
    applyMonitorProfile('unexpected', async () => { assert.fail('must not execute'); }),
    /Unknown monitor profile/,
  );
});

test('offers the four-display choices while preserving the three-display menu', () => {
  assert.deepEqual(monitorProfiles.four.map(profile => profile.name), [
    'all', 'center-only', 'left-only', 'left-center',
  ]);
  assert.deepEqual(monitorProfiles.three.map(profile => profile.name), [
    'all', 'left-center', 'right-only',
  ]);
});

test('createMonitorProfileCommand builds a fixed PowerShell invocation', () => {
  assert.deepEqual(createMonitorProfileCommand('left-center'), {
    program:
      'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
    args: [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      '& "$env:LOCALAPPDATA\\dotfiles\\monitor-profiles\\' +
        'Switch-MonitorProfile.ps1" -Name left-center',
    ],
  });
});

test('createMonitorProfileCommand rejects arbitrary profile names', () => {
  assert.throws(
    () => createMonitorProfileCommand('../unexpected'),
    /Unknown monitor profile/,
  );
});

test('probes the configured layout and actual profile independently of display count', async () => {
  for (const current of ['center-only', 'left-only', null]) {
    assert.deepEqual(
      await probeMonitorProfiles(async () => ({
        code: 0, stdout: JSON.stringify({ Layout: 'four', Current: current }),
      })),
      { layout: 'four', current },
    );
  }
  assert.equal(await probeMonitorProfiles(async () => ({ code: 1 })), null);
  assert.equal(await probeMonitorProfiles(async () => ({ code: 0, stdout: 'invalid' })), null);
  assert.equal(await probeMonitorProfiles(async () => { throw new Error('unavailable'); }), null);
});

test('the generated command matches the Zebar shell allowlist', () => {
  const pack = JSON.parse(
    readFileSync(new URL('../zpack.json', import.meta.url), 'utf8'),
  );
  const allowedCommand = pack.widgets[0].privileges.shellCommands.find(
    (entry: { argsRegex: string }) => entry.argsRegex.includes('-Name'),
  );
  for (const name of ['all', 'center-only', 'left-only', 'left-center', 'right-only']) {
    const command = createMonitorProfileCommand(name);
    assert.equal(command.program, allowedCommand.program);
    assert.match(command.args.join(' '), new RegExp(allowedCommand.argsRegex));
  }
});

test('the probe command matches the Zebar shell allowlist', () => {
  const pack = JSON.parse(
    readFileSync(new URL('../zpack.json', import.meta.url), 'utf8'),
  );
  const allowedCommand = pack.widgets[0].privileges.shellCommands.find(
    (entry: { argsRegex: string }) => entry.argsRegex.includes('-Status'),
  );
  const command = createMonitorProfileProbeCommand();

  assert.equal(command.program, allowedCommand.program);
  assert.match(
    command.args.join(' '),
    new RegExp(allowedCommand.argsRegex),
  );
});
