import { test } from "node:test";
import assert from "node:assert/strict";
import {
  avatarOwner,
  buildNotification,
  isInvalidTokenError,
  ownerFields,
  ownerFieldsChanged,
  reportId,
  shouldHidePhoto,
  validateReport,
} from "./profile";
import { RuleError } from "./economy";

test("şikayet doğrulama", () => {
  assert.equal(reportId("a", "b"), "a_b");
  assert.deepEqual(validateReport("a", { targetUid: "b", reason: "  uygunsuz  " }), {
    targetUid: "b",
    reason: "uygunsuz",
  });
  assert.deepEqual(validateReport("a", { targetUid: "b" }), { targetUid: "b", reason: "" });
  assert.throws(() => validateReport("a", { targetUid: "a" }), RuleError);
  assert.throws(() => validateReport("a", { targetUid: "x/y" }), RuleError);
  assert.throws(() => validateReport("a", { targetUid: "b", reason: "x".repeat(201) }), RuleError);
  assert.doesNotThrow(() => validateReport("a", { targetUid: "b", reason: "x".repeat(200) }));
  assert.equal(shouldHidePhoto(2), false);
  assert.equal(shouldHidePhoto(3), true);
});

test("avatar yolu", () => {
  assert.equal(avatarOwner("avatars/abc123.jpg"), "abc123");
  assert.equal(avatarOwner("avatars/abc/def.jpg"), null);
  assert.equal(avatarOwner("avatars/abc.png"), null);
  assert.equal(avatarOwner("other/abc.jpg"), null);
  assert.equal(avatarOwner(undefined), null);
});

test("sahip alanları: klan bayrağı öncelikli, gizli foto null", () => {
  const flag = { pattern: "solid", colors: [1, 2, 3], emblem: "none" };
  const clanFlag = { pattern: "cross", colors: [4, 5, 6], emblem: "lion" };
  assert.deepEqual(ownerFields({ name: "Ali", photoUrl: "u", flag }, null), {
    ownerName: "Ali", ownerPhotoUrl: "u", ownerClanId: null, ownerClanTag: null, ownerFlag: flag,
  });
  assert.deepEqual(
    ownerFields({ name: "Ali", photoUrl: "u", photoHidden: true, flag, clanId: "c", clanTag: "KS" }, clanFlag),
    { ownerName: "Ali", ownerPhotoUrl: null, ownerClanId: "c", ownerClanTag: "KS", ownerFlag: clanFlag },
  );
  assert.equal(ownerFieldsChanged({ name: "a", totalCells: 1 }, { name: "a", totalCells: 2 }), false);
  assert.equal(ownerFieldsChanged({ name: "a" }, { name: "b" }), true);
  assert.equal(ownerFieldsChanged({ flag }, { flag: { ...flag, emblem: "star" } }), true);
  assert.equal(ownerFieldsChanged({ clanId: "x" }, {}), true);
  assert.equal(ownerFieldsChanged({}, undefined), false);
});

test("bildirim metinleri ve geçersiz jeton", () => {
  const base = { ownerUid: "o", landmarkId: "cur_big_ben", landmarkName: "Big Ben", attackerName: "Ayşe" };
  assert.equal(buildNotification({ type: "siegeStarted", ...base }).title, "⚔️ Big Ben saldırı altında!");
  const c = buildNotification({ type: "captured", ...base });
  assert.equal(c.title, "🏳️ Big Ben elinden gitti");
  assert.deepEqual(c.data, { type: "captured", landmarkId: "cur_big_ben" });
  assert.equal(isInvalidTokenError({ code: "messaging/registration-token-not-registered" }), true);
  assert.equal(isInvalidTokenError({ errorInfo: { code: "messaging/invalid-registration-token" } }), true);
  assert.equal(isInvalidTokenError({ code: "messaging/internal-error" }), false);
  assert.equal(isInvalidTokenError(new Error("x")), false);
});
