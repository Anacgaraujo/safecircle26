// Firestore rules for users and lookups (audit finding H2): one account can
// be opened by uid, but nobody can list accounts or lookups, and only the
// server writes lookups. Run with: cd functions && npm run test:rules
const { test, before, after, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, getDocs, collection, query, where, limit } = require('firebase/firestore');

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-safecircle-users',
    firestore: { rules: fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8') },
  });
});

after(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const fs = ctx.firestore();
    await setDoc(doc(fs, 'users/ana'), { name: 'Ana', emailHash: 'e1', phoneHash: 'p1' });
    await setDoc(doc(fs, 'users/bo'), { name: 'Bo' });
    await setDoc(doc(fs, 'lookups/e1'), { uid: 'ana' });
  });
});

const db = (uid) => env.authenticatedContext(uid).firestore();

test('anyone signed in opens one account by uid, as circles show names', async () => {
  await assertSucceeds(getDoc(doc(db('bo'), 'users/ana')));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'users/ana')));
});

test('H2: nobody can list accounts, with or without a filter', async () => {
  await assertFails(getDocs(collection(db('bo'), 'users')));
  await assertFails(getDocs(query(collection(db('bo'), 'users'), where('phoneHash', '==', 'p1'), limit(1))));
  await assertFails(getDocs(query(collection(db('bo'), 'users'), where('emailHash', '>', ''))));
});

test('a lookup is fetched by its exact hash, never listed', async () => {
  await assertSucceeds(getDoc(doc(db('bo'), 'lookups/e1')));
  await assertSucceeds(getDoc(doc(db('bo'), 'lookups/unknown')));
  await assertFails(getDocs(collection(db('bo'), 'lookups')));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'lookups/e1')));
});

test('H2: the app cannot write lookups, not even its own', async () => {
  await assertFails(setDoc(doc(db('bo'), 'lookups/p2'), { uid: 'bo' }));
  await assertFails(setDoc(doc(db('bo'), 'lookups/e1'), { uid: 'bo' }));
});

test('settings are private', async () => {
  await assertSucceeds(setDoc(doc(db('ana'), 'users/ana/private/settings'), { mapHome: false }));
  await assertSucceeds(getDoc(doc(db('ana'), 'users/ana/private/settings')));
  await assertFails(getDoc(doc(db('bo'), 'users/ana/private/settings')));
});
