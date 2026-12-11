// Deleting an account (audit finding H3). The app used to delete what it
// could reach with its own permissions and then the sign-in, swallowing the
// error Firebase gives when the sign-in is not recent: people were told the
// account was gone while the login and much of their data stayed. Now the
// app checks the password again and calls deleteAccount, which deletes
// everything with admin rights and the sign-in last, and only then reports
// success. Running it again finishes a deletion that failed part-way.
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { defineSecret } = require('firebase-functions/params');
const logger = require('firebase-functions/logger');
const { getFirestore, FieldPath, FieldValue } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');

// RevenueCat secret API key (v1), to delete the purchase history tied to the
// account. Set with: firebase functions:secrets:set REVENUECAT_SECRET_KEY
// Enter "none" if you don't use RevenueCat.
const REVENUECAT_SECRET_KEY = defineSecret('REVENUECAT_SECRET_KEY');

/** How recent the sign-in must be: the app signs in again just before. */
const RECENT_SIGN_IN_SECONDS = 5 * 60;

function isRecentSignIn(authTime, nowSeconds = Date.now() / 1000) {
  return typeof authTime === 'number' && nowSeconds - authTime <= RECENT_SIGN_IN_SECONDS;
}

/** The circle after `uid` (and their email) is taken out of it. */
function withoutMember(circle, uid, email) {
  const isMe = (m) =>
    m && (m.uid === uid || (email && String(m.email || '').toLowerCase() === email));
  return {
    members: (circle.members || []).filter((m) => !isMe(m)),
    memberIds: FieldValue.arrayRemove(uid),
    invitedUids: FieldValue.arrayRemove(uid),
  };
}

async function deleteAll(db, query) {
  let n = 0;
  for (;;) {
    const page = await query.limit(300).get();
    if (page.empty) return n;
    const batch = db.batch();
    page.docs.forEach((d) => batch.delete(d.ref));
    await batch.commit();
    n += page.size;
  }
}

/** Deletes everything stored for `uid`. Safe to run again. */
async function deleteUserData(db, uid, { email = '' } = {}) {
  const mail = String(email || '').trim().toLowerCase();
  const circles = db.collection('circles');

  // Circles they own go, with their saved places; in others they are removed.
  const owned = await circles.where('ownerId', '==', uid).get();
  for (const c of owned.docs) {
    await deleteAll(db, db.collection('places').where('circleId', '==', c.id));
    await db.recursiveDelete(c.ref);
  }
  const [memberOf, invitedTo] = await Promise.all([
    circles.where('memberIds', 'array-contains', uid).get(),
    circles.where('invitedUids', 'array-contains', uid).get(),
  ]);
  const others = new Map([...memberOf.docs, ...invitedTo.docs].map((d) => [d.id, d]));
  for (const c of others.values()) await c.ref.update(withoutMember(c.data(), uid, mail));

  const byField = [
    ['journeys', 'ownerId'],
    ['alerts', 'fromUid'],
    ['invites', 'fromUid'],
    ['invites', 'toUid'],
    ['trips', 'userId'],
    ['activity', 'userId'],
    ['places', 'createdBy'],
    ['alertTexts', 'fromUid'],
    ['lookups', 'uid'],
  ];
  for (const [col, field] of byField) await deleteAll(db, db.collection(col).where(field, '==', uid));
  if (mail) await deleteAll(db, db.collection('invites').where('toEmail', '==', mail));
  // contactTexts/{uid}_{phone}
  await deleteAll(
    db,
    db.collection('contactTexts')
      .where(FieldPath.documentId(), '>=', `${uid}_`)
      .where(FieldPath.documentId(), '<', `${uid}_`),
  );
  await Promise.all(
    ['status', 'smsQuota', 'smsQuotaEmergency'].map((col) => db.doc(`${col}/${uid}`).delete()),
  );
  await db.recursiveDelete(db.doc(`users/${uid}`));
}

async function deleteRevenueCatCustomer(uid) {
  const key = (REVENUECAT_SECRET_KEY.value() || '').trim();
  if (!key || key.toLowerCase() === 'none') return;
  const res = await fetch(`https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(uid)}`, {
    method: 'DELETE',
    headers: { Authorization: `Bearer ${key}` },
  });
  if (!res.ok && res.status !== 404) throw new Error(`RevenueCat ${res.status}`);
}

exports.deleteAccount = onCall(
  { secrets: [REVENUECAT_SECRET_KEY], maxInstances: 5, invoker: 'public', timeoutSeconds: 300 },
  async (request) => {
    const uid = request.auth && request.auth.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'Sign in first.');
    if (!isRecentSignIn(request.auth.token.auth_time)) {
      throw new HttpsError('failed-precondition', 'requires-recent-login');
    }
    const db = getFirestore();
    try {
      const user = await getAuth().getUser(uid);
      await deleteUserData(db, uid, { email: user.email });
      await deleteRevenueCatCustomer(uid);
      // The sign-in goes last: until it is gone, the person can retry.
      await getAuth().deleteUser(uid);
    } catch (e) {
      logger.error('Account deletion failed', { uid, error: String(e) });
      throw new HttpsError('internal', 'Could not delete the account. Try again.');
    }
    logger.info('Account deleted', { uid });
    return { deleted: true };
  },
);

module.exports.deleteUserData = deleteUserData;
module.exports.isRecentSignIn = isRecentSignIn;
module.exports.withoutMember = withoutMember;
