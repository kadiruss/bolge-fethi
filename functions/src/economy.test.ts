import { test } from "node:test";
import assert from "node:assert/strict";
import { RuleError, computeCollection, evaluateRunReward, pathLengthMeters, planTower } from "./economy";
import { HOUR } from "./rules";
import {
  checkCanJoin,
  generateInviteCode,
  normalizeInviteCode,
  pickNewLeader,
  validateClanInput,
} from "./clans";

const NOW = Date.UTC(2026, 10, 28, 12);
const code = (fn: () => unknown) => {
  try {
    fn();
  } catch (e) {
    assert.ok(e instanceof RuleError, String(e));
    return e.code;
  }
  return "ok";
};

test("collectIncome: yapı başına floor, toplamda Pro", () => {
  const owned = [
    { id: "a", tier: "legendary" as const, incomeSince: NOW - 3 * HOUR }, // 300
    { id: "b", tier: "local" as const, incomeSince: NOW - 30 * HOUR }, // 120 (24 sa)
    { id: "c", tier: "historic" as const, incomeSince: NOW - 2.5 * HOUR }, // 50
    { id: "d", tier: "historic" as const, incomeSince: null },
  ];
  assert.deepEqual(computeCollection(owned, false, NOW), { collected: 470, ids: ["a", "b", "c", "d"] });
  assert.equal(computeCollection(owned.slice(0, 1), true, NOW).collected, 375);
  assert.equal(computeCollection([], true, NOW).collected, 0);
});

test("buildTower kuralları", () => {
  const l = { ownerUid: "u", tier: "historic" as const };
  const p = { uid: "u", coins: 500, isPro: false };
  assert.deepEqual(planTower(l, p, 0, NOW), { builderUid: "u", builtAt: NOW, cost: 200 });
  assert.equal(code(() => planTower({ ...l, ownerUid: "x" }, p, 0, NOW)), "failed-precondition");
  assert.equal(
    code(() => planTower({ ...l, tower: { builderUid: "u", builtAt: 0, cost: 200 } }, p, 0, NOW)),
    "already-exists",
  );
  assert.equal(code(() => planTower(l, p, 3, NOW)), "resource-exhausted");
  assert.equal(code(() => planTower(l, { ...p, isPro: true }, 5, NOW)), "ok");
  assert.equal(code(() => planTower(l, { ...p, isPro: true }, 6, NOW)), "resource-exhausted");
  assert.equal(code(() => planTower(l, { ...p, coins: 199 }, 0, NOW)), "failed-precondition");
  assert.equal(planTower({ ownerUid: "u", tier: "legendary" }, { ...p, coins: 1000 }, 0, NOW).cost, 1000);
});

test("koşu ödülü: km başına 10, günlük 100, hız sınırı, bir kez", () => {
  const run = { startedAt: NOW - HOUR, durationSec: 1800, distanceMeters: 4370 };
  assert.deepEqual(evaluateRunReward(run, {}, NOW), { reward: 43, day: "2026-11-28", today: 43, points: 21 });
  assert.deepEqual(
    evaluateRunReward(
      { ...run, distanceMeters: 20000, durationSec: 7200 },
      { runRewardDay: "2026-11-28", runRewardToday: 70 },
      NOW,
    ),
    // Günlük altın sınırı doldu ama puan sınırsız: 20 km × 5 = 100.
    { reward: 30, day: "2026-11-28", today: 100, points: 100 },
  );
  // dünkü sayaç bugüne taşınmaz
  assert.equal(evaluateRunReward(run, { runRewardDay: "2026-11-27", runRewardToday: 100 }, NOW).reward, 43);
  // 10 km / 15 dk = 40 km/s → 0
  assert.equal(evaluateRunReward({ ...run, distanceMeters: 10000, durationSec: 900 }, {}, NOW).reward, 0);
  assert.equal(evaluateRunReward({ ...run, distanceMeters: 10000, durationSec: 900 }, {}, NOW).points, 0); // araç: puan da yok
  assert.equal(evaluateRunReward({ ...run, durationSec: 0 }, {}, NOW).reward, 0);
  assert.equal(code(() => evaluateRunReward({ ...run, rewardClaimed: true }, {}, NOW)), "already-exists");
  assert.equal(code(() => evaluateRunReward({ durationSec: 1 }, {}, NOW)), "invalid-argument");
  assert.equal(code(() => evaluateRunReward({ ...run, startedAt: NOW + HOUR }, {}, NOW)), "invalid-argument");
});

