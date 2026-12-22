import { test } from 'node:test';
import assert from 'node:assert/strict';
import { connectLoop, Failure } from './connect.ts';

/** Each step is one attempt: 'ok', or [connection status, VM state]. The last one repeats. */
function world(steps: ('ok' | [number, string?])[], wakeStatus: number, wake = false) {
  const log: string[] = [];
  let clock = 0, i = 0;
  const run = () => connectLoop<string>({
    connect: async (seen) => {
      const step = steps[Math.min(i++, steps.length - 1)]!;
      seen(step === 'ok' ? 'RUNNING' : step[1], async () => { log.push('wake'); return wakeStatus; });
      if (step === 'ok') return 'client';
      throw Object.assign(new Error(`HTTP ${step[0]}`), { code: step[0] });
    },
    status: (e) => (e as { code?: number }).code ?? 0,
    until: 90_000, wake, emit: (type) => { log.push(type); },
    now: () => clock, sleep: async (ms) => { clock += ms; },
  });
  return { run, log, elapsed: () => clock };
}
const failsWith = (code: string, text: RegExp) => (e: unknown) => e instanceof Failure && e.code === code && text.test(e.message);

test('a sleeping Muse that refuses to be woken is reported at once, with what to do', async () => {
  const w = world([[502, 'SUSPENDED']], 401);
  await assert.rejects(w.run(), failsWith('unavailable', /Muse śpi.*--wake/));
  assert.equal(w.elapsed(), 0);
});
test('with wake it asks for the app once, asks the server once, and says when it is up', async () => {
  const w = world([[502, 'SUSPENDED'], [502, 'SUSPENDED'], [502, 'RUNNING'], 'ok'], 401, true);
  assert.equal(await w.run(), 'client');
  assert.deepEqual(w.log, ['wake', 'asleep', 'awake']);
});
test('with wake that does not help it gives up and still says Muse is asleep', async () => {
  const w = world([[502, 'SUSPENDED']], 401, true);
  await assert.rejects(w.run(), failsWith('unavailable', /Muse śpi/));
  assert.ok(w.elapsed() >= 80_000 && w.elapsed() <= 90_000);
});
test('a server that accepts the wake needs no app', async () => {
  const w = world([[502, 'SUSPENDED'], 'ok'], 200, true);
  assert.equal(await w.run(), 'client');
  assert.deepEqual(w.log, ['wake']);
});
test('a wake that fails for another reason is tried again', async () => {
  const w = world([[502, 'SUSPENDED'], [502, 'SUSPENDED'], 'ok'], 503);
  assert.equal(await w.run(), 'client');
  assert.deepEqual(w.log, ['wake', 'wake']);
});
test('a 502 from a running Muse is a passing fault: keep trying, name the fault', async () => {
  const w = world([[502, 'RUNNING']], 401);
  await assert.rejects(w.run(), failsWith('unavailable', /HTTP 502/));
  assert.ok(w.elapsed() > 80_000);
});
test('rejected pairing and rate limit end at once', async () => {
  await assert.rejects(world([[403]], 401).run(), failsWith('unavailable', /sparuj/));
  await assert.rejects(world([[429]], 401).run(), failsWith('limit', /liczbę połączeń/));
});
