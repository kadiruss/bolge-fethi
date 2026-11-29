import { initializeTestEnvironment, assertFails, assertSucceeds } from "@firebase/rules-unit-testing";
import { readFileSync } from "node:fs";
import { doc, setDoc, updateDoc, getDoc, deleteDoc, getDocs, collection, deleteField } from "firebase/firestore";

const env = await initializeTestEnvironment({
  projectId: "demo-bolge",
  firestore: { rules: readFileSync(new URL("../../firestore.rules", import.meta.url), "utf8"), host: "127.0.0.1", port: 8085 },
});
const alice = env.authenticatedContext("alice").firestore();
const bob = env.authenticatedContext("bob").firestore();
const anon = env.unauthenticatedContext().firestore();
const cell = (owner, extra = {}) => ({ ownerId: owner, ownerName: "A", color: 4280391411, capturedAt: Date.now(), region: "1:2", ...extra });
const flag = (extra = {}) => ({ pattern: "horizontal", colors: [4293467747, 4294967295, 4280391411], emblem: "star", ...extra });
const report = (reporter, target, extra = {}) => ({ reporterUid: reporter, targetUid: target, reason: "uygunsuz foto", createdAt: Date.now(), ...extra });
let pass = 0, fail = 0;
async function t(name, p) { try { await p; console.log("✓", name); pass++; } catch (e) { console.log("✗", name, e.message); fail++; } }

// Sunucu tarafı başlangıç verisi (kuralları atlar).
await env.withSecurityRulesDisabled(async (ctx) => {
  const db = ctx.firestore();
  await setDoc(doc(db, "landmarks/cur_efes"), { name: "Efes", lat: 37.9394, lng: 27.3403, tier: "legendary", radiusM: 150, region: "3792:2188", source: "curated" });
  await setDoc(doc(db, "clans/c1"), { name: "Kurtlar", tag: "KRT", leaderUid: "carol", memberCount: 1, inviteCode: "ABCDEF", createdAt: 1 });
  await setDoc(doc(db, "clans/c1/members/carol"), { joinedAt: 1 });
  await setDoc(doc(db, "clanTags/KRT"), { clanId: "c1" });
  await setDoc(doc(db, "clanInvites/ABCDEF"), { clanId: "c1" });
  await setDoc(doc(db, "landmarkTiles/758:546"), { importedAt: 1, count: 3 });
  await setDoc(doc(db, "userPrivate/alice"), { lastPos: { lat: 1, lng: 2, at: 3 } });
  await setDoc(doc(db, "users/pro"), { name: "Prodan", color: 1, isPro: true });
});
const pro = env.authenticatedContext("pro").firestore();

