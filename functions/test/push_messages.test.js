const test = require('node:test');
const assert = require('node:assert/strict');
const { alertPush, allClearPush, invitePush, placePush } = require('../push_messages');

const ana = { fromName: 'Ana Souza', location: 'Union Square' };

test('SOS and missed check-in pushes', () => {
  assert.deepEqual(alertPush({ ...ana, type: 'sos' }), {
    title: 'SafeCircle EMERGENCY',
    body: 'Ana Souza pressed SOS near Union Square and needs help. Tap to see where they are.',
  });
  assert.equal(
    alertPush({ ...ana, type: 'overdue', detail: 'Arrive at work' }).body,
    'Ana Souza missed a check-in ("Arrive at work") and has not confirmed they are OK. Tap to see their last location.',
  );
});

test('the panic push says not to call back', () => {
  const p = alertPush({ ...ana, type: 'panic' });
  assert.match(p.body, /silent panic PIN/);
  assert.match(p.body, /Do NOT call or text Ana\./);
});

test('other alert types are not pushed', () => {
  assert.equal(alertPush({ ...ana, type: 'checkin' }), null);
  assert.equal(alertPush(null), null);
});

test('all-clear only for SOS and missed check-ins', () => {
  assert.equal(allClearPush({ ...ana, type: 'sos' }).body, "Ana Souza's SOS is resolved. They're OK.");
  assert.equal(allClearPush({ ...ana, type: 'panic' }), null);
});

test('invitation push', () => {
  assert.equal(
    invitePush({ fromName: 'Ana Souza', circleName: 'Family' }).body,
    'Ana Souza invited you to their circle "Family". Tap to answer.',
  );
  assert.equal(invitePush({}).body, 'Someone invited you to their circle. Tap to answer.');
});

test('arrivals and departures', () => {
  const e = { userName: 'Ana Souza', placeName: 'Home' };
  assert.deepEqual(placePush({ ...e, type: 'arrive' }), { title: 'SafeCircle', body: 'Ana arrived at Home' });
  assert.equal(placePush({ ...e, type: 'leave' }).body, 'Ana left Home');
  assert.equal(placePush({ ...e, type: 'lowBattery' }), null);
  assert.equal(placePush({ ...e, type: 'arrive', placeName: '' }), null);
});

const { journeyStartPush, journeyAudience } = require('../push_messages');

test('journey start push', () => {
  const j = { status: 'active', ownerName: 'Ana Souza', circleName: 'Family', note: '' };
  assert.deepEqual(journeyStartPush(j), {
    title: 'SafeCircle',
    body: 'Ana Souza started a journey with "Family". Tap to follow along.',
  });
  assert.equal(
    journeyStartPush({ ...j, note: 'Walking home' }).body,
    'Ana Souza started a journey ("Walking home") with "Family". Tap to follow along.',
  );
  assert.equal(journeyStartPush({ ...j, status: 'finished' }), null);
  assert.equal(journeyStartPush(null), null);
});

test('journey start goes only to watchers in the circle', () => {
  const circle = { ownerId: 'ana', memberIds: ['ana', 'bia', 'caio'] };
  const j = { ownerId: 'ana', watcherIds: ['bia', 'caio', 'stranger', 'ana', 'bia'] };
  assert.deepEqual(journeyAudience(j, circle), ['bia', 'caio']);
  // Owner of the circle is pushed when a member travels.
  assert.deepEqual(journeyAudience({ ownerId: 'bia', watcherIds: ['ana'] }, circle), ['ana']);
  // Traveler not in the circle: nobody.
  assert.deepEqual(journeyAudience({ ownerId: 'x', watcherIds: ['bia'] }, circle), []);
  assert.deepEqual(journeyAudience(j, null), []);
});
