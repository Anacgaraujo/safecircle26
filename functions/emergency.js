// Emergency texts: SOS, silent panic, missed journey check-ins, the all-clear
// that follows, and the notice a person gets when added as an emergency
// contact. See docs/SMS.md.
const { onDocumentCreated, onDocumentUpdated, onDocumentWritten } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { defineInt } = require('firebase-functions/params');
const logger = require('firebase-functions/logger');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');

const { TWILIO_SECRETS, sendSms, reserveTexts, reservePerNumber } = require('./sms');
const { contactUids, trustedWatchers } = require('./connections');
const { toE164, hasSmsConsent } = require('./invite_texts');
const {
  alertMessage,
  allClearMessage,
  contactAddedMessage,
  collectPhones,
  profilesToText,
  callBackNumber,
  overdueCheckIn,
  TEXTED_ALERTS,
  ALL_CLEAR_ALERTS,
} = require('./alert_texts');

// Emergency texts have their own budget, separate from invitations.
const EMERGENCY_RECIPIENTS_MAX = defineInt('EMERGENCY_RECIPIENTS_MAX', { default: 15 });
const EMERGENCY_TEXTS_PER_USER = defineInt('EMERGENCY_TEXTS_PER_USER', { default: 60 });
const EMERGENCY_TEXTS_TOTAL = defineInt('EMERGENCY_TEXTS_TOTAL', { default: 1000 });
// How many emergency texts one number can get per day, from all senders.
const EMERGENCY_TEXTS_PER_NUMBER = defineInt('EMERGENCY_TEXTS_PER_NUMBER', { default: 10 });
// Accounts at least this old always get one full alert's worth of texts a
// day, even once the project-wide total is used up.
const EMERGENCY_RESERVE_MIN_AGE_HOURS = defineInt('EMERGENCY_RESERVE_MIN_AGE_HOURS', { default: 24 });
// Shared with invitations: adding contacts is something anyone can repeat.
const DAILY_TEXTS_PER_USER = defineInt('DAILY_TEXTS_PER_USER', { default: 20 });
const DAILY_TEXTS_TOTAL = defineInt('DAILY_TEXTS_TOTAL', { default: 200 });

// Same grace as kCheckInGrace in lib/features/journeys/domain/journey.dart.
const CHECK_IN_GRACE_MS = 5 * 60 * 1000;
const OVERDUE_MAX_AGE_MS = 6 * 60 * 60 * 1000;

const options = { secrets: TWILIO_SECRETS, maxInstances: 10 };

async function profilePhone(db, uid) {
  const snap = await db.doc(`users/${uid}/private/profile`).get();
  return (snap.exists && snap.data().phone) || '';
}

/**
 * Everyone to text when `uid` raises an alert: their emergency contacts
 * first, then the people in their circles, then the accounts watching
 * (`watcherIds`) who have a phone number on their profile. The app writes
 * `watcherIds`, so only people `uid` is really connected to are texted.
 */
async function alertRecipients(db, uid, watcherIds) {
  const [contacts, circles, ownPhone, trusted] = await Promise.all([
    db.collection(`users/${uid}/contacts`).get(),
    db.collection('circles').where('memberIds', 'array-contains', uid).get(),
    profilePhone(db, uid),
    trustedWatchers(db, uid),
  ]);
  const members = [];
  const ownerIds = [];
  for (const c of circles.docs) {
    members.push(...(c.data().members || []));
    if (c.data().ownerId) ownerIds.push(c.data().ownerId);
  }
  // Everyone the sender is connected to: the app no longer waits to list
  // them before writing the alert (audit H4).
  const others = profilesToText({ uid, watcherIds: [...(watcherIds || []), ...trusted], ownerIds, trusted });
  const profiles = others.length
    ? await db.getAll(...others.map((id) => db.doc(`users/${id}/private/profile`)))
    : [];
  return collectPhones(
    [
      contacts.docs.map((d) => d.data()).filter(hasSmsConsent),
      members.filter(hasSmsConsent),
      profiles.filter((p) => p.exists && p.data().phone).map((p) => ({ phone: p.data().phone })),
    ],
    { exclude: [toE164(ownPhone)], max: EMERGENCY_RECIPIENTS_MAX.value() },
  );
}

/** Whether `uid`'s account is old enough for the guaranteed daily reserve. */
async function reserveFor(uid) {
  try {
    const created = Date.parse((await getAuth().getUser(uid)).metadata.creationTime);
    const old = Date.now() - created >= EMERGENCY_RESERVE_MIN_AGE_HOURS.value() * 60 * 60 * 1000;
    return old ? EMERGENCY_RECIPIENTS_MAX.value() : 0;
  } catch (e) {
    logger.warn('Account age unknown: no reserve', { uid, error: String(e) });
    return 0;
  }
}