test("koşu mesafesi kayıtlı yolla sınırlanır", () => {
  const path = [41, 29, 41.009, 29]; // ~1000 m
  const len = pathLengthMeters(path)!;
  assert.ok(Math.abs(len - 1000.7) < 1, String(len));
  assert.equal(pathLengthMeters([1, 2]), null);
  assert.equal(evaluateRunReward({ durationSec: 600, distanceMeters: 9000, path }, {}, NOW).reward, 10);
});

test("klan girdisi doğrulama", () => {
  const flag = { pattern: "cross", colors: [1, 2, 3], emblem: "lion" };
  assert.deepEqual(validateClanInput({ name: "  Kurt   Sürüsü ", tag: "ks1", flag }), {
    name: "Kurt Sürüsü",
    tag: "KS1",
    flag,
  });
  // Türkçe harfler (demo klanı "RÜZ" ile aynı kural); "i" → "İ" (tr-TR).
  assert.equal(validateClanInput({ name: "Rüzgar", tag: "rüz", flag }).tag, "RÜZ");
  assert.equal(validateClanInput({ name: "Kılıç", tag: "kılı", flag }).tag, "KILI");
  assert.equal(validateClanInput({ name: "İzmir", tag: "izm", flag }).tag, "İZM");
  assert.equal(code(() => validateClanInput({ name: "ab", tag: "AB", flag })), "invalid-argument");
  assert.equal(code(() => validateClanInput({ name: "x".repeat(25), tag: "AB", flag })), "invalid-argument");
  assert.equal(code(() => validateClanInput({ name: "Abc", tag: "A", flag })), "invalid-argument");
  assert.equal(code(() => validateClanInput({ name: "Abc", tag: "ABCDE", flag })), "invalid-argument");
  assert.equal(code(() => validateClanInput({ name: "Abc", tag: "A-B", flag })), "invalid-argument");
  assert.equal(
    code(() => validateClanInput({ name: "Abc", tag: "AB", flag: { ...flag, colors: [1] } })),
    "invalid-argument",
  );
  assert.equal(code(() => validateClanInput(null)), "invalid-argument");
});

test("davet kodu", () => {
  assert.match(generateInviteCode(), /^[A-HJ-NP-Z2-9]{6}$/);
  assert.equal(generateInviteCode(() => 0), "AAAAAA");
  assert.equal(generateInviteCode(() => 0.999999), "999999");
  assert.equal(normalizeInviteCode(" abcdef "), "ABCDEF");
  assert.equal(code(() => normalizeInviteCode("ABCDE0")), "invalid-argument");
  assert.equal(code(() => normalizeInviteCode("ABC")), "invalid-argument");
});

test("klana katılma ve lider devri", () => {
  assert.equal(code(() => checkCanJoin({}, { memberCount: 29 })), "ok");
  assert.equal(code(() => checkCanJoin({}, { memberCount: 30 })), "resource-exhausted");
  assert.equal(code(() => checkCanJoin({ clanId: "x" }, { memberCount: 1 })), "failed-precondition");
  assert.equal(code(() => checkCanJoin({}, null)), "not-found");
  const members = [
    { uid: "leader", joinedAt: 1 },
    { uid: "c", joinedAt: 30 },
    { uid: "b", joinedAt: 20 },
  ];
  assert.equal(pickNewLeader(members, "leader"), "b");
  assert.equal(pickNewLeader([{ uid: "leader", joinedAt: 1 }], "leader"), null);
});
