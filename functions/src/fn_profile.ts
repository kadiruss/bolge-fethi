/** Profil fotoğrafı, şikayet/moderasyon ve sahip alanlarının yapılara yayılması. */
import { getDownloadURL, getStorage } from "firebase-admin/storage";
import { onObjectFinalized } from "firebase-functions/v2/storage";
import { onDocumentCreated, onDocumentUpdated } from "firebase-functions/v2/firestore";
import { logger } from "firebase-functions";
import { authedCall, db } from "./admin";
import { RuleError } from "./economy";
import {
  avatarOwner,
  ownerFields,
  ownerFieldsChanged,
  reportId,
  shouldHidePhoto,
  validateReport,
} from "./profile";
import type { FlagSpec } from "./rules";

// avatars/{uid}.jpg → users/{uid}.photoUrl
export const onAvatarUploaded = onObjectFinalized(async (event) => {
  const uid = avatarOwner(event.data.name);
  if (!uid) return;
  if (event.data.contentType !== "image/jpeg") {
    logger.warn("JPEG olmayan avatar yok sayıldı", { name: event.data.name });
    return;
  }
  const file = getStorage().bucket(event.data.bucket).file(event.data.name);
  const url = await getDownloadURL(file);
  const fs = db();
  await fs.doc(`users/${uid}`).set({ photoUrl: url, photoHidden: false }, { merge: true });
  // Yeni fotoğraf: eski şikayetler eski fotoğrafa aitti, sıfırlanır (aynı kişiler
  // yeni fotoğrafı tekrar şikayet edebilsin).
  const old = await fs.collection("reports").where("targetUid", "==", uid).get();
  if (!old.empty) {
    logger.info("Yeni avatar: şikayetler sıfırlandı", { uid, count: old.size });
    const batch = fs.batch();
    old.docs.slice(0, 450).forEach((d) => batch.delete(d.ref));
    await batch.commit();
  }
});

async function recountReports(targetUid: string): Promise<void> {
  const fs = db();
  const agg = await fs.collection("reports").where("targetUid", "==", targetUid).count().get();
  const count = agg.data().count;
  if (!shouldHidePhoto(count)) return;
  const ref = fs.doc(`users/${targetUid}`);
  const snap = await ref.get();
  if (snap.get("photoHidden") === true) return;
  await ref.set({ photoHidden: true }, { merge: true });
  logger.warn("Fotoğraf şikayetler nedeniyle gizlendi", { targetUid, reporters: count });
}

// reportUser {targetUid, reason} → {}
export const reportUser = authedCall(async (uid, data) => {
  const { targetUid, reason } = validateReport(uid, data);
  const fs = db();
  const target = await fs.doc(`users/${targetUid}`).get();
  if (!target.exists) throw new RuleError("not-found", "Kullanıcı bulunamadı.");
  try {
    await fs.doc(`reports/${reportId(uid, targetUid)}`).create({
      reporterUid: uid,
      targetUid,
      reason,
      createdAt: Date.now(),
    });
  } catch (e) {
    // Aynı kişi ikinci kez şikayet edemez: sessizce yok say (idempotent).
    if ((e as { code?: number }).code !== 6 /* ALREADY_EXISTS */) throw e;
    return {};
  }
  await recountReports(targetUid);
  return {};
});

// İstemcinin kurallar üzerinden doğrudan oluşturduğu şikayetler için de say.
export const onReportCreated = onDocumentCreated("reports/{reportId}", async (event) => {
  const target = event.data?.get("targetUid");
  if (typeof target === "string") await recountReports(target);
});

// Ad/foto/bayrak/klan değişince sahip olunan yapılardaki gösterim alanlarını güncelle.
export const onUserProfileChanged = onDocumentUpdated("users/{uid}", async (event) => {
  const before = event.data?.before.data();
  const after = event.data?.after.data();
  if (!after || !ownerFieldsChanged(before, after)) return;
  const uid = event.params.uid;
  const fs = db();
  let clanFlag: FlagSpec | null = null;
  if (typeof after.clanId === "string") {
    clanFlag = ((await fs.doc(`clans/${after.clanId}`).get()).get("flag") as FlagSpec | undefined) ?? null;
  }
  const fields = ownerFields(after, clanFlag);
  const owned = await fs.collection("landmarks").where("ownerUid", "==", uid).get();
  for (let i = 0; i < owned.docs.length; i += 400) {
    const batch = fs.batch();
    owned.docs.slice(i, i + 400).forEach((d) => batch.update(d.ref, { ...fields }));
    await batch.commit();
  }
});
