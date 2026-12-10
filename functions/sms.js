// Twilio sending and daily cost guards, shared by every function that texts.
const { defineSecret } = require('firebase-functions/params');
const { getFirestore } = require('firebase-admin/firestore');
const logger = require('firebase-functions/logger');

const { dayKey, allowedCount } = require('./invite_texts');
const { underNumberCap, budgetCrossings } = require('./alert_texts');

const TWILIO_ACCOUNT_SID = defineSecret('TWILIO_ACCOUNT_SID');
const TWILIO_AUTH_TOKEN = defineSecret('TWILIO_AUTH_TOKEN');
const TWILIO_FROM_NUMBER = defineSecret('TWILIO_FROM_NUMBER');

/** Every function that sends texts must list these in its options. */
const TWILIO_SECRETS = [TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM_NUMBER];

async function sendSms(to, body) {
  const sid = TWILIO_ACCOUNT_SID.value();
  const auth = Buffer.from(`${sid}:${TWILIO_AUTH_TOKEN.value()}`).toString('base64');
  const res = await fetch(`https://api.twilio.com/2010-04-01/Accounts/${sid}/Messages.json`, {
    method: 'POST',
    headers: {
      Authorization: `Basic ${auth}`,
      'Content-Type': 'application/x-www-form-urlencoded',
    },
    body: new URLSearchParams({ To: to, From: TWILIO_FROM_NUMBER.value(), Body: body }),
    signal: AbortSignal.timeout(15000),
  });
  const reply = await res.json().catch(() => ({}));
  // Only the last 4 digits, so logs don't collect people's phone numbers.
  const to4 = `...${String(to).slice(-4)}`;
  if (!res.ok) {
    throw new Error(`Twilio ${res.status} to ${to4}: ${reply.code || ''} ${reply.message || ''}`.trim());
  }
  // "queued" only means Twilio accepted it; delivery problems (for example
  // error 30034, number not registered for A2P 10DLC) show up in Twilio's
  // Monitor -> Logs -> Messaging under this sid.
  logger.info('SMS accepted by Twilio', { to: to4, sid: reply.sid, status: reply.status });
}

/**
 * Reserves up to `wanted` texts for `uid` today under both daily limits and
 * returns how many may be sent. Counters live in the server-only collection
 * `bucket` (one doc per user plus `_total`), so each kind of text has its own
 * budget: invitations can never use up the budget for emergencies. The
 * user's first `reserve` texts of the day don't depend on the total (see
 * allowedCount). Crossing 50%, 90% and 100% of the total is logged as an
 * error, for a log-based alert (docs/SMS.md).
 */
async function reserveTexts({ bucket, uid, wanted, perUser, total, reserve = 0 }) {
  if (wanted <= 0) return 0;
  const db = getFirestore();
  const today = dayKey(new Date());
  const userRef = db.collection(bucket).doc(uid);
  const totalRef = db.collection(bucket).doc('_total');
  const { n, before } = await db.runTransaction(async (tx) => {
    const [u, t] = await tx.getAll(userRef, totalRef);
    const countOf = (s) => (s.exists && s.data().day === today ? s.data().count || 0 : 0);
    const userCount = countOf(u);
    const totalCount = countOf(t);
    const allowed = allowedCount({ wanted, userCount, totalCount, perUser, total, reserve });
    if (allowed > 0) {
      tx.set(userRef, { day: today, count: userCount + allowed });
      tx.set(totalRef, { day: today, count: totalCount + allowed });
    }
    return { n: allowed, before: totalCount };
  });
  for (const level of budgetCrossings(before, before + n, total)) {
    logger.error('SMS budget alert', { bucket, level, used: before + n, total });
  }
  return n;
}

/**
 * Keeps the numbers that may still get a text of this kind today (at most
 * `perNumber` each, whoever sends them) and counts one text for each.
 * Counters live in the server-only collection `bucket`, one doc per number.
 */
async function reservePerNumber({ bucket, phones, perNumber }) {
  if (!phones.length) return [];
  const db = getFirestore();
  const today = dayKey(new Date());
  const refs = phones.map((p) => db.collection(bucket).doc(p));
  const ok = await db.runTransaction(async (tx) => {
    const snaps = await tx.getAll(...refs);
    const counts = {};
    snaps.forEach((s, i) => {
      counts[phones[i]] = s.exists && s.data().day === today ? s.data().count || 0 : 0;
    });
    const allowed = underNumberCap(phones, counts, perNumber);
    for (const p of allowed) {
      tx.set(db.collection(bucket).doc(p), { day: today, count: counts[p] + 1 });
    }
    return allowed;
  });
  if (ok.length < phones.length) {
    logger.warn('SMS per-number limit reached', { bucket, skipped: phones.length - ok.length });
  }
  return ok;
}

module.exports = { TWILIO_SECRETS, sendSms, reserveTexts, reservePerNumber };
