process.env.GCLOUD_PROJECT = "demo-bolge";
process.env.FIREBASE_CONFIG = JSON.stringify({ projectId: "demo-bolge", storageBucket: "demo-bolge.appspot.com" });
const L = require("node:path").resolve(__dirname, "../../functions/lib") + "/";
const assert = require("node:assert/strict");
const { db } = require(L + "admin.js");
const g = require(L + "fn_game.js");
const c = require(L + "fn_clans.js");
const p = require(L + "fn_profile.js");

const call = (fn, uid, data, token = {}) => fn.run({ auth: uid ? { uid, token } : undefined, data, rawRequest: {} });
const expectErr = async (pr, code) => {
  try { await pr; } catch (e) { assert.equal(e.code, code, e.message); return; }
  throw new Error("hata bekleniyordu: " + code);
};

(async () => {
  const fs = db();
  await fs.doc("users/alice").set({ name: "Alice", color: 1, coins: 2000, isPro: true });
  await fs.doc("users/bob").set({ name: "Bobby", color: 2, coins: 0 });
  await expectErr(call(g.seedLegendary, "alice", {}), "permission-denied");
  const seeded = await call(g.seedLegendary, "alice", {}, { admin: true });
  console.log("seed", seeded);
  const efes = (await fs.doc("landmarks/cur_efes").get()).data();
  assert.equal(efes.tier, "legendary");

  // Kuşatma: alice sahipsiz Efes'i 2 dk'da alır (zamanı belge üzerinden geri çekerek)
  const ping = { landmarkId: "cur_efes", lat: efes.lat, lng: efes.lng, accuracy: 5 };
  let st = await call(g.siegePing, "alice", ping);
  assert.equal(st.state, "capturing");
  const s = (await fs.doc("landmarks/cur_efes").get()).get("siege");
  await fs.doc("landmarks/cur_efes").update({ "siege.progressSec": 119, "siege.lastTickAt": Date.now() - 30000, [`siege.participants.alice`]: Date.now() - 30000 });
  st = await call(g.siegePing, "alice", ping);
  assert.equal(st.state, "captured", JSON.stringify(st));
  let lm = (await fs.doc("landmarks/cur_efes").get()).data();
  assert.equal(lm.ownerUid, "alice");
  assert.equal(lm.siege, null);
  assert.ok((await fs.doc("userPrivate/alice").get()).get("lastPos"));
  await expectErr(call(g.siegePing, "alice", { ...ping, landmarkId: "yok" }), "not-found");
  await expectErr(call(g.siegePing, null, ping), "unauthenticated");

  // Kule
  const b = await call(g.buildTower, "alice", { landmarkId: "cur_efes" });
  assert.equal(b.coins, 1000);
  await expectErr(call(g.buildTower, "alice", { landmarkId: "cur_efes" }), "already-exists");
  await expectErr(call(g.buildTower, "bob", { landmarkId: "cur_efes" }), "failed-precondition");

  // Gelir: 3 saat önce
  await fs.doc("landmarks/cur_efes").update({ incomeSince: Date.now() - 3 * 3600000 });
  const inc = await call(g.collectIncome, "alice", {});
  assert.deepEqual(inc, { collected: 375, coins: 1375 });

  // Bob kuşatır, bildirim (fcmToken yok → sessiz), tower L1 → 5 dk
  st = await call(g.siegePing, "bob", ping);
  assert.equal(st.state, "protected");
  await fs.doc("landmarks/cur_efes").update({ protectedUntil: 0 });
  st = await call(g.siegePing, "bob", ping);
  assert.equal(st.state, "capturing");
  assert.equal(st.requiredSec, 300);
  await fs.doc("landmarks/cur_efes").update({ "siege.progressSec": 299, "siege.lastTickAt": Date.now() - 30000 });
  // bob 30 sn önceki konumdan ışınlanmadı → kabul
  st = await call(g.siegePing, "bob", ping);
  assert.equal(st.state, "captured");
  lm = (await fs.doc("landmarks/cur_efes").get()).data();
  assert.equal(lm.ownerUid, "bob");
  assert.equal(lm.tower, null);
  assert.equal((await fs.doc("users/alice").get()).get("coins"), 1375 + 500);
  // Hız: bob 1 sn sonra 50 km öteden ping
  st = await call(g.siegePing, "bob", { ...ping, lat: efes.lat + 0.5 });
  assert.equal(st.state, "tooFast");

  // Koşu ödülü
  await fs.doc("users/bob/runs/r1").set({ startedAt: Date.now() - 3600000, durationSec: 1800, distanceMeters: 4370, newCells: 0, capturedCells: 0, path: [] });
  const rr = await call(g.claimRunReward, "bob", { runId: "r1" });
  assert.equal(rr.reward, 43);
  await expectErr(call(g.claimRunReward, "bob", { runId: "r1" }), "already-exists");

  // Klanlar
  await expectErr(call(c.createClan, "bob", { name: "Bob Klan", tag: "BB", flag: { pattern: "solid", colors: [1, 2, 3], emblem: "none" } }), "failed-precondition");
  const flag = { pattern: "cross", colors: [1, 2, 3], emblem: "lion" };
  const { clanId } = await call(c.createClan, "alice", { name: "Kurtlar", tag: "krt", flag });
  await expectErr(call(c.createClan, "bob", { name: "Kurtlar2", tag: "KRT", flag }), "failed-precondition");
  const clan = (await fs.doc(`clans/${clanId}`).get()).data();
  assert.equal(clan.tag, "KRT");
  assert.equal((await fs.doc("users/alice").get()).get("clanTag"), "KRT");
  assert.ok((await fs.doc(`clanInvites/${clan.inviteCode}`).get()).exists);
  await call(c.joinClan, "bob", { inviteCode: clan.inviteCode.toLowerCase() });
  await expectErr(call(c.joinClan, "bob", { inviteCode: clan.inviteCode }), "failed-precondition");
  assert.equal((await fs.doc(`clans/${clanId}`).get()).get("memberCount"), 2);
  await call(c.leaveClan, "alice", {});
  const after = (await fs.doc(`clans/${clanId}`).get()).data();
  assert.equal(after.leaderUid, "bob");
  assert.equal(after.memberCount, 1);
  await call(c.leaveClan, "bob", {});
  assert.equal((await fs.doc(`clans/${clanId}`).get()).exists, false);
  assert.equal((await fs.doc("clanTags/KRT").get()).exists, false);
  assert.equal((await fs.doc("users/bob").get()).get("clanId"), null);
  await expectErr(call(c.leaveClan, "bob", {}), "failed-precondition");

  // Şikayet: 3 kişi → photoHidden
  await fs.doc("users/carol").set({ name: "Carol", color: 3, photoUrl: "http://x" });
  for (const r of ["alice", "bob", "dave"]) await call(p.reportUser, r, { targetUid: "carol", reason: "kötü" });
  await call(p.reportUser, "alice", { targetUid: "carol", reason: "tekrar" });
  assert.equal((await fs.doc("users/carol").get()).get("photoHidden"), true);
  await expectErr(call(p.reportUser, "alice", { targetUid: "alice" }), "invalid-argument");
  await expectErr(call(p.reportUser, "alice", { targetUid: "nobody" }), "not-found");

  // landmarksInArea: önbellekteki karo → 0 (ağ yok)
  await fs.doc("landmarkTiles/758:546").set({ importedAt: Date.now(), count: 1 });
  assert.deepEqual(await call(g.landmarksInArea, "bob", { lat: 37.9394, lng: 27.3403 }), { imported: 0 });
  await expectErr(call(g.landmarksInArea, "bob", { lat: 100, lng: 0 }), "invalid-argument");
  console.log("ENTEGRASYON TAMAM");
  process.exit(0);
})().catch((e) => { console.error("BAŞARISIZ", e); process.exit(1); });
