import { FieldValue } from "firebase-admin/firestore";
import { onDocumentWritten } from "firebase-functions/v2/firestore";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { onMessagePublished } from "firebase-functions/v2/pubsub";
import { defineString } from "firebase-functions/params";
import { logger } from "firebase-functions";
import { google } from "googleapis";
import { isEntitled, isoWeekKey } from "./week";
import { addScore } from "./score";
import { cellNewPoints, cellStealPoints } from "./rules";
import { db as getDb } from "./admin";

const db = getDb();

// ---------------------------------------------------------------------------
// v2: simge yapılar, kuşatma, ekonomi, klanlar, profil (docs/DESIGN.md)
// ---------------------------------------------------------------------------
export {
  siegePing,
  buildTower,
  collectIncome,
  claimRunReward,
  landmarksInArea,
  seedLegendary,
  sweepSieges,
} from "./fn_game";
export { createClan, joinClan, leaveClan } from "./fn_clans";
export { onAvatarUploaded, reportUser, onReportCreated, onUserProfileChanged } from "./fn_profile";

const packageName = defineString("PLAY_PACKAGE_NAME", {
  default: "com.bolgefethi.bolge_fethi",
});
/** Play Console > Gelir elde etme > Gerçek zamanlı geliştirici bildirimleri konusu. */
const RTDN_TOPIC = "play-billing";

// ---------------------------------------------------------------------------
// Puanlama: bir hücrenin sahibi değişince yeni sahibe +1, eski sahibe -1.
// İstemci puan yazamaz (firestore.rules), bu yüzden hile ile puan şişirilemez.
// ---------------------------------------------------------------------------
export const onCellWritten = onDocumentWritten("cells/{cellId}", async (event) => {
  const before = event.data?.before.data();
  const after = event.data?.after.data();
  const newOwner: string | undefined = after?.ownerId;
  const oldOwner: string | undefined = before?.ownerId;
  if (newOwner === oldOwner) return;

  if (oldOwner) {
    await db.doc(`users/${oldOwner}`).set(
      { totalCells: FieldValue.increment(-1) },
      { merge: true },
    );
  }
  if (newOwner) {
    await addWeeklyCell(newOwner, isoWeekKey(new Date()));
    // DESIGN §12: boş hücre 1, rakipten alınan hücre 2 puan.
    await addScore(newOwner, oldOwner ? cellStealPoints : cellNewPoints);
  }
});

async function addWeeklyCell(uid: string, week: string): Promise<void> {
  const ref = db.doc(`users/${uid}`);
  const snap = await ref.get();
  if (snap.get("weekKey") === week) {
    // Sık yol: işlem (transaction) gerekmez, artırma atomiktir.
    await ref.update({
      totalCells: FieldValue.increment(1),
      weeklyCells: FieldValue.increment(1),
    });
    return;
  }
  // Haftanın ilk fethi: haftalık sayacı sıfırla.
  await db.runTransaction(async (tx) => {
    const fresh = await tx.get(ref);
    const sameWeek = fresh.get("weekKey") === week;
    tx.set(
      ref,
      {
        totalCells: FieldValue.increment(1),
        weekKey: week,
        weeklyCells: sameWeek ? FieldValue.increment(1) : 1,
      },
      { merge: true },
    );
  });
}

// ---------------------------------------------------------------------------
// Pro abonelik doğrulaması (Google Play Developer API).
// Cloud Functions servis hesabına Play Console'da "Finansal verileri görüntüle"
// ve "Siparişleri ve abonelikleri yönet" izinleri verilmelidir.
// ---------------------------------------------------------------------------
const publisher = google.androidpublisher({
  version: "v3",
  auth: new google.auth.GoogleAuth({
    scopes: ["https://www.googleapis.com/auth/androidpublisher"],
  }),
});

interface Entitlement {
  isPro: boolean;
  expiresAt: number | null;
  productId: string | null;
}

async function checkPlay(token: string): Promise<Entitlement> {
  const { data } = await publisher.purchases.subscriptionsv2.get({
    packageName: packageName.value(),
    token,
  });
  const item = data.lineItems?.[0];
  const expiresAt = item?.expiryTime ? Date.parse(item.expiryTime) : null;
  const notExpired = expiresAt === null || expiresAt > Date.now();
  return {
    isPro: isEntitled(data.subscriptionState) && notExpired,
    expiresAt,
    productId: item?.productId ?? null,
  };
}

async function applyEntitlement(uid: string, token: string, e: Entitlement) {
  await db.doc(`users/${uid}`).set(
    { isPro: e.isPro, proExpiresAt: e.expiresAt, proProductId: e.productId },
    { merge: true },
  );
  await db.doc(`purchases/${token}`).set(
    { uid, ...e, checkedAt: Date.now() },
    { merge: true },
  );
}

export const verifyPlaySubscription = onCall(async (req) => {
  const uid = req.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Oturum gerekli.");
  const token = req.data?.purchaseToken;
  if (typeof token !== "string" || token.length < 10 || token.length > 2000) {
    throw new HttpsError("invalid-argument", "Geçersiz satın alma jetonu.");
  }

  let e: Entitlement;
  try {
    e = await checkPlay(token);
  } catch (err) {
    logger.error("Play doğrulama hatası", err);
    throw new HttpsError("internal", "Abonelik doğrulanamadı.");
  }

  // Bir abonelik aynı anda tek hesapta aktif olur. Yeniden kurulumda
  // (yeni anonim hesap) "geri yükle" Pro'yu yeni hesaba taşır.
  const previous = await db.doc(`purchases/${token}`).get();
  const prevUid: string | undefined = previous.get("uid");
  if (prevUid && prevUid !== uid) {
    await db.doc(`users/${prevUid}`).set({ isPro: false }, { merge: true });
  }
  await applyEntitlement(uid, token, e);
  return { isPro: e.isPro, expiresAt: e.expiresAt };
});

// Yenileme, iptal, süre dolumu gibi olaylar Play'den Pub/Sub ile gelir.
export const onPlayBillingEvent = onMessagePublished(RTDN_TOPIC, async (event) => {
  const msg = event.data.message.json as {
    subscriptionNotification?: { purchaseToken?: string; notificationType?: number };
  };
  const token = msg?.subscriptionNotification?.purchaseToken;
  if (!token) return;
  const purchase = await db.doc(`purchases/${token}`).get();
  const uid: string | undefined = purchase.get("uid");
  if (!uid) {
    logger.info("Henüz bir kullanıcıya bağlanmamış jeton, atlandı.");
    return;
  }
  await applyEntitlement(uid, token, await checkPlay(token));
});
