const test = require('node:test');
const assert = require('node:assert/strict');
const { circleViewers, sameIds } = require('../places');

test('a circle is seen by its members and owner', () => {
  assert.deepEqual(circleViewers({ ownerId: 'ana', memberIds: ['zach', 'ana'] }), ['ana', 'zach']);
  assert.deepEqual(circleViewers({ ownerId: 'ana' }), ['ana']);
  assert.deepEqual(circleViewers(null), []);
});

test('viewer lists compare without order or duplicates', () => {
  assert.ok(sameIds(['a', 'b'], ['b', 'a', 'a']));
  assert.ok(!sameIds(['a'], ['a', 'zach']));
  assert.ok(sameIds(undefined, []));
});
