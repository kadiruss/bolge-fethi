/**
 * Sunucu tarafı rota doğrulama ve hücre hesabı (DESIGN §14). SAF modül.
 *
 * İstemci artık hücre YAZAMAZ; koşu sırasında GPS noktalarını parça parça
 * `submitRunPath` ile gönderir. Sunucu:
 *  - zaman damgalarını (artan, gelecekte değil, en fazla 15 dk eski),
 *  - GPS doğruluğunu, titremeyi,
 *  - 60 sn kayan pencere ortalama hızını (> 30 km/s → 10 dk araç soğuması),
 *  - parçalar arası sürekliliği (önceki parçanın son noktasından ışınlanma)
 * denetler ve geçilen hücreleri KENDİSİ hesaplar (Dart CellGrid ile aynı).
 *
 * `gap: true` işaretli nokta, istemcinin bilerek boşluk bıraktığı yerdir
 * (gizli bölge, istemci araç soğuması): öncesiyle arasına hücre çizilmez.
 * Boşluk 10 dk'dan kısaysa yine de hız denetlenir (ışınlanma engeli).
 */
import { haversineMeters, latStep, lngStep, maxSpeedKmh, vehicleCooldownMs, utcDay } from "./rules";

export const maxAccuracyM = 35;
export const minMoveM = 4;
export const windowMs = 60_000;
export const minWindowSpanMs = 15_000;
export const blatantSpeedKmh = 50;
export const maxSampleAgeMs = 15 * 60_000;
export const maxFutureSkewMs = 30_000;
export const maxSamplesPerChunk = 200;
export const maxCellsPerChunk = 300;
/** Günlük hücre puanı sınırı: uydurulmuş rotanın getirebileceği puan sınırlı. */
export const maxCellPointsPerDay = 600;

export interface PathSample {
  lat: number;
  lng: number;
  /** epoch ms */
  t: number;
  acc: number;
  gap?: boolean;
}

interface Pt {
  lat: number;
  lng: number;
  t: number;
}

export interface RunPathState {
  runId: string;
  last: Pt | null;
  window: Pt[];
  cooldownUntil: number | null;
  day: string;
  dayCellPoints: number;
}

export interface PathResult {
  state: RunPathState;
  /** Geçilen hücre kimlikleri (sıralı, tekrarsız) "row:col". */
  cells: string[];
  rejected: number;
  vehicle: boolean;
}

/** Dart `CellGrid.cellAt`. */
export function cellIdAt(lat: number, lng: number): string {
  return `${Math.floor(lat / latStep)}:${Math.floor(lng / lngStep)}`;
}

/** Dart `CellGrid.cellsAlongSegment` (12 m örnekleme). */
export function cellsAlongSegment(a: Pt, b: Pt): string[] {
  const meters = haversineMeters(a.lat, a.lng, b.lat, b.lng);
  const steps = Math.max(1, Math.ceil(meters / 12));
  const out: string[] = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const id = cellIdAt(a.lat + (b.lat - a.lat) * t, a.lng + (b.lng - a.lng) * t);
    if (out[out.length - 1] !== id) out.push(id);
  }
  return out;
}

function windowMeters(w: Pt[]): number {
  let m = 0;
  for (let i = 1; i < w.length; i++) m += haversineMeters(w[i - 1].lat, w[i - 1].lng, w[i].lat, w[i].lng);
  return m;
}

function validSample(s: unknown): s is PathSample {
  if (!s || typeof s !== "object") return false;
  const o = s as Record<string, unknown>;
  const ok = (v: unknown) => typeof v === "number" && Number.isFinite(v);
  return (
    ok(o.lat) && ok(o.lng) && ok(o.t) && ok(o.acc) &&
    Math.abs(o.lat as number) <= 90 && Math.abs(o.lng as number) <= 180
  );
}

export function freshState(runId: string, now: number, prev?: RunPathState | null): RunPathState {
  const day = utcDay(now);
  return {
    runId,
    last: null,
    window: [],
    cooldownUntil: prev?.cooldownUntil ?? null, // araç soğuması koşular arası da sürer
    day,
    dayCellPoints: prev && prev.day === day ? prev.dayCellPoints : 0,
  };
}

