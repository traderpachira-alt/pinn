import { initializeApp } from "firebase-admin/app";
import { getFirestore, Timestamp, type Firestore } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { HttpsError, onCall, type CallableRequest } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import {
  INVITE_COOLDOWN_MS,
  clampDurationMinutes,
  coarsen,
  cooldownPassed,
  distanceBucket,
  haversineMeters,
  insideAnyZone,
  isSessionLive,
  isValidCoordinate,
  pairKey,
  parseTag,
  shouldNotifyPair,
  type CandidateFriend,
  type LatLng,
  type SessionLike,
  type Zone,
} from "./logic";

initializeApp();
const db = getFirestore();
const REGION = "europe-west1";
const opts = { region: REGION };

// ---------------------------------------------------------------- yardımcılar

function requireUid(req: CallableRequest): string {
  if (!req.auth?.uid) throw new HttpsError("unauthenticated", "Giriş gerekli.");
  return req.auth.uid;
}

function toSession(data: FirebaseFirestore.DocumentData | undefined): SessionLike | undefined {
  if (!data) return undefined;
  const exp = data.expiresAt as Timestamp | undefined;
  return { active: data.active === true, expiresAtMs: exp ? exp.toMillis() : 0 };
}

async function acceptedFriendUids(uid: string): Promise<string[]> {
  const snap = await db
    .collection("friendships")
    .where("members", "array-contains", uid)
    .where("status", "==", "accepted")
    .get();
  return snap.docs.map((d) => (d.get("members") as string[]).find((m) => m !== uid)!).filter(Boolean);
}

async function isBlockedEitherWay(a: string, b: string): Promise<boolean> {
  const [x, y] = await Promise.all([
    db.doc(`users/${a}/blocks/${b}`).get(),
    db.doc(`users/${b}/blocks/${a}`).get(),
  ]);
  return x.exists || y.exists;
}

async function loadZones(uid: string): Promise<Zone[]> {
  const snap = await db.collection(`users/${uid}/quietZones`).get();
  return snap.docs.map((d) => ({
    lat: d.get("lat") as number,
    lng: d.get("lng") as number,
    radiusM: (d.get("radiusM") as number) ?? 150,
  }));
}

async function push(uid: string, title: string, body: string, data: Record<string, string> = {}) {
  const token = (await db.doc(`users/${uid}`).get()).get("fcmToken") as string | undefined;
  if (!token) return;
  try {
    await getMessaging().send({ token, notification: { title, body }, data });
  } catch (e) {
    // Geçersiz token'ı temizle; başka hatalarda sessizce devam et.
    await db.doc(`users/${uid}`).set({ fcmToken: null }, { merge: true });
  }
}

async function displayName(uid: string): Promise<string> {
  return ((await db.doc(`users/${uid}`).get()).get("displayName") as string) || "Bir arkadaşın";
}

async function wipeLocation(uid: string) {
  await db.doc(`locations/${uid}`).delete();
}

// ------------------------------------------------------------------ arkadaşlık

function randomCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  let out = "";
  for (let i = 0; i < 6; i++) out += alphabet[Math.floor(Math.random() * alphabet.length)];
  return out;
}

/** Kullanıcıya davet kodu üretir (yoksa). */
export const ensureProfile = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const ref = db.doc(`users/${uid}`);
  const snap = await ref.get();
  if (snap.exists && snap.get("inviteCode")) return { inviteCode: snap.get("inviteCode") };
  const name = String(req.data?.displayName ?? "").trim().slice(0, 40) || "Adsız";
  for (let i = 0; i < 5; i++) {
    const code = randomCode();
    const clash = await db.collection("users").where("inviteCode", "==", code).limit(1).get();
    if (clash.empty) {
      await ref.set({ displayName: name, inviteCode: code, createdAt: Timestamp.now() }, { merge: true });
      return { inviteCode: code };
    }
  }
  throw new HttpsError("internal", "Kod üretilemedi, tekrar dene.");
});

