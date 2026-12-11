// Who a person is really connected to, read on the server. Alerts and
// activity are written by the app, which picks their `watcherIds` and
// `viewerIds`, so the functions that push or text them only trust ids found
// here.
const crypto = require('node:crypto');

const { toE164 } = require('./invite_texts');

/** Same as lookupHash in lib/core/data/lookup_hash.dart. */
function lookupHash(value) {
  return crypto.createHash('sha256').update(`sc:${value}`).digest('hex');
}

/** The account that owns this email or phone hash, from `lookups/{hash}`. */
async function lookupUid(db, hash) {
  const doc = await db.doc(`lookups/${hash}`).get();
  return (doc.exists && doc.get('uid')) || null;
}

/** Accounts belonging to `uid`'s emergency contacts. */
async function contactUids(db, uid, contacts) {
  const docs = contacts || (await db.collection(`users/${uid}/contacts`).get()).docs;
  const phones = docs.map((c) => toE164(c.data().digits, c.data().countryCode)).filter(Boolean);
  const found = await Promise.all(phones.map((p) => lookupUid(db, lookupHash(p))));
  return [...new Set(found.filter((id) => id && id !== uid))];
}

/**
 * The people `uid` may alert: everyone in a circle with them (members and
 * owners) and their emergency contacts who have an account.
 */
async function trustedWatchers(db, uid) {
  const [memberOf, owned, contacts] = await Promise.all([
    db.collection('circles').where('memberIds', 'array-contains', uid).get(),
    db.collection('circles').where('ownerId', '==', uid).get(),
    db.collection(`users/${uid}/contacts`).get(),
  ]);
  const ids = new Set(await contactUids(db, uid, contacts.docs));
  for (const c of [...memberOf.docs, ...owned.docs]) {
    for (const id of c.data().memberIds || []) ids.add(id);
    if (c.data().ownerId) ids.add(c.data().ownerId);
  }
  ids.delete(uid);
  return ids;
}

module.exports = { lookupHash, lookupUid, contactUids, trustedWatchers };
