import { test } from "node:test";
import assert from "node:assert/strict";
import * as R from "./rules";

const H = R.HOUR;

// DESIGN §11 test vektörleri — her satır.
test("towerLevel(0 sa) = 1", () => assert.equal(R.towerLevel(0), 1));
test("towerLevel(0.99 sa) = 1", () => assert.equal(R.towerLevel(0.99 * H), 1));
test("towerLevel(5 sa) = 6", () => assert.equal(R.towerLevel(5 * H), 6));
test("towerLevel(100 sa) = 24", () => assert.equal(R.towerLevel(100 * H), 24));

test("requiredAttackers(L=1/6/7/12/13/24) = 1/1/2/2/3/4", () => {
  assert.deepEqual([1, 6, 7, 12, 13, 24].map(R.requiredAttackers), [1, 1, 2, 2, 3, 4]);
});

test("siegeMinutes(L=1/5/12/24) = 5/25/60/60", () => {
  assert.deepEqual([1, 5, 12, 24].map(R.siegeMinutes), [5, 25, 60, 60]);
});

test("captureRequirement(sahipsiz) = 1 kişi, 120 sn", () => {
  assert.deepEqual(R.captureRequirement({}, 0), { attackers: 1, durationSec: 120 });
  assert.deepEqual(R.captureRequirement({ ownerUid: null, tower: null }, 0), {
    attackers: 1,
    durationSec: 120,
  });
});

test("captureRequirement(sahipli, kulesiz) = 1 kişi, 180 sn", () => {
  assert.deepEqual(R.captureRequirement({ ownerUid: "u" }, 0), { attackers: 1, durationSec: 180 });
});

test("captureRequirement(kuleli) seviyeye göre", () => {
  const now = 1_000 * H;
  const tower = (hours: number) => ({ builderUid: "u", builtAt: now - hours * H, cost: 50 });
  assert.deepEqual(R.captureRequirement({ ownerUid: "u", tower: tower(0) }, now), {
    attackers: 1,
    durationSec: 300,
  });
  // 6 saat ayakta → L7 → 2 kişi, 35 dk
  assert.deepEqual(R.captureRequirement({ ownerUid: "u", tower: tower(6) }, now), {
    attackers: 2,
    durationSec: 35 * 60,
  });
  assert.deepEqual(R.captureRequirement({ ownerUid: "u", tower: tower(500) }, now), {
    attackers: 4,
    durationSec: 3600,
  });
});

test("income(legendary, 3 sa, pro=false) = 300", () => {
  assert.equal(R.applyPro(R.income("legendary", 3 * H), false), 300);
});
test("income(local, 30 sa, pro=false) = 120 (24 sa sınırı)", () => {
  assert.equal(R.applyPro(R.income("local", 30 * H), false), 120);
});
test("income(historic, 2.5 sa) = 50", () => assert.equal(R.income("historic", 2.5 * H), 50));
test("toplam 300 (pro=true) = 375", () => assert.equal(R.applyPro(300, true), 375));
test("towerRefund(1000) / towerRefund(55) = 500 / 27", () => {
  assert.equal(R.towerRefund(1000), 500);
  assert.equal(R.towerRefund(55), 27);
});
test("runReward(4.37 km, bugün 0) = 43", () => assert.equal(R.runReward(4370, 0), 43));
test("runReward(20 km, bugün 70) = 30", () => assert.equal(R.runReward(20000, 70), 30));
test("runReward günlük sınır dolu = 0", () => assert.equal(R.runReward(20000, 100), 0));

test("tier tablosu", () => {
  assert.deepEqual(
    (["local", "historic", "legendary"] as const).map((t) => [
      R.radiusMeters(t),
      R.incomePerHour(t),
      R.towerCost(t),
    ]),
    [
      [60, 5, 50],
      [100, 20, 200],
      [150, 100, 1000],
    ],
  );
  assert.equal(R.towerLimit(false), 3);
  assert.equal(R.towerLimit(true), 6);
  assert.equal(R.parseTier("bogus"), "local");
});