/** Bir parça GPS noktasını işler. */
export function processPath(
  prev: RunPathState | null,
  runId: string,
  samples: unknown[],
  now: number,
): PathResult {
  let st: RunPathState =
    prev && prev.runId === runId ? { ...prev, window: [...prev.window] } : freshState(runId, now, prev);
  if (st.day !== utcDay(now)) st = { ...st, day: utcDay(now), dayCellPoints: 0 };
  const seen = new Set<string>();
  const cells: string[] = [];
  const add = (ids: string[]) => {
    for (const id of ids) {
      if (!seen.has(id)) {
        seen.add(id);
        cells.push(id);
      }
    }
  };
  let rejected = 0;
  let vehicle = false;

  for (const raw of samples.slice(0, maxSamplesPerChunk)) {
    if (!validSample(raw)) {
      rejected++;
      continue;
    }
    const s = raw;
    const p: Pt = { lat: s.lat, lng: s.lng, t: s.t };
    if (s.acc > maxAccuracyM || s.t > now + maxFutureSkewMs || s.t < now - maxSampleAgeMs) {
      rejected++;
      continue;
    }
    const last = st.last;
    if (last && s.t <= last.t) {
      rejected++; // zaman geri gidemez
      continue;
    }
    const cooling = st.cooldownUntil != null && s.t < st.cooldownUntil;

    if (!last) {
      st.last = p;
      st.window = [p];
      if (!cooling) add([cellIdAt(p.lat, p.lng)]);
      continue;
    }
    const dist = haversineMeters(last.lat, last.lng, p.lat, p.lng);
    if (dist < minMoveM) continue; // titreme
    const dt = s.t - last.t;

    if (s.gap) {
      // Bilinçli boşluk: arasına hücre çizilmez. Kısa boşlukta ışınlanma denetlenir.
      if (dt < vehicleCooldownMs && (dist / (dt / 1000)) * 3.6 > maxSpeedKmh) {
        st.cooldownUntil = s.t + vehicleCooldownMs;
        vehicle = true;
      }
      st.last = p;
      st.window = [p];
      if (!(st.cooldownUntil != null && s.t < st.cooldownUntil)) add([cellIdAt(p.lat, p.lng)]);
      continue;
    }

    st.window.push(p);
    st.window = st.window.filter((w) => s.t - w.t <= windowMs);
    const span = st.window.length >= 2 ? st.window[st.window.length - 1].t - st.window[0].t : 0;
    const avg = span >= minWindowSpanMs ? (windowMeters(st.window) / span) * 3600 : null;
    const seg = (dist / (dt / 1000)) * 3.6;
    const tooFast = avg != null ? avg > maxSpeedKmh : seg > blatantSpeedKmh;
    if (tooFast) {
      st.cooldownUntil = s.t + vehicleCooldownMs;
      st.window = [p];
      st.last = p;
      vehicle = true;
      continue;
    }
    if (cooling) {
      st.last = p;
      continue;
    }
    add(cellsAlongSegment(last, p));
    st.last = p;
  }
  return { state: st, cells: cells.slice(0, maxCellsPerChunk), rejected, vehicle };
}

/** Saf: hücre puanlarını günlük sınıra göre kırpar. */
export function capCellPoints(state: RunPathState, earned: number): { points: number; state: RunPathState } {
  const room = Math.max(0, maxCellPointsPerDay - state.dayCellPoints);
  const points = Math.min(room, Math.max(0, earned));
  return { points, state: { ...state, dayCellPoints: state.dayCellPoints + points } };
}

export function stateFromDoc(v: unknown): RunPathState | null {
  if (!v || typeof v !== "object") return null;
  const m = v as Record<string, unknown>;
  if (typeof m.runId !== "string" || typeof m.day !== "string") return null;
  const pt = (x: unknown): Pt | null => {
    if (!x || typeof x !== "object") return null;
    const o = x as Record<string, unknown>;
    return typeof o.lat === "number" && typeof o.lng === "number" && typeof o.t === "number"
      ? { lat: o.lat, lng: o.lng, t: o.t }
      : null;
  };
  return {
    runId: m.runId,
    last: pt(m.last),
    window: Array.isArray(m.window) ? (m.window.map(pt).filter(Boolean) as Pt[]) : [],
    cooldownUntil: typeof m.cooldownUntil === "number" ? m.cooldownUntil : null,
    day: m.day,
    dayCellPoints: typeof m.dayCellPoints === "number" ? m.dayCellPoints : 0,
  };
}
