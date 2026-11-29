import { test } from "node:test";
import assert from "node:assert/strict";
import { defenseKeys, nextWeekly } from "./score";

test("haftalık puan: aynı hafta eklenir, yeni hafta sıfırlanır", () => {
  assert.deepEqual(nextWeekly({ weeklyScore: 40, scoreWeek: "2026-W48" }, 5, "2026-W48"), {
    weeklyScore: 45,
    scoreWeek: "2026-W48",
  });
  assert.deepEqual(nextWeekly({ weeklyScore: 40, scoreWeek: "2026-W47" }, 5, "2026-W48"), {
    weeklyScore: 5,
    scoreWeek: "2026-W48",
  });
  assert.deepEqual(nextWeekly({}, 7, "2026-W48"), { weeklyScore: 7, scoreWeek: "2026-W48" });
});

test("savunma hile anahtarları: ikili günlük, yapı+savunmacı", () => {
  const a = { landmarkId: "cur_efes", defenderUid: "d", attackerUid: "a", points: 10 };
  const t = Date.UTC(2026, 10, 29, 12);
  const k = defenseKeys(a, t);
  assert.equal(k.pair, "a_d_2026-11-29");
  assert.equal(k.cooldown, "cur_efes_d");
  // Ertesi gün aynı ikili yeniden puan üretebilir
  assert.notEqual(defenseKeys(a, t + 24 * 3_600_000).pair, k.pair);
});