/** Davet koduyla arkadaşlık isteği gönderir. */
export const sendFriendRequest = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const code = String(req.data?.code ?? "").trim().toUpperCase();
  const found = await db.collection("users").where("inviteCode", "==", code).limit(1).get();
  if (found.empty) throw new HttpsError("not-found", "Bu koda sahip biri yok.");
  const other = found.docs[0].id;
  if (other === uid) throw new HttpsError("invalid-argument", "Kendini ekleyemezsin.");
  if (await isBlockedEitherWay(uid, other)) throw new HttpsError("permission-denied", "İstek gönderilemedi.");

  const key = pairKey(uid, other);
  const ref = db.doc(`friendships/${key}`);
  const existing = await ref.get();
  if (existing.exists) return { status: existing.get("status") };

  await ref.set({ members: [uid, other].sort(), status: "pending", requestedBy: uid, createdAt: Timestamp.now() });
  await push(other, "Yeni arkadaşlık isteği", `${await displayName(uid)} seni eklemek istiyor.`, { type: "friend_request" });
  return { status: "pending" };
});

export const respondFriendRequest = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const key = String(req.data?.pairKey ?? "");
  const accept = req.data?.accept === true;
  const ref = db.doc(`friendships/${key}`);
  const snap = await ref.get();
  const members = snap.get("members") as string[] | undefined;
  if (!snap.exists || !members?.includes(uid) || snap.get("requestedBy") === uid || snap.get("status") !== "pending") {
    throw new HttpsError("failed-precondition", "Geçersiz istek.");
  }
  if (accept) await ref.update({ status: "accepted", acceptedAt: Timestamp.now() });
  else await ref.delete(); // reddedilen istek iz bırakmaz
  return { ok: true };
});

export const removeFriend = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const other = String(req.data?.uid ?? "");
  await db.doc(`friendships/${pairKey(uid, other)}`).delete();
  return { ok: true };
});

// -------------------------------------------------------------------- oturum

/** "Müsaitim" modunu açar. */
export const startSession = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const minutes = clampDurationMinutes(req.data?.durationMinutes);
  const now = Timestamp.now();
  const expiresAt = Timestamp.fromMillis(now.toMillis() + minutes * 60_000);
  await db.doc(`sessions/${uid}`).set({
    active: true,
    tag: parseTag(req.data?.tag),
    startedAt: now,
    expiresAt,
  });
  return { expiresAtMs: expiresAt.toMillis() };
});

/** Oturumu kapatır ve konumu siler. */
export const stopSession = onCall(opts, async (req) => {
  const uid = requireUid(req);
  await Promise.all([db.doc(`sessions/${uid}`).delete(), wipeLocation(uid)]);
  return { ok: true };
});

/**
 * Aktif oturumdaki cihaz konumunu gönderir. Sunucu ızgaraya yuvarlayıp saklar,
 * eşleşme varsa her iki tarafa bildirim yollar. Ham konum asla geri dönmez.
 */
export const updateLocation = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const raw: LatLng = { lat: Number(req.data?.lat), lng: Number(req.data?.lng) };
  if (!isValidCoordinate(raw)) throw new HttpsError("invalid-argument", "Geçersiz konum.");

  const nowMs = Date.now();
  const mySession = toSession((await db.doc(`sessions/${uid}`).get()).data());
  if (!isSessionLive(mySession, nowMs)) {
    await wipeLocation(uid);
    throw new HttpsError("failed-precondition", "Müsaitlik oturumu aktif değil.");
  }

  // Sessiz bölge: konum hiç saklanmaz, eşleşme aranmaz.
  if (insideAnyZone(raw, await loadZones(uid))) {
    await wipeLocation(uid);
    return { sharing: false, reason: "quiet_zone", notified: 0 };
  }

  const me = coarsen(raw);
  await db.doc(`locations/${uid}`).set({ lat: me.lat, lng: me.lng, updatedAt: Timestamp.fromMillis(nowMs) });

  const notified = await matchAndNotify(uid, mySession, me, nowMs);
  return { sharing: true, notified };
});

