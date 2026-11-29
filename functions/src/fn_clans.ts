/** Klan callable'ları (DESIGN §6). Üyeler: `clans/{id}/members/{uid} {joinedAt}`. */
import { authedCall, db } from "./admin";
import { RuleError } from "./economy";
import {
  checkCanJoin,
  generateInviteCode,
  normalizeInviteCode,
  pickNewLeader,
  validateClanInput,
} from "./clans";

const INVITE_ATTEMPTS = 5;

export const createClan = authedCall(async (uid, data) => {
  const input = validateClanInput(data);
  const fs = db();
  return fs.runTransaction(async (tx) => {
    const userRef = fs.doc(`users/${uid}`);
    const tagRef = fs.doc(`clanTags/${input.tag}`);
    const codes = Array.from({ length: INVITE_ATTEMPTS }, () => generateInviteCode());
    const inviteRefs = codes.map((c) => fs.doc(`clanInvites/${c}`));
    const [userSnap, tagSnap, ...inviteSnaps] = await tx.getAll(userRef, tagRef, ...inviteRefs);

    if (userSnap.get("isPro") !== true) {
      throw new RuleError("failed-precondition", "Klan kurmak için Pro gerekli.");
    }
    if (userSnap.get("clanId")) throw new RuleError("failed-precondition", "Zaten bir klandasın.");
    if (tagSnap.exists) throw new RuleError("already-exists", "Bu etiket başka bir klanda.");
    const free = inviteSnaps.findIndex((s) => !s.exists);
    if (free < 0) throw new RuleError("unavailable", "Davet kodu üretilemedi, tekrar dene.");

    const now = Date.now();
    const clanRef = fs.collection("clans").doc();
    const inviteCode = codes[free];
    tx.create(clanRef, {
      name: input.name,
      tag: input.tag,
      flag: input.flag,
      leaderUid: uid,
      memberCount: 1,
      inviteCode,
      createdAt: now,
    });
    tx.create(clanRef.collection("members").doc(uid), { joinedAt: now });
    tx.create(tagRef, { clanId: clanRef.id });
    tx.create(inviteRefs[free], { clanId: clanRef.id });
    tx.set(userRef, { clanId: clanRef.id, clanTag: input.tag }, { merge: true });
    return { clanId: clanRef.id };
  });
});

export const joinClan = authedCall(async (uid, data) => {
  const code = normalizeInviteCode(data.inviteCode);
  const fs = db();
  return fs.runTransaction(async (tx) => {
    const userRef = fs.doc(`users/${uid}`);
    const [inviteSnap, userSnap] = await tx.getAll(fs.doc(`clanInvites/${code}`), userRef);
    const clanId = inviteSnap.get("clanId") as string | undefined;
    const clanRef = clanId ? fs.doc(`clans/${clanId}`) : null;
    const clanSnap = clanRef ? await tx.get(clanRef) : null;
    const clan = clanSnap?.exists ? clanSnap.data()! : null;
    checkCanJoin({ clanId: userSnap.get("clanId") ?? null }, clan as { memberCount?: number } | null);

    tx.set(clanRef!.collection("members").doc(uid), { joinedAt: Date.now() });
    tx.update(clanRef!, { memberCount: ((clan!.memberCount as number) ?? 0) + 1 });
    tx.set(userRef, { clanId, clanTag: clan!.tag ?? null }, { merge: true });
    return { clanId };
  });
});

export const leaveClan = authedCall(async (uid) => {
  const fs = db();
  await fs.runTransaction(async (tx) => {
    const userRef = fs.doc(`users/${uid}`);
    const userSnap = await tx.get(userRef);
    const clanId = userSnap.get("clanId") as string | undefined;
    if (!clanId) throw new RuleError("failed-precondition", "Bir klanda değilsin.");
    const clanRef = fs.doc(`clans/${clanId}`);
    const clanSnap = await tx.get(clanRef);
    const memberRef = clanRef.collection("members").doc(uid);

    if (clanSnap.exists) {
      const clan = clanSnap.data()!;
      // En eski 2 üye: ayrılan kişi dışındaki en eski yeni lider olur.
      const oldest = await tx.get(clanRef.collection("members").orderBy("joinedAt").limit(2));
      const members = oldest.docs.map((d) => ({ uid: d.id, joinedAt: Number(d.get("joinedAt") ?? 0) }));
      const next = pickNewLeader(members, uid);
      const count = Number(clan.memberCount ?? 1);
      if (count <= 1 || !next) {
        // Son üye: klanı ve benzersizlik kayıtlarını sil.
        tx.delete(clanRef);
        if (clan.tag) tx.delete(fs.doc(`clanTags/${clan.tag}`));
        if (clan.inviteCode) tx.delete(fs.doc(`clanInvites/${clan.inviteCode}`));
      } else {
        const upd: Record<string, unknown> = { memberCount: count - 1 };
        if (clan.leaderUid === uid) upd.leaderUid = next;
        tx.update(clanRef, upd);
      }
    }
    tx.delete(memberRef);
    tx.set(userRef, { clanId: null, clanTag: null }, { merge: true });
  });
  return {};
});
