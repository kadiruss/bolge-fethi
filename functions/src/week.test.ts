import { test } from "node:test";
import assert from "node:assert/strict";
import { isoWeekKey, isEntitled } from "./week";

test("isoWeekKey Dart ile aynı sonuçları verir", () => {
  assert.equal(isoWeekKey(new Date(Date.UTC(2026, 10, 28))), "2026-W48");
  assert.equal(isoWeekKey(new Date(Date.UTC(2027, 0, 1))), "2026-W53");
  assert.equal(isoWeekKey(new Date(Date.UTC(2024, 11, 30))), "2025-W01");
});

test("abonelik durumları", () => {
  assert.equal(isEntitled("SUBSCRIPTION_STATE_ACTIVE"), true);
  assert.equal(isEntitled("SUBSCRIPTION_STATE_IN_GRACE_PERIOD"), true);
  assert.equal(isEntitled("SUBSCRIPTION_STATE_EXPIRED"), false);
  assert.equal(isEntitled("SUBSCRIPTION_STATE_ON_HOLD"), false);
  assert.equal(isEntitled(undefined), false);
});
