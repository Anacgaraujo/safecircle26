// One-off, after deploying syncLookups (audit finding H2): writes
// lookups/{hash} for every existing account and removes emailHash, phoneHash
// and settings from the public users/{uid} docs.
//
//   cd functions
//   gcloud auth application-default login   # once, as a project owner
//   GCLOUD_PROJECT=<project-id> node scripts/backfill_lookups.js
//
// Safe to run again: accounts already done are left as they are.
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

initializeApp();
const { syncUser } = require('../lookups');

async function main() {
  const db = getFirestore();
  let done = 0;
  let failed = 0;
  let last = null;
  for (;;) {
    let q = db.collection('users').orderBy('__name__').limit(200);
    if (last) q = q.startAfter(last);
    const page = await q.get();
    if (page.empty) break;
    for (const user of page.docs) {
      try {
        const profile = await db.doc(`users/${user.id}/private/profile`).get();
        const data = profile.exists ? profile.data() : null;
        await syncUser(db, user.id, { before: data, after: data });
        done++;
      } catch (e) {
        failed++;
        console.error(`${user.id}: ${e.message}`);
      }
    }
    last = page.docs[page.docs.length - 1];
    console.log(`${done} accounts done, ${failed} failed`);
  }
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
