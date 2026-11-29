import { test } from "node:test";
import assert from "node:assert/strict";
import {
  PathSample,
  capCellPoints,
  cellIdAt,
  cellsAlongSegment,
  maxCellPointsPerDay,
  processPath,
} from "./path";

const LAT = 40.99;
const LNG = 29.027;
const NOW = Date.UTC(2026, 10, 29, 12);
const S = 1000;
const north = (m: number) => LAT + m / 111320;
/** [count] nokta, her biri [stepM] kuzeye, [stepS] arayla; son nokta ≈ NOW. */
function walk(count: number, stepM: number, stepS: number, from = 0, t0 = NOW - count * stepS * S): PathSample[] {
  return Array.from({ length: count }, (_, i) => ({
    lat: north(from + (i + 1) * stepM),
    lng: LNG,
    t: t0 + (i + 1) * stepS * S,
    acc: 5,
  }));
}

test("hücre kimliği Dart CellGrid ile aynı (negatif dahil)", () => {
  assert.equal(cellIdAt(40.99, 29.027), `${Math.floor(40.99 / 0.0004)}:${Math.floor(29.027 / 0.0005)}`);
  // Değerler Dart `CellGrid.cellAt` çıktısıyla karşılaştırıldı.
  assert.equal(cellIdAt(-33.8568, -151.2153), "-84642:-302431");
  assert.equal(cellIdAt(40.99, 29.027), "102475:58054");
  assert.equal(cellIdAt(0.0004, -0.0005), "1:-1");
  const seg = cellsAlongSegment({ lat: LAT, lng: LNG, t: 0 }, { lat: north(400), lng: LNG, t: 1 });
  assert.ok(seg.length >= 9 && seg.length <= 11, `${seg.length}`);
});

test("yürüyüş: hücreler sunucuda hesaplanır, parçalar arası süreklilik", () => {
  const a = processPath(null, "r1", walk(6, 14, 10, 0, NOW - 120 * S), NOW);
  assert.equal(a.vehicle, false);
  assert.ok(a.cells.length >= 2);
  // İkinci parça kaldığı yerden devam eder; hücre listesi kesintisiz.
  const b = processPath(a.state, "r1", walk(6, 14, 10, 84, NOW - 60 * S), NOW);
  assert.equal(b.vehicle, false);
  assert.ok(b.cells.length >= 1);
  assert.equal(b.rejected, 0);
});

test("araç: 60 sn ortalaması > 30 km/s → hücre yok + 10 dk soğuma", () => {
  const r = processPath(null, "r1", walk(8, 120, 10), NOW); // 43 km/s
  assert.equal(r.vehicle, true);
  // Pencere 15 sn dolmadan ilk parça (43 km/s < 50) sayılabilir — istemci RunTracker ile aynı.
  // Yürüyüşte aynı 960 m ~22 hücre verirdi; araçta en fazla ilk 120 m.
  assert.ok(r.cells.length <= 5, `araçta yalnızca ilk parça: ${r.cells.length}`);
  assert.ok(r.state.cooldownUntil! > NOW);
  // Soğuma sürerken yürüyüş de hücre vermez
  const w = processPath(r.state, "r1", walk(3, 14, 10, 1200, NOW - 30 * S), NOW);
  assert.equal(w.cells.length, 0);
});

test("ışınlanma: parçalar arası 2 km / 30 sn reddedilir", () => {
  const a = processPath(null, "r1", walk(4, 14, 10, 0, NOW - 90 * S), NOW);
  const jump = processPath(a.state, "r1", walk(3, 14, 10, 2000, NOW - 30 * S), NOW);
  assert.equal(jump.vehicle, true);
  assert.equal(jump.cells.length, 0);
});

test("eski (geçmişe dönük) ve gelecekteki noktalar reddedilir", () => {
  const old = walk(5, 14, 10, 0, NOW - 60 * 60 * S); // 1 saat önce
  const r = processPath(null, "r1", old, NOW);
  assert.equal(r.rejected, 5);
  assert.equal(r.cells.length, 0);
  const future = [{ lat: LAT, lng: LNG, t: NOW + 5 * 60 * S, acc: 5 }];
  assert.equal(processPath(null, "r1", future, NOW).rejected, 1);
});

test("zaman geri gidemez, kötü doğruluk ve bozuk veri atılır", () => {
  const s = walk(3, 14, 10);
  const r = processPath(null, "r1", [s[1], s[0], { ...s[2], acc: 80 }, { lat: "x" }, null], NOW);
  assert.equal(r.rejected, 4);
});

test("gap: gizli bölge boşluğuna hücre çizilmez; uzun boşluk taze başlangıç", () => {
  const a = processPath(null, "r1", walk(3, 14, 10, 0, NOW - 14 * 60 * S), NOW);
  // 12 dk sonra 900 m ötede (ev gizli bölgesini geçti): soğuma yok, ara hücre yok
  const after: PathSample[] = [{ lat: north(942), lng: LNG, t: NOW - 60 * S, acc: 5, gap: true }];
  const b = processPath(a.state, "r1", after, NOW);
  assert.equal(b.vehicle, false);
  assert.deepEqual(b.cells, [cellIdAt(north(942), LNG)]);
  // Kısa boşlukta ışınlanma yine yakalanır
  const c = processPath(a.state, "r1", [{ lat: north(3000), lng: LNG, t: NOW - 13 * 60 * S, acc: 5, gap: true }], NOW);
  assert.equal(c.vehicle, true);
});

test("yeni koşu yeni durum; araç soğuması koşular arası sürer", () => {
  const car = processPath(null, "r1", walk(8, 120, 10), NOW);
  const next = processPath(car.state, "r2", walk(3, 14, 10, 5000, NOW - 30 * S), NOW);
  assert.equal(next.cells.length, 0, "soğuma yeni koşuda da geçerli");
});

test("günlük hücre puanı sınırı", () => {
  const st = processPath(null, "r1", [], NOW).state;
  const a = capCellPoints({ ...st, dayCellPoints: maxCellPointsPerDay - 5 }, 20);
  assert.equal(a.points, 5);
  assert.equal(a.state.dayCellPoints, maxCellPointsPerDay);
  assert.equal(capCellPoints(a.state, 10).points, 0);
});