async function matchAndNotify(uid: string, mySession: SessionLike | undefined, me: LatLng, nowMs: number): Promise<number> {
  const friends = await acceptedFriendUids(uid);
  let notified = 0;
  await Promise.all(
    friends.map(async (fid) => {
      const [sessSnap, locSnap, pairSnap, blocked] = await Promise.all([
        db.doc(`sessions/${fid}`).get(),
        db.doc(`locations/${fid}`).get(),
        db.doc(`pairNotifications/${pairKey(uid, fid)}`).get(),
        isBlockedEitherWay(uid, fid),
      ]);
      const loc = locSnap.exists
        ? {
            lat: locSnap.get("lat") as number,
            lng: locSnap.get("lng") as number,
            updatedAtMs: (locSnap.get("updatedAt") as Timestamp).toMillis(),
          }
        : undefined;
      const candidate: CandidateFriend = {
        uid: fid,
        blockedEitherWay: blocked,
        session: toSession(sessSnap.data()),
        location: loc,
        lastPairNotifiedMs: (pairSnap.get("lastNotifiedAt") as Timestamp | undefined)?.toMillis(),
      };
      if (!shouldNotifyPair({ session: mySession, location: me }, candidate, nowMs)) return;

      // Aynı çifte çifte bildirim gitmesin: işlemle "kilidi" al.
      const pRef = db.doc(`pairNotifications/${pairKey(uid, fid)}`);
      const won = await db.runTransaction(async (tx) => {
        const s = await tx.get(pRef);
        const last = (s.get("lastNotifiedAt") as Timestamp | undefined)?.toMillis();
        if (!cooldownPassed(last, nowMs, 60 * 60 * 1000)) return false;
        tx.set(pRef, { lastNotifiedAt: Timestamp.fromMillis(nowMs) });
        return true;
      });
      if (!won) return;

      notified++;
      const [myName, theirName] = await Promise.all([displayName(uid), displayName(fid)]);
      await Promise.all([
        push(fid, `${myName} de müsait ve yakınında 👀`, "Buluşmak ister misin?", { type: "nearby", uid }),
        push(uid, `${theirName} de müsait ve yakınında 👀`, "Buluşmak ister misin?", { type: "nearby", uid: fid }),
      ]);
    }),
  );
  return notified;
}

// ----------------------------------------------------- "Kim müsait?" göz atma

/**
 * Müsait olan arkadaşları listeler (ara form).
 * - Kim aktif, etiketi ve kalan süresi HERKESE görünür (arkadaşlar arasında).
 * - Kaba mesafe kovası ("near/around/far") yalnızca ÇAĞIRAN KİŞİ DE aktifse döner.
 * - Kesin konum ve mesafe hiçbir koşulda dönmez.
 */
export const listActiveFriends = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const nowMs = Date.now();
  const mySession = toSession((await db.doc(`sessions/${uid}`).get()).data());
  const iAmActive = isSessionLive(mySession, nowMs);
  const myLoc = iAmActive ? (await db.doc(`locations/${uid}`).get()) : undefined;
  const me: LatLng | undefined = myLoc?.exists ? { lat: myLoc.get("lat"), lng: myLoc.get("lng") } : undefined;

  const friends = await acceptedFriendUids(uid);
  const rows = await Promise.all(
    friends.map(async (fid) => {
      if (await isBlockedEitherWay(uid, fid)) return null;
      const sSnap = await db.doc(`sessions/${fid}`).get();
      if (!isSessionLive(toSession(sSnap.data()), nowMs)) return null;

      let bucket: string | null = null;
      if (iAmActive && me) {
        const lSnap = await db.doc(`locations/${fid}`).get();
        if (lSnap.exists) {
          bucket = distanceBucket(haversineMeters(me, { lat: lSnap.get("lat"), lng: lSnap.get("lng") }));
        }
      }
      return {
        uid: fid,
        displayName: await displayName(fid),
        tag: sSnap.get("tag") as string,
        expiresAtMs: (sSnap.get("expiresAt") as Timestamp).toMillis(),
        distanceBucket: bucket, // null => "Yakınlığı görmek için sen de müsait ol"
      };
    }),
  );
  return { iAmActive, friends: rows.filter(Boolean) };
});

// ------------------------------------------------------ müsaitlik daveti & plan

/** "Bu akşam müsaitsen bas" daveti. Aynı kişiye 3 saatte 1. */
export const sendAvailabilityInvite = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const fid = String(req.data?.friendUid ?? "");
  const friends = await acceptedFriendUids(uid);
  if (!friends.includes(fid)) throw new HttpsError("permission-denied", "Arkadaşın değil.");
  if (await isBlockedEitherWay(uid, fid)) throw new HttpsError("permission-denied", "Gönderilemedi.");

  const pRef = db.doc(`inviteCooldowns/${uid}_${fid}`);
  const nowMs = Date.now();
  const last = (await pRef.get()).get("at") as Timestamp | undefined;
  if (!cooldownPassed(last?.toMillis(), nowMs, INVITE_COOLDOWN_MS)) {
    throw new HttpsError("resource-exhausted", "Bu arkadaşına kısa süre önce davet gönderdin.");
  }
  await pRef.set({ at: Timestamp.fromMillis(nowMs) });
  await push(fid, `${await displayName(uid)}: bu akşam müsaitsen bas 🙌`, "Müsait ol ve yakındaki arkadaşlarını gör.", {
    type: "availability_invite",
    uid,
  });
  return { ok: true };
});

