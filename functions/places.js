// Keeps each place's `viewerIds` (who sees it and gets its arrive/leave
// alerts) equal to its circle's current members. The app writes them when a
// place is saved, so without this someone who joins the circle later never
// sees the circle's places or gets their alerts.
const { onDocumentWritten } = require('firebase-functions/v2/firestore');
const logger = require('firebase-functions/logger');
const { getFirestore } = require('firebase-admin/firestore');

/** Everyone in `circle`: its members and its owner, sorted. */
function circleViewers(circle) {
  const ids = new Set((circle && circle.memberIds) || []);
  if (circle && circle.ownerId) ids.add(circle.ownerId);
  return [...ids].filter(Boolean).sort();
}

function sameIds(a, b) {
  const x = [...new Set(a || [])].sort();
  const y = [...new Set(b || [])].sort();
  return x.length === y.length && x.every((id, i) => id === y[i]);
}

/**
 * Brings one place's viewers up to date with its circle. Returns the place's
 * viewers, or null if the place is gone. Places outside a circle are kept.
 */
async function refreshPlaceViewers(db, placeId) {
  const place = await db.doc(`places/${placeId}`).get();
  if (!place.exists) return null;
  const p = place.data();
  if (!p.circleId) return p.viewerIds || [];
  const circle = await db.doc(`circles/${p.circleId}`).get();
  if (!circle.exists) return p.viewerIds || [];
  const viewers = circleViewers(circle.data());
  if (!sameIds(viewers, p.viewerIds)) {
    await place.ref.update({ viewerIds: viewers });
    logger.info('Place viewers refreshed', { placeId, viewers: viewers.length });
  }
  return viewers;
}

/** Someone joined or left a circle: update who sees its places. */
const syncPlaceViewers = onDocumentWritten(
  { document: 'circles/{circleId}', maxInstances: 10 },
  async (event) => {
    const before = event.data.before.exists ? event.data.before.data() : null;
    const after = event.data.after.exists ? event.data.after.data() : null;
    if (!after) return;
    const viewers = circleViewers(after);
    if (before && sameIds(circleViewers(before), viewers)) return;
    const db = getFirestore();
    const { circleId } = event.params;
    const places = await db.collection('places').where('circleId', '==', circleId).get();
    const stale = places.docs.filter((d) => !sameIds(d.data().viewerIds, viewers));
    for (let i = 0; i < stale.length; i += 400) {
      const batch = db.batch();
      for (const d of stale.slice(i, i + 400)) batch.update(d.ref, { viewerIds: viewers });
      await batch.commit();
    }
    if (stale.length) logger.info('Circle places refreshed', { circleId, places: stale.length });
  },
);

module.exports = { circleViewers, sameIds, refreshPlaceViewers, syncPlaceViewers };
