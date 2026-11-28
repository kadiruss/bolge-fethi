import { initializeTestEnvironment, assertFails, assertSucceeds } from "@firebase/rules-unit-testing";
import { readFileSync } from "node:fs";
import { doc, setDoc, updateDoc, getDoc } from "firebase/firestore";

const env = await initializeTestEnvironment({
  projectId: "demo-bolge",
  firestore: { rules: readFileSync(new URL("../../firestore.rules", import.meta.url), "utf8"), host: "127.0.0.1", port: 8085 },
});
const alice = env.authenticatedContext("alice").firestore();
const bob = env.authenticatedContext("bob").firestore();
const anon = env.unauthenticatedContext().firestore();
const cell = (owner, extra = {}) => ({ ownerId: owner, ownerName: "A", color: 4280391411, capturedAt: Date.now(), region: "1:2", ...extra });
let pass = 0, fail = 0;
async function t(name, p) { try { await p; console.log("✓", name); pass++; } catch (e) { console.log("✗", name, e.message); fail++; } }

await t("profil oluşturma", assertSucceeds(setDoc(doc(alice, "users/alice"), { name: "Alice", color: 1 })));
await t("puanla profil oluşturma reddedilir", assertFails(setDoc(doc(bob, "users/bob"), { name: "Bobby", color: 1, totalCells: 9999 })));
await t("kendine Pro verme reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { isPro: true })));
await t("haftalık puan şişirme reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { weeklyCells: 500 })));
await t("isim değiştirme", assertSucceeds(updateDoc(doc(alice, "users/alice"), { name: "Alice2" })));
await t("başkasının profilini değiştirme reddedilir", assertFails(updateDoc(doc(bob, "users/alice"), { name: "Hacked" })));
await t("kısa isim reddedilir", assertFails(updateDoc(doc(alice, "users/alice"), { name: "A" })));
await t("hücre fethetme", assertSucceeds(setDoc(doc(alice, "cells/101:-20"), cell("alice"))));
await t("bob alice'in hücresini kendi adına alabilir", assertSucceeds(setDoc(doc(bob, "cells/101:-20"), cell("bob"))));
await t("başkası adına hücre yazma reddedilir", assertFails(setDoc(doc(bob, "cells/5:5"), cell("alice"))));
await t("eski zaman damgası reddedilir", assertFails(setDoc(doc(alice, "cells/6:6"), cell("alice", { capturedAt: Date.now() - 3600000 }))));
await t("fazladan alan reddedilir", assertFails(setDoc(doc(alice, "cells/7:7"), cell("alice", { strength: 99 }))));
await t("geçersiz hücre kimliği reddedilir", assertFails(setDoc(doc(alice, "cells/abc"), cell("alice"))));
await t("girişsiz okuma reddedilir", assertFails(getDoc(doc(anon, "cells/101:-20"))));
await t("koşu kaydı", assertSucceeds(setDoc(doc(alice, "users/alice/runs/r1"), { distanceMeters: 1 })));
await t("başkasının koşularını okuma reddedilir", assertFails(getDoc(doc(bob, "users/alice/runs/r1"))));
await t("purchases erişimi reddedilir", assertFails(getDoc(doc(alice, "purchases/x"))));
await env.cleanup();
console.log(`\n${pass} geçti, ${fail} başarısız`);
process.exit(fail ? 1 : 0);