test("cellRegion Dart CellId.region ile aynı (negatif koordinatlar dahil)", () => {
  assert.equal(R.cellRegion(41.0082, 28.9784), "4100:2318");
  assert.equal(R.cellRegion(-22.9519, -43.2106), "-2296:-3457");
  assert.equal(R.cellRegion(-0.0001, -0.0001), "-1:-1");
  assert.equal(R.cellRegion(0.0001, 0.0001), "0:0");
  assert.equal(R.cellRegion(51.5007, -0.1246), "5150:-10");
  assert.equal(R.floorDiv(-1, 25), -1);
  assert.equal(R.floorDiv(-25, 25), -1);
  assert.equal(R.floorDiv(-26, 25), -2);
});

test("tileKey ve sınırları", () => {
  assert.equal(R.tileKey(41.0082, 28.9784), "820:579");
  assert.equal(R.tileKey(-33.8568, 151.2153), "-678:3024");
  assert.deepEqual(R.tileBounds("820:579"), [41, 28.95, 41.05, 29]);
  assert.deepEqual(R.tileBounds("-678:3024"), [-33.9, 151.2, -33.85, 151.25]);
});

test("haversine", () => {
  const d = R.haversineMeters(41, 29, 41.001, 29);
  assert.ok(Math.abs(d - 111.19) < 0.1, String(d));
});

test("utcDay", () => {
  assert.equal(R.utcDay(Date.UTC(2026, 10, 28, 23, 59)), "2026-11-28");
});

test("validateFlag", () => {
  const ok = { pattern: "horizontal", colors: [4293467747, 4294967295, 4280391411], emblem: "star" };
  assert.deepEqual(R.validateFlag(ok, false), ok);
  assert.equal(R.validateFlag({ ...ok, pattern: "cross" }, false), null);
  assert.notEqual(R.validateFlag({ ...ok, pattern: "cross", emblem: "lion" }, true), null);
  assert.equal(R.validateFlag({ ...ok, colors: [1, 2] }, true), null);
  assert.equal(R.validateFlag({ ...ok, colors: [1, 2, 1.5] }, true), null);
  assert.equal(R.validateFlag({ ...ok, extra: 1 }, true), null);
  assert.equal(R.validateFlag(null, true), null);
  assert.equal(R.validateFlag({ ...ok, emblem: "skull" }, true), null);
});

// --- DESIGN §12 test vektörleri ---------------------------------------------
import {
  capturePoints,
  defensePoints,
  holdPoints,
  runPoints,
  captureRequirement as req,
  HOUR,
} from "./rules";

test("ele geçirme puanı zorluğa göre (§12 tablosu)", () => {
  const unowned = req({ ownerUid: null }, 0);
  const noTower = req({ ownerUid: "x" }, 0);
  const tower = (hours: number) =>
    req({ ownerUid: "x", tower: { builderUid: "x", builtAt: 0, cost: 1 } }, hours * HOUR);
  assert.equal(capturePoints("local", unowned), 12);
  assert.equal(capturePoints("local", noTower), 13);
  assert.equal(capturePoints("local", tower(0)), 15); // L1
  assert.equal(capturePoints("local", tower(6)), 80); // L7
  assert.equal(capturePoints("local", tower(12)), 190); // L13
  assert.equal(capturePoints("local", tower(100)), 250); // L24
  assert.equal(capturePoints("historic", unowned), 36);
  assert.equal(capturePoints("historic", tower(6)), 240);
  assert.equal(capturePoints("historic", tower(12)), 570);
  assert.equal(capturePoints("legendary", tower(0)), 150);
  assert.equal(capturePoints("legendary", tower(6)), 800);
  assert.equal(capturePoints("legendary", tower(100)), 2500);
});

test("savunma puanı = floor(ele geçirme / 2)", () => {
  const tower24 = req({ ownerUid: "x", tower: { builderUid: "x", builtAt: 0, cost: 1 } }, 100 * HOUR);
  assert.equal(defensePoints("legendary", tower24), 1250);
  assert.equal(defensePoints("local", req({ ownerUid: "x" }, 0)), 6);
});

test("elde tutma ve koşu puanı", () => {
  assert.equal(holdPoints("legendary", 3 * HOUR), 30);
  assert.equal(holdPoints("historic", 30 * HOUR), 72); // 24 sa sınırı
  assert.equal(holdPoints("local", 0.5 * HOUR), 0);
  assert.equal(runPoints(4370, 9), 21);
  assert.equal(runPoints(20000, 12), 100); // günlük sınır yok
  assert.equal(runPoints(20000, 45), 0); // araç
});
