// syncUser (lookups.js, audit finding H2) against the Firestore and Auth
// emulators. Run with: cd functions && npm run test:emulator (needs Java 21).
const { test, before, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-safecircle-rules';
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');

initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const { syncUser } = require('../lookups');
const { lookupHash } = require('../connections');

const db = getFirestore();
const project = process.env.GCLOUD_PROJECT;
const ANA_PHONE = '+1 (415) 555-2671';
const ANA_E164 = '+14155552671';

async function clear() {
  const fs = await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${project}/databases/(default)/documents`,
    { method: 'DELETE' },
  );
  const auth = await fetch(
    `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/emulator/v1/projects/${project}/accounts`,
    { method: 'DELETE' },
  );
  assert.ok(fs.ok && auth.ok, 'could not clear the emulators');
}

const owner = async (hash) => {
  const d = await db.doc(`lookups/${hash}`).get();
  return d.exists ? d.get('uid') : null;
};

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'run under the Firestore emulator');
  assert.ok(process.env.FIREBASE_AUTH_EMULATOR_HOST, 'run under the Auth emulator');
});

beforeEach(async () => {
  await clear();
  await getAuth().createUser({ uid: 'ana', email: 'Ana@Example.com' });
  await getAuth().createUser({ uid: 'mallory', email: 'mallory@example.com' });
});

test('an account gets lookups for its sign-in email and phone', async () => {
  const profile = { email: 'ana@example.com', phone: ANA_PHONE };
  await syncUser(db, 'ana', { before: null, after: profile });
  assert.equal(await owner(lookupHash('ana@example.com')), 'ana');
  assert.equal(await owner(lookupHash(ANA_E164)), 'ana');
});

test('H2: hashes and settings are taken off the public doc', async () => {
  await db.doc('users/ana').set({ name: 'Ana', emailHash: 'x', phoneHash: 'y', settings: { mapHome: false } });
  await syncUser(db, 'ana', { before: null, after: { phone: ANA_PHONE } });
  assert.deepEqual((await db.doc('users/ana').get()).data(), { name: 'Ana' });
  assert.deepEqual((await db.doc('users/ana/private/settings').get()).data(), { mapHome: false });
});

test('the email comes from sign-in, not from what the app wrote', async () => {
  await syncUser(db, 'mallory', { before: null, after: { email: 'ana@example.com' } });
  assert.equal(await owner(lookupHash('ana@example.com')), null);
  assert.equal(await owner(lookupHash('mallory@example.com')), 'mallory');
});

test('a phone already held by another account is not taken over', async () => {
  await syncUser(db, 'ana', { before: null, after: { phone: ANA_PHONE } });
  await syncUser(db, 'mallory', { before: null, after: { phone: ANA_PHONE } });
  assert.equal(await owner(lookupHash(ANA_E164)), 'ana');
  // ...and releasing it from mallory's side leaves ana's alone.
  await syncUser(db, 'mallory', { before: { phone: ANA_PHONE }, after: { phone: '' } });
  assert.equal(await owner(lookupHash(ANA_E164)), 'ana');
});

test('a changed phone moves the lookup; a deleted profile removes them', async () => {
  await syncUser(db, 'ana', { before: null, after: { phone: ANA_PHONE } });
  await syncUser(db, 'ana', { before: { phone: ANA_PHONE }, after: { phone: '+1 415 555 2672' } });
  assert.equal(await owner(lookupHash(ANA_E164)), null);
  assert.equal(await owner(lookupHash('+14155552672')), 'ana');

  await syncUser(db, 'ana', {
    before: { email: 'ana@example.com', phone: '+1 415 555 2672' },
    after: null,
  });
  assert.equal(await owner(lookupHash('+14155552672')), null);
  assert.equal(await owner(lookupHash('ana@example.com')), null);
});
