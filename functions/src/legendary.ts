/** Elle hazırlanmış efsanevi simge yapılar (DESIGN §2). */
import data from "./data/legendary.json";
import { cellRegion, radiusMeters } from "./rules";

export interface LegendaryEntry {
  slug: string;
  name: string;
  nameEn: string;
  lat: number;
  lng: number;
  country: string;
  /** Koordinat ~100 m'den daha belirsiz olabilir. */
  approx?: boolean;
}

export const legendary: LegendaryEntry[] = data as LegendaryEntry[];

/** Yalnızca statik alanlar: sahiplik alanları ASLA burada yok (merge ile yazılır). */
export function legendaryDoc(e: LegendaryEntry): { id: string; data: Record<string, unknown> } {
  return {
    id: `cur_${e.slug}`,
    data: {
      name: e.name,
      nameEn: e.nameEn,
      lat: e.lat,
      lng: e.lng,
      tier: "legendary",
      radiusM: radiusMeters("legendary"),
      region: cellRegion(e.lat, e.lng),
      source: "curated",
      country: e.country,
    },
  };
}
