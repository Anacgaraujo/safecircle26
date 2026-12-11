// Who an alert is texted to (audit finding H1), against the Firestore
// emulator. Run with: cd functions && npm run test:emulator (needs Java 21).
const { test, before, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-safecircle-rules';
// Outside a deployed function, params read the environment (unset reads as
// 0), so load the same settings the functions deploy with.
for (const line of require('node:fs').readFileSync(require('node:path').join(__dirname, '..', '.env'), 'utf8').split('\n')) {
  const m = line.match(/^([A-Z_]+)=(.*)$/);
  if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2];
}
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const { _alertRecipients: alertRecipients, _withLocation: withLocation } = require('../emergency');
const { lookupHash } = require('../connections');

const db = getFirestore();

async function clear() {
  const res = await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`,
    { method: 'DELETE' },
  );
  assert.ok(res.ok, 'could not clear the emulator');
}

async function user(uid, phone) {
  await db.doc(`users/${uid}`).set({ name: uid });
  await db.doc(`users/${uid}/private/profile`).set({ phone });
  await db.doc(`lookups/${lookupHash(phone)}`).set({ uid });
}

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'run under the Firestore emulator');
});

beforeEach(async () => {
  await clear();
  await user('me', '+14155550100');
  await user('mom', '+14155550101');
  await user('stranger', '+14155550199');
  await user('contactUser', '+14155550103');
  await db.doc('circles/family').set({
    name: 'Family',
    ownerId: 'mom',
    memberIds: ['mom', 'me'],
    members: [{ name: 'Gran', countryCode: 'US', digits: '4155550102', smsConsent: true }],
  });
  await db.doc('users/me/contacts/c1').set({
    name: 'Contact', countryCode: 'US', digits: '4155550103', smsConsent: true,
  });
  await db.doc('users/me/contacts/c2').set({
    name: 'No consent', countryCode: 'US', digits: '4155550104', smsConsent: false,
  });
});

test('texts contacts, circle members and connected accounts', async () => {
  const phones = await alertRecipients(db, 'me', ['mom', 'contactUser']);
  assert.deepEqual(phones.sort(), ['+14155550101', '+14155550102', '+14155550103']);
});

test('H1: a watcher the sender is not connected to gets no text', async () => {
  const phones = await alertRecipients(db, 'me', ['stranger', 'mom']);
  assert.ok(!phones.includes('+14155550199'), 'stranger was texted');
  assert.ok(phones.includes('+14155550101'));
});

test('H1: someone with no circles or contacts can text no one', async () => {
  await user('attacker', '+14155550666');
  const phones = await alertRecipients(db, 'attacker', ['me', 'mom', 'stranger']);
  assert.deepEqual(phones, []);
});

test('never texts the sender or contacts who did not agree to texts', async () => {
  const phones = await alertRecipients(db, 'me', ['me']);
  assert.ok(!phones.includes('+14155550100'));
  assert.ok(!phones.includes('+14155550104'));
});

test('H4: the SOS text waits briefly for the position the app adds after', async () => {
  const ref = db.doc('alerts/a1');
  await ref.set({ type: 'sos', fromUid: 'me', location: '' });
  setTimeout(() => ref.update({ lat: 37.78, lng: -122.4, location: 'Union Square' }), 150);
  const got = await withLocation(ref, (await ref.get()).data(), { waitMs: 2000, stepMs: 100 });
  assert.equal(got.location, 'Union Square');
  assert.equal(got.lat, 37.78);
});

test('H4: without a position the text still goes, after a short wait', async () => {
  const ref = db.doc('alerts/a2');
  await ref.set({ type: 'sos', fromUid: 'me', location: '' });
  const started = Date.now();
  const got = await withLocation(ref, (await ref.get()).data(), { waitMs: 300, stepMs: 100 });
  assert.equal(got.lat, undefined);
  assert.ok(Date.now() - started < 2000);
});