// --- v1 ---------------------------------------------------------------------
await t("profil oluşturma", assertSucceeds(setDoc(doc(alice, "users/alice"), { name: "Alice", color: 1 })));
await t("puanla profil oluşturma reddedilir", assertFails(setDoc(doc(bob, "users/bob"), { name: "Bobby", color: 1, totalCells: 9999 })));
await t("kendine Pro verme reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { isPro: true })));
await t("haftalık puan şişirme reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { weeklyCells: 500 })));
await t("isim değiştirme", assertSucceeds(updateDoc(doc(alice, "users/alice"), { name: "Alice2" })));
await t("başkasının profilini değiştirme reddedilir", assertFails(updateDoc(doc(bob, "users/alice"), { name: "Hacked" })));
await t("kısa isim reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { name: "A" })));
// DESIGN §14: hücreleri yalnızca sunucu (submitRunPath) yazar — istemci kendi adına bile yazamaz.
await t("istemci kendi adına hücre yazamaz", assertFails(setDoc(doc(alice, "cells/101:-20"), cell("alice"))));
await t("istemci hücre güncelleyemez", assertFails(setDoc(doc(bob, "cells/101:-20"), cell("bob"))));
await t("istemci hücre silemez", assertFails(deleteDoc(doc(alice, "cells/101:-20"))));
await t("giriş yapan hücre okuyabilir", assertSucceeds(getDoc(doc(alice, "cells/101:-20"))));
await t("başkası adına hücre yazma reddedilir", assertFails(setDoc(doc(bob, "cells/5:5"), cell("alice"))));
await t("eski zaman damgası reddedilir", assertFails(setDoc(doc(alice, "cells/6:6"), cell("alice", { capturedAt: Date.now() - 3600000 }))));
await t("fazladan alan reddedilir", assertFails(setDoc(doc(alice, "cells/7:7"), cell("alice", { strength: 99 }))));
await t("geçersiz hücre kimliği reddedilir", assertFails(setDoc(doc(alice, "cells/abc"), cell("alice"))));
await t("girişsiz okuma reddedilir", assertFails(getDoc(doc(anon, "cells/101:-20"))));
await t("koşu kaydı", assertSucceeds(setDoc(doc(alice, "users/alice/runs/r1"), { distanceMeters: 1 })));
await t("başkasının koşularını okuma reddedilir", assertFails(getDoc(doc(bob, "users/alice/runs/r1"))));
await t("purchases erişimi reddedilir", assertFails(getDoc(doc(alice, "purchases/x"))));

// --- v2: profil alanları ------------------------------------------------------
await t("bayrak ile profil oluşturma", assertSucceeds(setDoc(doc(bob, "users/bob"), { name: "Bobby", color: 2, flag: flag() })));
await t("fcmToken artık herkese açık profile yazılamaz", assertFails(updateDoc(doc(bob, "users/bob"), { fcmToken: "tok" })));
await t("bayrak güncelleme", assertSucceeds(updateDoc(doc(alice, "users/alice"), { flag: flag({ pattern: "solid", emblem: "wolf" }) })));
await t("jeton kendi userTokens belgesine yazılır", assertSucceeds(setDoc(doc(alice, "userTokens/alice"), { token: "abc123" })));
await t("başkasının jetonu okunamaz", assertFails(getDoc(doc(bob, "userTokens/alice"))));
await t("kendi jetonu da okunamaz (yalnızca sunucu)", assertFails(getDoc(doc(alice, "userTokens/alice"))));
await t("başkası adına jeton yazılamaz", assertFails(setDoc(doc(bob, "userTokens/alice"), { token: "x" })));
await t("jeton silinebilir", assertSucceeds(deleteDoc(doc(alice, "userTokens/alice"))));
await t("jeton sayı olamaz", assertFails(setDoc(doc(alice, "userTokens/alice"), { token: 5 })));
await t("jeton belgesine fazladan alan yazılamaz", assertFails(setDoc(doc(alice, "userTokens/alice"), { token: "a", lat: 1 })));
await t("2 renkli bayrak reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { flag: flag({ colors: [1, 2] }) })));
await t("renk int değilse reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { flag: flag({ colors: [1, 2, "x"] }) })));
await t("bayrakta fazladan alan reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { flag: { ...flag(), size: 9 } })));
await t("bilinmeyen desen reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { flag: flag({ pattern: "zigzag" }) })));
await t("Pro olmayan Pro deseni kullanamaz", assertFails(updateDoc(doc(alice, "users/alice"), { flag: flag({ pattern: "cross" }) })));
await t("Pro olmayan Pro amblemi kullanamaz", assertFails(updateDoc(doc(alice, "users/alice"), { flag: flag({ emblem: "lion" }) })));
await t("Pro oyuncu Pro bayrağı kullanabilir", assertSucceeds(updateDoc(doc(pro, "users/pro"), { flag: flag({ pattern: "quarters", emblem: "eagle" }) })));
await t("kendine altın yazma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { coins: 99999 })));
await t("kendine klan yazma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { clanId: "c1", clanTag: "KRT" })));
await t("kendine foto URL yazma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { photoUrl: "http://x" })));
await t("photoHidden kaldırma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { photoHidden: false })));
await t("koşu ödül sayacı yazma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { runRewardToday: 0 })));
await t("lastPos yazma reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { lastPos: { lat: 0, lng: 0, at: 0 } })));
await t("oluştururken altın reddedilir", assertFails(setDoc(doc(env.authenticatedContext("dan").firestore(), "users/dan"), { name: "Dannn", color: 1, coins: 5 })));
await t("userPrivate okuma reddedilir", assertFails(getDoc(doc(alice, "userPrivate/alice"))));
await t("userPrivate yazma reddedilir", assertFails(setDoc(doc(alice, "userPrivate/alice"), { lastPos: null })));

// --- koşu ödülü işaretleri ---------------------------------------------------------
await t("ödül alanıyla koşu oluşturma reddedilir", assertFails(setDoc(doc(alice, "users/alice/runs/r2"), { distanceMeters: 1, rewardClaimed: false })));
await t("koşu güncelleme reddedilir", assertFails(updateDoc(doc(alice, "users/alice/runs/r1"), { distanceMeters: 99999 })));

// --- engelleme ------------------------------------------------------------------
await t("engelleme ekleme", assertSucceeds(setDoc(doc(alice, "users/alice/blocked/bob"), { at: Date.now() })));
await t("engelleme okuma (sahibi)", assertSucceeds(getDoc(doc(alice, "users/alice/blocked/bob"))));
await t("engelleme listesi (sahibi)", assertSucceeds(getDocs(collection(alice, "users/alice/blocked"))));
await t("başkasının engel listesini okuma reddedilir", assertFails(getDoc(doc(bob, "users/alice/blocked/bob"))));
await t("başkası adına engelleme reddedilir", assertFails(setDoc(doc(bob, "users/alice/blocked/carol"), { at: 1 })));
await t("kendini engelleme reddedilir", assertFails(setDoc(doc(alice, "users/alice/blocked/alice"), { at: 1 })));
await t("engel kaldırma", assertSucceeds(deleteDoc(doc(alice, "users/alice/blocked/bob"))));

// --- simge yapılar / karolar --------------------------------------------------------
await t("yapı okuma", assertSucceeds(getDoc(doc(alice, "landmarks/cur_efes"))));
await t("girişsiz yapı okuma reddedilir", assertFails(getDoc(doc(anon, "landmarks/cur_efes"))));
await t("yapıyı kendine geçirme reddedilir", assertFails(updateDoc(doc(alice, "landmarks/cur_efes"), { ownerUid: "alice" })));
await t("yapı oluşturma reddedilir", assertFails(setDoc(doc(alice, "landmarks/fake"), { name: "X", lat: 0, lng: 0, tier: "legendary" })));
await t("yapı silme reddedilir", assertFails(deleteDoc(doc(alice, "landmarks/cur_efes"))));
await t("karo okuma reddedilir", assertFails(getDoc(doc(alice, "landmarkTiles/758:546"))));
await t("karo yazma reddedilir", assertFails(setDoc(doc(alice, "landmarkTiles/1:1"), { importedAt: Date.now() })));

// --- klanlar ------------------------------------------------------------------------
await t("klan okuma", assertSucceeds(getDoc(doc(alice, "clans/c1"))));
await t("klan üyelerini okuma", assertSucceeds(getDocs(collection(alice, "clans/c1/members"))));
await t("girişsiz klan okuma reddedilir", assertFails(getDoc(doc(anon, "clans/c1"))));
await t("klan oluşturma reddedilir", assertFails(setDoc(doc(alice, "clans/c2"), { name: "Hile", tag: "HL", leaderUid: "alice", memberCount: 1 })));
await t("klan güncelleme reddedilir", assertFails(updateDoc(doc(alice, "clans/c1"), { leaderUid: "alice" })));
await t("kendini üye yapma reddedilir", assertFails(setDoc(doc(alice, "clans/c1/members/alice"), { joinedAt: 1 })));
await t("klan etiketi okuma reddedilir", assertFails(getDoc(doc(alice, "clanTags/KRT"))));
await t("klan etiketi yazma reddedilir", assertFails(setDoc(doc(alice, "clanTags/NEW"), { clanId: "x" })));
await t("davet kodu okuma reddedilir", assertFails(getDoc(doc(alice, "clanInvites/ABCDEF"))));
await t("davet kodu yazma reddedilir", assertFails(setDoc(doc(alice, "clanInvites/ZZZZZZ"), { clanId: "c1" })));

// --- şikayetler -----------------------------------------------------------------------
await t("şikayet oluşturma", assertSucceeds(setDoc(doc(alice, "reports/alice_bob"), report("alice", "bob"))));
await t("şikayet okuma reddedilir", assertFails(getDoc(doc(alice, "reports/alice_bob"))));
await t("şikayet güncelleme reddedilir", assertFails(setDoc(doc(alice, "reports/alice_bob"), report("alice", "bob", { reason: "x" }))));
await t("şikayet silme reddedilir", assertFails(deleteDoc(doc(alice, "reports/alice_bob"))));
await t("başkası adına şikayet reddedilir", assertFails(setDoc(doc(alice, "reports/carol_bob"), report("carol", "bob"))));
await t("yanlış kimlikli şikayet reddedilir", assertFails(setDoc(doc(alice, "reports/alice_dan"), report("alice", "bob"))));
await t("kendini şikayet reddedilir", assertFails(setDoc(doc(alice, "reports/alice_alice"), report("alice", "alice"))));
await t("200+ karakter gerekçe reddedilir", assertFails(setDoc(doc(alice, "reports/alice_carol"), report("alice", "carol", { reason: "x".repeat(201) }))));
await t("200 karakter gerekçe kabul", assertSucceeds(setDoc(doc(alice, "reports/alice_carol"), report("alice", "carol", { reason: "x".repeat(200) }))));
await t("fazladan alanlı şikayet reddedilir", assertFails(setDoc(doc(bob, "reports/bob_carol"), report("bob", "carol", { weight: 10 }))));
await t("eski zamanlı şikayet reddedilir", assertFails(setDoc(doc(bob, "reports/bob_carol"), report("bob", "carol", { createdAt: 1 }))));
await t("girişsiz şikayet reddedilir", assertFails(setDoc(doc(anon, "reports/_bob"), report(null, "bob"))));

await env.cleanup();
console.log(`\n${pass} geçti, ${fail} başarısız`);
process.exit(fail ? 1 : 0);