/** Arkadaşların planlı müsaitliklerini listeler. */
export const listFriendPlans = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const friends = await acceptedFriendUids(uid);
  const nowTs = Timestamp.now();
  const out: Record<string, unknown>[] = [];
  for (const fid of friends) {
    if (await isBlockedEitherWay(uid, fid)) continue;
    const snap = await db.collection("plans").where("ownerUid", "==", fid).where("endsAt", ">", nowTs).get();
    for (const d of snap.docs) {
      out.push({
        id: d.id,
        ownerUid: fid,
        ownerName: await displayName(fid),
        tag: d.get("tag"),
        place: d.get("place") ?? "",
        startsAtMs: (d.get("startsAt") as Timestamp).toMillis(),
        endsAtMs: (d.get("endsAt") as Timestamp).toMillis(),
      });
    }
  }
  out.sort((a, b) => (a.startsAtMs as number) - (b.startsAtMs as number));
  return { plans: out };
});

/** Arkadaşlar ve bekleyen istekler (isimlerle). Profiller istemciye doğrudan açık değil. */
export const listFriends = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const snap = await db.collection("friendships").where("members", "array-contains", uid).get();
  const friends: unknown[] = [];
  const incoming: unknown[] = [];
  const outgoing: unknown[] = [];
  for (const d of snap.docs) {
    const other = (d.get("members") as string[]).find((m) => m !== uid)!;
    if (await isBlockedEitherWay(uid, other)) continue;
    const row = { pairKey: d.id, uid: other, displayName: await displayName(other) };
    if (d.get("status") === "accepted") friends.push(row);
    else if (d.get("requestedBy") === uid) outgoing.push(row);
    else incoming.push(row);
  }
  return { friends, incoming, outgoing };
});

// ------------------------------------------------------- güvenlik: şikâyet

export const reportUser = onCall(opts, async (req) => {
  const uid = requireUid(req);
  const target = String(req.data?.uid ?? "");
  if (!target || target === uid) throw new HttpsError("invalid-argument", "Geçersiz kullanıcı.");
  await db.collection("reports").add({
    reporter: uid,
    target,
    reason: String(req.data?.reason ?? "").slice(0, 500),
    createdAt: Timestamp.now(),
  });
  // Şikâyet eden kişiyi otomatik engelle ve arkadaşlığı kaldır.
  await db.doc(`users/${uid}/blocks/${target}`).set({ createdAt: Timestamp.now() });
  await db.doc(`friendships/${pairKey(uid, target)}`).delete();
  return { ok: true };
});

// ------------------------------------------------------------- zamanlanmışlar

/** Süresi dolan oturumları ve eski konumları siler (gizlilik güvencesi). */
export const cleanupExpired = onSchedule({ ...opts, schedule: "every 5 minutes" }, async () => {
  await sweepExpired(db);
});

export async function sweepExpired(firestore: Firestore) {
  const now = Timestamp.now();
  const expired = await firestore.collection("sessions").where("expiresAt", "<=", now).get();
  for (const d of expired.docs) {
    await Promise.all([d.ref.delete(), firestore.doc(`locations/${d.id}`).delete()]);
  }
  const staleBefore = Timestamp.fromMillis(now.toMillis() - 10 * 60 * 1000);
  const stale = await firestore.collection("locations").where("updatedAt", "<=", staleBefore).get();
  await Promise.all(stale.docs.map((d) => d.ref.delete()));
}

/** Plan başlayınca sahibine "müsait ol?" hatırlatması gönderir (otomatik açmaz). */
export const planReminders = onSchedule({ ...opts, schedule: "every 5 minutes" }, async () => {
  const now = Date.now();
  const snap = await db
    .collection("plans")
    .where("startsAt", "<=", Timestamp.fromMillis(now))
    .where("startsAt", ">", Timestamp.fromMillis(now - 5 * 60 * 1000))
    .get();
  for (const d of snap.docs) {
    if (d.get("reminded") === true) continue;
    await d.ref.update({ reminded: true });
    await push(d.get("ownerUid"), "Planladığın müsaitlik başladı", "Müsait olmak için dokun.", { type: "plan_start", planId: d.id });
  }
});
