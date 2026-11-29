/** FCM bildirimleri (kuşatma başladı / yapı elden gitti). Asla fırlatmaz. */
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
    const ref = db().doc(`userTokens/${e.ownerUid}`);
    const token = (await ref.get()).get("token");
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
          if (snap.get("token") === token) tx.delete(ref);
        });
      } else {
        logger.warn("FCM gönderilemedi", { uid: e.ownerUid, err: String(err) });
      }
    }
  } catch (err) {
    logger.error("Bildirim hatası", err);
  }
}