/**
 * Sends `body` to `phones` within the per-number cap and the sender's
 * emergency budget. Established accounts keep a reserve that other
 * people's traffic can't use up, so one person's first alert of the day
 * always goes out.
 */
async function sendEmergency({ uid, phones, body, context, capPerNumber = true }) {
  const capped = capPerNumber
    ? await reservePerNumber({
        bucket: 'smsQuotaEmergencyNumbers',
        phones,
        perNumber: EMERGENCY_TEXTS_PER_NUMBER.value(),
      })
    : phones;
  const allowed = await reserveTexts({
    bucket: 'smsQuotaEmergency',
    uid,
    wanted: capped.length,
    perUser: EMERGENCY_TEXTS_PER_USER.value(),
    total: EMERGENCY_TEXTS_TOTAL.value(),
    reserve: await reserveFor(uid),
  });
  if (allowed < capped.length) {
    logger.warn('Emergency SMS limit reached', { uid, ...context, dropped: capped.length - allowed });
  }
  // All at once, so the last person on the list isn't seconds behind the first.
  const targets = capped.slice(0, allowed);
  const results = await Promise.allSettled(targets.map((phone) => sendSms(phone, body)));
  const sentTo = [];
  results.forEach((r, i) => {
    if (r.status === 'fulfilled') sentTo.push(targets[i]);
    else logger.error('Emergency SMS failed', { uid, ...context, error: String(r.reason) });
  });
  return sentTo;
}

/**
 * The app writes an SOS at once with the phone's last known position, or
 * none, and adds a fresh one (with the address) a few seconds later (audit
 * H4). Wait up to LOCATION_WAIT_MS for it so the text carries it, but never
 * longer: the text matters more than the address.
 */
const LOCATION_WAIT_MS = 12000;
async function withLocation(ref, alert, { waitMs = LOCATION_WAIT_MS, stepMs = 2000 } = {}) {
  // Only the SOS is written before its position is known.
  if (alert.type !== 'sos' || !needsLocation(alert)) return alert;
  let latest = alert;
  for (let waited = 0; waited < waitMs && needsLocation(latest); waited += stepMs) {
    await new Promise((r) => setTimeout(r, stepMs));
    const snap = await ref.get();
    if (!snap.exists) break;
    latest = snap.data();
  }
  return latest;
}

/** Whether the alert is still missing its position or the address. */
function needsLocation(alert) {
  return alert.lat == null || alert.lng == null || !String(alert.location || '').trim();
}

/** SOS, silent panic or missed check-in: text everyone watching. */
exports.textAlert = onDocumentCreated({ document: 'alerts/{alertId}', ...options }, async (event) => {
  const alert = event.data && event.data.data();
  if (!alert || !TEXTED_ALERTS.has(alert.type) || alert.resolved) return;
  const db = getFirestore();
  const record = db.collection('alertTexts').doc(event.params.alertId);
  try {
    // Claim first: a retried or duplicated event must not text twice.
    await record.create({ fromUid: alert.fromUid, type: alert.type, at: FieldValue.serverTimestamp() });
  } catch (e) {
    return;
  }
  const [phones, located] = await Promise.all([
    alertRecipients(db, alert.fromUid, alert.watcherIds),
    withLocation(event.data.ref, alert),
  ]);
  const sentTo = await sendEmergency({
    uid: alert.fromUid,
    phones,
    // Only a real phone number as the call-back, never other text.
    body: alertMessage({ ...located, fromPhone: callBackNumber(located.fromPhone) }),
    context: { alertId: event.params.alertId, type: alert.type },
  });
  await record.update({ sentTo });
  logger.info('Alert texted', { alertId: event.params.alertId, type: alert.type, sent: sentTo.length });
});

/** When an SOS or missed check-in is resolved, tell the same people. */
exports.textAllClear = onDocumentUpdated({ document: 'alerts/{alertId}', ...options }, async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (before.resolved || !after.resolved || !ALL_CLEAR_ALERTS.has(after.type)) return;
  const db = getFirestore();
  const record = db.collection('alertTexts').doc(event.params.alertId);
  const phones = await db.runTransaction(async (tx) => {
    const snap = await tx.get(record);
    if (!snap.exists || snap.data().allClearAt || !(snap.data().sentTo || []).length) return [];
    tx.update(record, { allClearAt: FieldValue.serverTimestamp() });
    return snap.data().sentTo;
  });
  if (!phones.length) return;
  await sendEmergency({
    uid: after.fromUid,
    phones,
    body: allClearMessage(after),
    context: { alertId: event.params.alertId, allClear: true },
    // Only people who got this alert's text, once: no flood risk, and the
    // "they're OK" must not be dropped for the number's daily cap.
    capPerNumber: false,
  });
});

