import test from 'node:test';
import assert from 'node:assert/strict';
import { probe, verdict } from '../src/judge.mjs';
import { handler } from '../app/index.mjs';

const sequence = (results) => { let i = 0; return async () => results[i++ % results.length]; };

test('only the candidate version is judged', async () => {
  const invoke = sequence([{ version: '1', failed: true }, { version: '2', failed: false }]);
  assert.deepEqual(await probe(invoke, { samples: 10, candidate: '2' }), { seen: 5, failed: 0 });
});

test('too little evidence or too many errors is not healthy', () => {
  assert.equal(verdict({ seen: 0, failed: 0 }), false);
  assert.equal(verdict({ seen: 4, failed: 0 }), false);
  assert.equal(verdict({ seen: 20, failed: 1 }), true);
  assert.equal(verdict({ seen: 20, failed: 2 }), false);
});

test('the app fails on demand', async () => {
  process.env.FAIL_RATE = '1';
  await assert.rejects(handler());
  process.env.FAIL_RATE = '0';
  assert.equal((await handler({}, { functionVersion: '3' })).version, '3');
});
