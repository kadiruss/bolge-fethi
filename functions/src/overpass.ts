/**
 * OpenStreetMap / Overpass içe aktarma (DESIGN §2). Saf kısım: sorgu üretimi,
 * yanıt ayrıştırma, hariç tutma, tier, tekilleştirme, 40 sınırı. Ağ çağrısı
 * `fetchOverpass` içinde (zaman aşımı ile).
 */
import {
  LandmarkTier,
  cellRegion,
  haversineMeters,
  radiusMeters,
  tileBounds,
} from "./rules";

export const OVERPASS_URL = "https://overpass-api.de/api/interpreter";
export const maxPerTile = 40;
export const legendaryDedupeM = 300;
/** Aynı adlı (node + way gibi) kopyaların atıldığı mesafe. */
export const sameNameDedupeM = 150;

export interface OsmElement {
  type: "node" | "way" | "relation";
  id: number;
  lat?: number;
  lon?: number;
  center?: { lat: number; lon: number };
  tags?: Record<string, string>;
}

export interface OsmLandmark {
  id: string;
  data: {
    name: string;
    lat: number;
    lng: number;
    tier: LandmarkTier;
    radiusM: number;
    region: string;
    source: "osm";
    osmId: string;
  };
  hasWikidata: boolean;
}

const HISTORIC_INCLUDE = "castle|fort|ruins|archaeological_site|city_gate|tower|palace|monastery";

/** 0.05°'lik karo için Overpass QL sorgusu. */
export function buildOverpassQuery(tileKey: string, timeoutSec = 25): string {
  const [s, w, n, e] = tileBounds(tileKey);
  return [
    `[out:json][timeout:${timeoutSec}][bbox:${s},${w},${n},${e}];`,
    "(",
    `  nwr["historic"~"^(${HISTORIC_INCLUDE})$"]["name"];`,
    `  nwr["tourism"~"^(attraction|museum|viewpoint)$"]["name"];`,
    `  nwr["man_made"~"^(tower|lighthouse)$"]["tourism"]["name"];`,
    `  nwr["amenity"~"^(fountain|clock)$"]["name"];`,
    `  nwr["place"="square"]["name"];`,
    ");",
    "out center tags;",
  ].join("\n");
}

const WORSHIP_BUILDINGS = new Set([
  "mosque", "church", "synagogue", "temple", "cathedral", "chapel", "shrine", "basilica",
]);
const EXCLUDED_HISTORIC = new Set(["memorial", "grave", "wayside_shrine", "tomb", "wayside_cross"]);

/** Güvenlik/saygı nedeniyle hariç tutulanlar. Gerekçe metni döner; dahilse null. */
export function exclusionReason(tags: Record<string, string>): string | null {
  if (tags.amenity === "place_of_worship") return "worship";
  if (tags.building && WORSHIP_BUILDINGS.has(tags.building)) return "worship";
  if (tags.landuse === "cemetery" || tags.amenity === "grave_yard") return "cemetery";
  if (tags.historic && EXCLUDED_HISTORIC.has(tags.historic)) return "memorial";
  if (tags.military !== undefined || tags.landuse === "military") return "military";
  // Yorum: OSM'de meydanlar çoğunlukla `highway=pedestrian` alanıdır; yaya
  // meydanı güvenli olduğundan yalnızca bu birleşim hariç tutulmaz.
  if (tags.highway !== undefined && !(tags.place === "square" && tags.highway === "pedestrian")) {
    return "highway";
  }
  if (tags.railway !== undefined) return "railway";
  if (tags.aeroway !== undefined) return "aeroway";
  if (tags.access === "private" || tags.access === "no") return "private";
  // Manastır yalnızca tarihi yapı olarak (ör. harabe); hâlâ dini kurum ise hariç.
  if (tags.historic === "monastery" && tags.religion && tags.ruins !== "yes" && !tags.abandoned) {
    return "worship";
  }
  return null;
}

