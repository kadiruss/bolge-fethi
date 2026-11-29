import { initializeTestEnvironment, assertFails, assertSucceeds } from "@firebase/rules-unit-testing";
import { readFileSync } from "node:fs";
import { ref, uploadBytes, getBytes, deleteObject } from "firebase/storage";

const env = await initializeTestEnvironment({
  projectId: "demo-bolge",
  storage: { rules: readFileSync(new URL("../../storage.rules", import.meta.url), "utf8"), host: "127.0.0.1", port: 9199 },
});
const alice = env.authenticatedContext("alice").storage();
const bob = env.authenticatedContext("bob").storage();
const anon = env.unauthenticatedContext().storage();
const jpeg = (n) => new Uint8Array(n);
const meta = { contentType: "image/jpeg" };
let pass = 0, fail = 0;
async function t(name, p) { try { await p; console.log("✓", name); pass++; } catch (e) { console.log("✗", name, e.message); fail++; } }

await t("kendi avatarını yükleme", assertSucceeds(uploadBytes(ref(alice, "avatars/alice.jpg"), jpeg(1024), meta)));
await t("başkasının avatarına yazma reddedilir", assertFails(uploadBytes(ref(bob, "avatars/alice.jpg"), jpeg(1024), meta)));
await t("PNG reddedilir", assertFails(uploadBytes(ref(alice, "avatars/alice.jpg"), jpeg(1024), { contentType: "image/png" })));
await t("512 KB ve üstü reddedilir", assertFails(uploadBytes(ref(alice, "avatars/alice.jpg"), jpeg(512 * 1024), meta)));
await t("512 KB altı kabul", assertSucceeds(uploadBytes(ref(alice, "avatars/alice.jpg"), jpeg(512 * 1024 - 1), meta)));
await t("başka dosya adı reddedilir", assertFails(uploadBytes(ref(alice, "avatars/alice.png"), jpeg(10), meta)));
await t("başka klasör reddedilir", assertFails(uploadBytes(ref(alice, "other/alice.jpg"), jpeg(10), meta)));
await t("girişsiz yükleme reddedilir", assertFails(uploadBytes(ref(anon, "avatars/alice.jpg"), jpeg(10), meta)));
await t("giriş yapan okuyabilir", assertSucceeds(getBytes(ref(bob, "avatars/alice.jpg"))));
await t("girişsiz okuma reddedilir", assertFails(getBytes(ref(anon, "avatars/alice.jpg"))));
await t("başkasının avatarını silme reddedilir", assertFails(deleteObject(ref(bob, "avatars/alice.jpg"))));
await t("kendi avatarını silme", assertSucceeds(deleteObject(ref(alice, "avatars/alice.jpg"))));

await env.cleanup();
console.log(`\n${pass} geçti, ${fail} başarısız`);
process.exit(fail ? 1 : 0);
