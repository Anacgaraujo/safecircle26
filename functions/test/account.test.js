const { test } = require('node:test');
const assert = require('node:assert/strict');

const { isRecentSignIn, withoutMember } = require('../account');

test('deleting needs a sign-in from the last five minutes', () => {
  assert.equal(isRecentSignIn(1000, 1000 + 60), true);
  assert.equal(isRecentSignIn(1000, 1000 + 300), true);
  assert.equal(isRecentSignIn(1000, 1000 + 301), false);
  assert.equal(isRecentSignIn(undefined, 1000), false);
});

test('leaving a circle removes the person by uid or email, and no one else', () => {
  const update = withoutMember(
    { members: [{ uid: 'ana' }, { email: 'Ana@Example.com' }, { uid: 'bo', email: 'bo@example.com' }, { name: 'Gran' }] },
    'ana',
    'ana@example.com',
  );
  assert.deepEqual(update.members, [{ uid: 'bo', email: 'bo@example.com' }, { name: 'Gran' }]);
});