/** Dahil etme kurallarına uyuyor mu (sorgu ile aynı mantık, güvenlik için yeniden). */
export function matchesInclude(tags: Record<string, string>): boolean {
  if (!tags.name) return false;
  if (tags.historic && new RegExp(`^(${HISTORIC_INCLUDE})$`).test(tags.historic)) return true;
  if (tags.tourism && /^(attraction|museum|viewpoint)$/.test(tags.tourism)) return true;
  if (tags.man_made && /^(tower|lighthouse)$/.test(tags.man_made) && tags.tourism) return true;
  if (tags.amenity && /^(fountain|clock)$/.test(tags.amenity)) return true;
  if (tags.place === "square") return true;
  return false;
}

export function tierOf(tags: Record<string, string>): LandmarkTier {
  const wiki = !!(tags.wikidata || tags.wikipedia);
  const heritage = !!(tags.heritage || tags.historic);
  return wiki && heritage ? "historic" : "local";
}

function normName(s: string) {
  return s.toLocaleLowerCase("tr").replace(/\s+/g, " ").trim();
}

/**
 * Overpass JSON yanıtını yapı belgelerine dönüştürür.
 * @param nearbyLegendary 300 m tekilleştirmesi için efsanevi yapı konumları.
 */
export function parseOverpass(
  json: unknown,
  nearbyLegendary: { lat: number; lng: number }[] = [],
): OsmLandmark[] {
  const elements = (json as { elements?: unknown })?.elements;
  if (!Array.isArray(elements)) return [];
  const candidates: OsmLandmark[] = [];
  for (const raw of elements as OsmElement[]) {
    if (!raw || !["node", "way", "relation"].includes(raw.type)) continue;
    const tags = raw.tags ?? {};
    const name = (tags.name ?? "").trim();
    if (!name || !matchesInclude(tags) || exclusionReason(tags)) continue;
    const lat = raw.lat ?? raw.center?.lat;
    const lng = raw.lon ?? raw.center?.lon;
    if (typeof lat !== "number" || typeof lng !== "number") continue;
    if (nearbyLegendary.some((l) => haversineMeters(l.lat, l.lng, lat, lng) < legendaryDedupeM)) continue;
    const tier = tierOf(tags);
    candidates.push({
      id: `osm_${raw.type}_${raw.id}`,
      data: {
        name: name.slice(0, 80),
        lat,
        lng,
        tier,
        radiusM: radiusMeters(tier),
        region: cellRegion(lat, lng),
        source: "osm",
        osmId: `${raw.type}/${raw.id}`,
      },
      hasWikidata: !!tags.wikidata,
    });
  }
  // Önce wikidata'lılar, sonra historic tier, sonra kararlı sıra.
  candidates.sort(
    (a, b) =>
      Number(b.hasWikidata) - Number(a.hasWikidata) ||
      Number(b.data.tier === "historic") - Number(a.data.tier === "historic") ||
      (a.id < b.id ? -1 : a.id > b.id ? 1 : 0),
  );
  const out: OsmLandmark[] = [];
  for (const c of candidates) {
    const dup = out.some(
      (o) =>
        normName(o.data.name) === normName(c.data.name) &&
        haversineMeters(o.data.lat, o.data.lng, c.data.lat, c.data.lng) < sameNameDedupeM,
    );
    if (dup) continue;
    out.push(c);
    if (out.length >= maxPerTile) break;
  }
  return out;
}

/** Overpass'a POST eder; zaman aşımında AbortError fırlatır. */
export async function fetchOverpass(
  query: string,
  timeoutMs = 25_000,
  fetchImpl: typeof fetch = fetch,
): Promise<unknown> {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetchImpl(OVERPASS_URL, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "User-Agent": "BolgeFethi/1.0 (game server)",
      },
      body: "data=" + encodeURIComponent(query),
      signal: ctrl.signal,
    });
    if (!res.ok) throw new Error(`Overpass HTTP ${res.status}`);
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}
