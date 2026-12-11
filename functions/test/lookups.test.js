const { test } = require('node:test');
const assert = require('node:assert/strict');

const { lookupHashes, lookupChanges } = require('../lookups');
const { lookupHash } = require('../connections');

test('lookups hash the lowercased email and the E.164 phone, like the app', () => {
  assert.deepEqual(lookupHashes({ email: ' Ana@Example.com ', phone: '+1 (415) 555-2671' }), [
    lookupHash('ana@example.com'),
    lookupHash('+14155552671'),
  ]);
  assert.deepEqual(lookupHashes({ email: '', phone: 'not a number' }), []);
  assert.deepEqual(lookupHashes({}), []);
});

test('only hashes no longer wanted are released', () => {
  assert.deepEqual(lookupChanges(['a', 'b'], ['b', 'c']), { claim: ['b', 'c'], release: ['a'] });
  assert.deepEqual(lookupChanges(['a'], []), { claim: [], release: ['a'] });
});
