// Finding an account by email or phone (audit finding H2).
//
// The app used to write `emailHash` and `phoneHash` on the public
// users/{uid} doc and query the whole collection for them, so every signed-in
// user could list everyone's hashes and recover their phone numbers offline.
// Now only this function writes them, as lookups/{hash} = { uid } docs that
// the app can fetch one at a time by exact hash but never list.
//
// The email comes from Firebase Auth, never from what the app wrote, and a
// hash already held by another account is never taken over: an account
// can't make itself the one found for someone else's email or number.
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const logger = require('firebase-functions/logger');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');

const { lookupHash } = require('./connections');
const { toE164 } = require('./invite_texts');

/** Fields the public users/{uid} doc must no longer carry. */
const PRIVATE_FIELDS = ['emailHash', 'phoneHash', 'settings'];

/** The profile phone in E.164, as the app hashes it (lookup_hash.dart). */
function profileE164(phone) {
  const raw = String(phone || '').trim();
  if (!raw) return null;
  return toE164(raw, 'US');
}

/** The lookup hashes an account should own, from its email and phone. */
function lookupHashes({ email, phone }) {
  const out = [];
  const e = String(email || '').trim().toLowerCase();
  if (e) out.push(lookupHash(e));
  const p = profileE164(phone);
  if (p) out.push(lookupHash(p));
  return out;
}

/** Which hashes to claim and which to release, given what changed. */
function lookupChanges(before, after) {
  const keep = new Set(after);
  return { claim: [...keep], release: before.filter((h) => !keep.has(h)) };
}

async function authEmail(uid) {
  try {
    return (await getAuth().getUser(uid)).email || '';
  } catch (e) {
    return ''; // The account is gone: own nothing.
  }
}

/**
 * Brings `uid`'s lookups in line with its profile. `before` is the profile
 * as it was (to release a phone that changed), `after` as it is now (null
 * once deleted).
 */
async function syncUser(db, uid, { before, after }) {
  const email = after ? await authEmail(uid) : '';
  const wanted = lookupHashes({ email, phone: after && after.phone });
  const had = lookupHashes({ email: before && before.email, phone: before && before.phone });
  const { claim, release } = lookupChanges(had, wanted);

  const taken = await db.runTransaction(async (tx) => {
    const refs = [...claim, ...release].map((h) => db.doc(`lookups/${h}`));
    const docs = refs.length ? await tx.getAll(...refs) : [];
    const owner = new Map(docs.map((d) => [d.id, d.exists ? d.get('uid') : null]));
    const held = [];
    for (const h of claim) {
      const o = owner.get(h);
      if (!o) tx.set(db.doc(`lookups/${h}`), { uid, at: FieldValue.serverTimestamp() });
      else if (o !== uid) held.push(h);
    }
    for (const h of release) if (owner.get(h) === uid) tx.delete(db.doc(`lookups/${h}`));
    return held;
  });
  if (taken.length) logger.warn('Lookup held by another account', { uid, count: taken.length });

  // Old app builds still write these on the public doc: remove them.
  const user = db.doc(`users/${uid}`);
  const snap = await user.get();
  if (snap.exists) {
    const strip = {};
    for (const f of PRIVATE_FIELDS) if (snap.get(f) !== undefined) strip[f] = FieldValue.delete();
    const settings = snap.get('settings');
    if (settings && typeof settings === 'object') {
      await db.doc(`users/${uid}/private/settings`).set(settings, { merge: true });
    }
    if (Object.keys(strip).length) await user.update(strip);
  }
}

exports.syncLookups = onDocumentWritten(
  { document: 'users/{uid}/private/profile', maxInstances: 10 },
  async (event) => {
    const before = event.data.before.exists ? event.data.before.data() : null;
    const after = event.data.after.exists ? event.data.after.data() : null;
    await syncUser(getFirestore(), event.params.uid, { before, after });
  },
);

/** Old app builds rewrite the hashes on users/{uid}: strip them again. */
exports.stripPublicHashes = onDocumentWritten(
  { document: 'users/{uid}', maxInstances: 10 },
  async (event) => {
    const after = event.data.after.exists ? event.data.after.data() : null;
    if (!after || !PRIVATE_FIELDS.some((f) => after[f] !== undefined)) return;
    const db = getFirestore();
    const profile = await db.doc(`users/${event.params.uid}/private/profile`).get();
    const data = profile.exists ? profile.data() : null;
    await syncUser(db, event.params.uid, { before: data, after: data });
  },
);

module.exports.syncUser = syncUser;
module.exports.lookupHashes = lookupHashes;
module.exports.lookupChanges = lookupChanges;
