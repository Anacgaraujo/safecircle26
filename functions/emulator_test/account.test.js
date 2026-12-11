// deleteUserData (account.js, audit finding H3) against the Firestore
// emulator. Run with: cd functions && npm run test:emulator (needs Java 21).
const { test, before, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-safecircle-rules';
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const { deleteUserData } = require('../account');

const db = getFirestore();

async function clear() {
  const res = await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`,
    { method: 'DELETE' },
  );
  assert.ok(res.ok, 'could not clear the emulator');
}

const exists = async (path) => (await db.doc(path).get()).exists;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'run under the Firestore emulator');
});

beforeEach(async () => {
  await clear();
  const docs = {
    'users/ana': { name: 'Ana' },
    'users/ana/private/profile': { email: 'ana@example.com', phone: '+14155552671' },
    'users/ana/private/push': { tokens: ['t'] },
    'users/ana/contacts/c1': { name: 'Mom' },
    'circles/mine': { ownerId: 'ana', memberIds: ['ana', 'bo'] },
    'circles/mine/smsInvites/+14155550001': { at: 1 },
    'circles/theirs': {
      ownerId: 'bo',
      memberIds: ['bo', 'ana'],
      members: [{ uid: 'ana', name: 'Ana' }, { name: 'Gran' }],
    },
    'circles/invited': { ownerId: 'cy', memberIds: ['cy'], invitedUids: ['ana', 'dee'] },
    'places/p1': { circleId: 'mine', createdBy: 'bo' },
    'places/p2': { circleId: 'theirs', createdBy: 'ana' },
    'places/p3': { circleId: 'theirs', createdBy: 'bo' },
    'journeys/j1': { ownerId: 'ana' },
    'alerts/a1': { fromUid: 'ana' },
    'alertTexts/a1': { fromUid: 'ana' },
    'invites/i1': { fromUid: 'ana' },
    'invites/i2': { toUid: 'ana' },
    'invites/i3': { toEmail: 'ana@example.com' },
    'trips/t1': { userId: 'ana' },
    'activity/x1': { userId: 'ana' },
    'status/ana': { lat: 1 },
    'smsQuota/ana': { count: 1 },
    'smsQuotaEmergency/ana': { count: 1 },
    'contactTexts/ana_+14155550001': { at: 1 },
    'contactTexts/anabel_+14155550001': { at: 1 },
    'lookups/h1': { uid: 'ana' },
    'lookups/h2': { uid: 'bo' },
    'users/bo': { name: 'Bo' },
    'journeys/j2': { ownerId: 'bo' },
  };
  await Promise.all(Object.entries(docs).map(([p, d]) => db.doc(p).set(d)));
});

test('H3: everything stored for the account is deleted', async () => {
  await deleteUserData(db, 'ana', { email: 'ana@example.com' });
  for (const p of [
    'users/ana', 'users/ana/private/profile', 'users/ana/private/push', 'users/ana/contacts/c1',
    'circles/mine', 'circles/mine/smsInvites/+14155550001', 'places/p1', 'places/p2',
    'journeys/j1', 'alerts/a1', 'alertTexts/a1', 'invites/i1', 'invites/i2', 'invites/i3',
    'trips/t1', 'activity/x1', 'status/ana', 'smsQuota/ana', 'smsQuotaEmergency/ana',
    'contactTexts/ana_+14155550001', 'lookups/h1',
  ]) {
    assert.equal(await exists(p), false, `${p} is left`);
  }
});

test('other people and their circles stay, without the deleted account', async () => {
  await deleteUserData(db, 'ana', { email: 'ana@example.com' });
  for (const p of ['users/bo', 'journeys/j2', 'places/p3', 'lookups/h2', 'contactTexts/anabel_+14155550001']) {
    assert.equal(await exists(p), true, `${p} was deleted`);
  }
  const theirs = (await db.doc('circles/theirs').get()).data();
  assert.deepEqual(theirs.memberIds, ['bo']);
  assert.deepEqual(theirs.members, [{ name: 'Gran' }]);
  const invited = (await db.doc('circles/invited').get()).data();
  assert.deepEqual(invited.invitedUids, ['dee']);
});

test('running it again is harmless', async () => {
  await deleteUserData(db, 'ana', { email: 'ana@example.com' });
  await deleteUserData(db, 'ana', { email: 'ana@example.com' });
  assert.equal(await exists('users/ana'), false);
});
