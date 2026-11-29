/** FCM bildirimleri (kuşatma başladı / yapı elden gitti). Asla fırlatmaz. */
import { FieldValue } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { logger } from "firebase-functions";
import { db } from "./admin";
import { buildNotification, isInvalidTokenError } from "./profile";
import type { SiegeEvent } from "./siege";

export async function sendSiegeEvents(events: SiegeEvent[]): Promise<void> {
  await Promise.all(events.map((e) => sendOne(e)));
}

async function sendOne(e: SiegeEvent): Promise<void> {
  try {
    const ref = db().doc(`users/${e.ownerUid}`);
    const token = (await ref.get()).get("fcmToken");
    if (typeof token !== "string" || !token) return;
    const n = buildNotification(e);
    try {
      await getMessaging().send({
        token,
        notification: { title: n.title, body: n.body },
        data: n.data,
        android: { priority: "high", notification: { tag: e.landmarkId } },
      });
    } catch (err) {
      if (isInvalidTokenError(err)) {
        // Jeton hâlâ aynıysa sil (bu arada yenilenmiş olabilir).
        await db().runTransaction(async (tx) => {
          const snap = await tx.get(ref);
          if (snap.get("fcmToken") === token) tx.update(ref, { fcmToken: FieldValue.delete() });
        });
      } else {
        logger.warn("FCM gönderilemedi", { uid: e.ownerUid, err: String(err) });
      }
    }
  } catch (err) {
    logger.error("Bildirim hatası", err);
  }
}
