// Firestore rules for circles. Needs the Firestore emulator (Java 21+):
//   cd functions && npm run test:rules
// Covers audit findings C1 (nobody can be put into a circle by someone else)
// and C2 (joining needs an invitation), and that the app's own writes
// (circle_repository.dart) still pass.
const { test, before, after, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, setDoc, updateDoc, getDoc, deleteDoc, arrayUnion, arrayRemove } = require('firebase/firestore');

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-safecircle-rules',
    firestore: { rules: fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8') },
  });
});

after(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
});

const db = (uid) => env.authenticatedContext(uid).firestore();

const ana = { name: 'Ana', email: 'ana@example.com', countryCode: 'US', digits: '4155552671' };
const bo = { name: 'Bo', email: 'bo@example.com', countryCode: 'US', digits: '4155552672' };

/** A circle owned by `owner`, as the app leaves it, written without rules. */
async function seedCircle(extra = {}) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'circles/c1'), {
      name: 'Family',
      ownerId: 'owner',
      ownerName: 'Olga',
      members: [ana, bo],
      memberIds: ['owner'],
      ...extra,
    });
  });
}

// Creating

test('the owner creates a circle holding only themselves, as the app does', async () => {
  await assertSucceeds(
    setDoc(doc(db('owner'), 'circles/c1'), {
      name: 'Family', ownerId: 'owner', ownerName: 'Olga', members: [ana], memberIds: ['owner'],
    }),
  );
});

test('C1: a new circle cannot list other people as members', async () => {
  await assertFails(
    setDoc(doc(db('owner'), 'circles/c1'), {
      name: 'Family', ownerId: 'owner', members: [], memberIds: ['owner', 'victim'],
    }),
  );
});

test('C1: a new circle cannot be created already inviting people', async () => {
  await assertFails(
    setDoc(doc(db('owner'), 'circles/c1'), {
      name: 'Family', ownerId: 'owner', members: [], memberIds: ['owner'], invitedUids: ['victim'],
    }),
  );
});

test('a circle cannot be created for someone else', async () => {
  await assertFails(
    setDoc(doc(db('owner'), 'circles/c1'), { name: 'X', ownerId: 'victim', members: [], memberIds: ['victim'] }),
  );
});

// Owner edits

test('the owner renames the circle and edits the people listed', async () => {
  await seedCircle();
  await assertSucceeds(updateDoc(doc(db('owner'), 'circles/c1'), { name: 'Home', members: [ana] }));
});

test('the owner invites someone (invitedUids)', async () => {
  await seedCircle();
  await assertSucceeds(updateDoc(doc(db('owner'), 'circles/c1'), { invitedUids: arrayUnion('ana') }));
});

test('C1: the owner cannot add someone else as a member', async () => {
  await seedCircle();
  await assertFails(updateDoc(doc(db('owner'), 'circles/c1'), { memberIds: arrayUnion('victim') }));
});

test('the owner cannot hand the circle to someone else', async () => {
  await seedCircle({ memberIds: ['owner', 'ana'] });
  await assertFails(updateDoc(doc(db('owner'), 'circles/c1'), { ownerId: 'ana' }));
});

test('the owner removes a member, as removeMember does', async () => {
  await seedCircle({ memberIds: ['owner', 'ana'], invitedUids: [] });
  await assertSucceeds(
    updateDoc(doc(db('owner'), 'circles/c1'), {
      members: [bo],
      memberIds: arrayRemove('ana'),
      invitedUids: arrayRemove('ana'),
    }),
  );
});

test('only the owner deletes the circle', async () => {
  await seedCircle({ memberIds: ['owner', 'ana'] });
  await assertFails(deleteDoc(doc(db('ana'), 'circles/c1')));
  await assertSucceeds(deleteDoc(doc(db('owner'), 'circles/c1')));
});

// Joining

test('an invited person accepts, as acceptInvite does', async () => {
  await seedCircle({ invitedUids: ['ana'] });
  await assertSucceeds(
    updateDoc(doc(db('ana'), 'circles/c1'), {
      memberIds: arrayUnion('ana'),
      invitedUids: arrayRemove('ana'),
    }),
  );
});

test('C2: someone who was not invited cannot join', async () => {
  await seedCircle({ invitedUids: ['ana'] });
  await assertFails(
    updateDoc(doc(db('stranger'), 'circles/c1'), { memberIds: arrayUnion('stranger') }),
  );
});

test('C2: a removed member cannot rejoin on their own', async () => {
  await seedCircle({ invitedUids: [] });
  await assertFails(updateDoc(doc(db('ana'), 'circles/c1'), { memberIds: arrayUnion('ana') }));
});

test('C2: accepting cannot bring in anyone else', async () => {
  await seedCircle({ invitedUids: ['ana'] });
  await assertFails(
    updateDoc(doc(db('ana'), 'circles/c1'), {
      memberIds: arrayUnion('ana', 'friend'),
      invitedUids: arrayRemove('ana'),
    }),
  );
});

test('C2: accepting cannot change the people listed or remove others', async () => {
  await seedCircle({ memberIds: ['owner', 'bo'], invitedUids: ['ana'] });
  await assertFails(
    updateDoc(doc(db('ana'), 'circles/c1'), {
      memberIds: ['ana', 'owner'],
      invitedUids: [],
    }),
  );
  await assertFails(
    updateDoc(doc(db('ana'), 'circles/c1'), {
      memberIds: arrayUnion('ana'),
      invitedUids: arrayRemove('ana'),
      members: [{ ...ana, digits: '2125550000', smsConsent: true }],
    }),
  );
});

// Leaving

test('a member leaves, as leavingUpdate does', async () => {
  await seedCircle({ memberIds: ['owner', 'ana', 'bo'] });
  await assertSucceeds(
    updateDoc(doc(db('ana'), 'circles/c1'), { members: [bo], memberIds: arrayRemove('ana') }),
  );
});

test('leaving cannot remove other members', async () => {
  await seedCircle({ memberIds: ['owner', 'ana', 'bo'] });
  await assertFails(updateDoc(doc(db('ana'), 'circles/c1'), { memberIds: ['owner'] }));
});

test('leaving cannot add or rewrite people in the list', async () => {
  await seedCircle({ memberIds: ['owner', 'ana'] });
  await assertFails(
    updateDoc(doc(db('ana'), 'circles/c1'), {
      members: [{ ...bo, digits: '2125550000' }],
      memberIds: arrayRemove('ana'),
    }),
  );
});

// Reading

test('members, the owner and invited people read the circle; others do not', async () => {
  await seedCircle({ memberIds: ['owner', 'bo'], invitedUids: ['ana'] });
  await assertSucceeds(getDoc(doc(db('owner'), 'circles/c1')));
  await assertSucceeds(getDoc(doc(db('bo'), 'circles/c1')));
  await assertSucceeds(getDoc(doc(db('ana'), 'circles/c1')));
  await assertFails(getDoc(doc(db('stranger'), 'circles/c1')));
});