/** A new emergency contact (or a contact's new number) gets a one-time notice. */
exports.textNewEmergencyContact = onDocumentWritten(
  { document: 'users/{uid}/contacts/{contactId}', ...options },
  async (event) => {
    const after = event.data.after.exists ? event.data.after.data() : null;
    if (!after || !hasSmsConsent(after)) return;
    const phone = toE164(after.digits, after.countryCode);
    if (!phone) return;
    const before = event.data.before.exists ? event.data.before.data() : null;
    if (before && hasSmsConsent(before) && toE164(before.digits, before.countryCode) === phone) return;

    const { uid } = event.params;
    const db = getFirestore();
    // Once per person per number, even if they're removed and added again.
    const record = db.collection('contactTexts').doc(`${uid}_${phone}`);
    try {
      await record.create({ at: FieldValue.serverTimestamp() });
    } catch (e) {
      return;
    }
    const allowed = await reserveTexts({
      bucket: 'smsQuota',
      uid,
      wanted: 1,
      perUser: DAILY_TEXTS_PER_USER.value(),
      total: DAILY_TEXTS_TOTAL.value(),
    });
    if (!allowed) {
      await record.delete();
      logger.warn('Contact notice skipped: daily limit', { uid });
      return;
    }
    const user = await db.doc(`users/${uid}`).get();
    try {
      await sendSms(phone, contactAddedMessage({ fromName: user.exists ? user.data().name : '' }));
    } catch (e) {
      await record.delete();
      logger.error('Contact notice failed', { uid, error: String(e) });
    }
  },
);

/** People to show the alert to in the app, like AlertRepository.fireAlert. */
async function watchersOf(db, uid, journeyWatchers) {
  const [circles, contacts] = await Promise.all([
    db.collection('circles').where('memberIds', 'array-contains', uid).get(),
    db.collection(`users/${uid}/contacts`).get(),
  ]);
  const ids = new Set(journeyWatchers || []);
  for (const c of circles.docs) for (const id of c.data().memberIds || []) ids.add(id);
  for (const id of await contactUids(db, uid, contacts.docs)) ids.add(id);
  ids.delete(uid);
  return [...ids];
}

/**
 * Every minute: raise the alert for journeys whose traveler missed a
 * check-in. The traveler's phone does this too while the app runs, but the
 * server must not depend on it: a dead or lost phone is the case that
 * matters. Both claim the check-in through `overdueAlerted`, so only one
 * alert is raised; the new alert then triggers textAlert.
 */
exports.checkOverdueJourneys = onSchedule({ schedule: 'every 1 minutes', maxInstances: 1 }, async () => {
  const db = getFirestore();
  const now = Date.now();
  const active = await db.collection('journeys').where('status', '==', 'active').get();
  for (const doc of active.docs) {
    const missed = overdueCheckIn(doc.data(), now, { graceMs: CHECK_IN_GRACE_MS, maxAgeMs: OVERDUE_MAX_AGE_MS });
    if (!missed) continue;
    try {
      const claimed = await db.runTransaction(async (tx) => {
        const fresh = await tx.get(doc.ref);
        const j = fresh.data();
        if (!overdueCheckIn(j, now, { graceMs: CHECK_IN_GRACE_MS, maxAgeMs: OVERDUE_MAX_AGE_MS })) return null;
        tx.update(doc.ref, { overdueAlerted: FieldValue.arrayUnion(missed.atMillis) });
        return j;
      });
      if (!claimed) continue;
      await db.collection('alerts').add({
        fromUid: claimed.ownerId,
        fromName: claimed.ownerName || '',
        fromPhone: claimed.ownerPhone || '',
        type: 'overdue',
        detail: missed.label || '',
        watcherIds: await watchersOf(db, claimed.ownerId, claimed.watcherIds),
        location: claimed.lastPlace || '',
        ...(typeof claimed.lastLat === 'number' && typeof claimed.lastLng === 'number'
          ? { lat: claimed.lastLat, lng: claimed.lastLng }
          : {}),
        resolved: false,
        timeLabel: missed.time || '',
        raisedBy: 'server',
        createdAt: FieldValue.serverTimestamp(),
      });
      logger.info('Overdue alert raised', { journeyId: doc.id });
    } catch (e) {
      logger.error('Overdue check failed', { journeyId: doc.id, error: String(e) });
    }
  }
});

// For the emulator tests (emulator_test/).
exports._alertRecipients = alertRecipients;
exports._withLocation = withLocation;
exports._needsLocation = needsLocation;
