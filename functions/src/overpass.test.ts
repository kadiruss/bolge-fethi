import { test } from "node:test";
import assert from "node:assert/strict";
import fixture from "./fixtures/overpass_istanbul.json";
import {
  buildOverpassQuery,
  exclusionReason,
  fetchOverpass,
  parseOverpass,
  tierOf,
} from "./overpass";
import { legendary, legendaryDoc } from "./legendary";
import { cellRegion, haversineMeters, tileKey } from "./rules";

const legendaryPts = legendary.map((l) => ({ lat: l.lat, lng: l.lng }));

test("Overpass sorgusu karo sınırlarını ve dahil kurallarını içerir", () => {
  const q = buildOverpassQuery("820:579");
  assert.match(q, /\[out:json\]\[timeout:25\]\[bbox:41,28\.95,41\.05,29\];/);
  assert.match(q, /nwr\["historic"~"\^\(castle\|fort\|ruins\|archaeological_site\|city_gate\|tower\|palace\|monastery\)\$"\]\["name"\];/);
  assert.match(q, /nwr\["tourism"~"\^\(attraction\|museum\|viewpoint\)\$"\]\["name"\];/);
  assert.match(q, /nwr\["man_made"~"\^\(tower\|lighthouse\)\$"\]\["tourism"\]\["name"\];/);
  assert.match(q, /nwr\["amenity"~"\^\(fountain\|clock\)\$"\]\["name"\];/);
  assert.match(q, /nwr\["place"="square"\]\["name"\];/);
  assert.match(q, /out center tags;$/);
});

test("fixture: hariç tutma, tier, tekilleştirme ve sıralama", () => {
  const out = parseOverpass(fixture, legendaryPts);
  assert.deepEqual(
    out.map((o) => o.id),
    [
      "osm_node_1001", // Galata (wikidata, historic) — way kopyası atıldı
      "osm_node_1002",
      "osm_way_2010",
      "osm_way_2007", // manastır kalıntısı: wikipedia + heritage → historic
      "osm_node_1008",
      "osm_node_1009",
      "osm_node_1012",
      "osm_node_1016",
      "osm_way_2005", // yaya meydanı
      "osm_way_2006",
    ],
  );
  const byId = Object.fromEntries(out.map((o) => [o.id, o.data]));
  assert.deepEqual(byId.osm_node_1001, {
    name: "Galata Kulesi",
    lat: 41.025636,
    lng: 28.974167,
    tier: "historic",
    radiusM: 100,
    region: cellRegion(41.025636, 28.974167),
    source: "osm",
    osmId: "node/1001",
  });
  assert.equal(byId.osm_node_1012.tier, "local", "wikipedia var ama heritage/historic yok");
  assert.equal(byId.osm_node_1008.radiusM, 60);
  assert.equal(byId.osm_way_2010.lat, 41.0065, "way için center kullanılır");
  // Hariç: cami, kilise, mezarlık, anıt, askeri, özel, adsız, karayolu, demiryolu,
  // havaalanı, aktif manastır, efsanevi yapıya yakın olanlar, tourism'siz kule.
  for (const id of [
    "osm_node_1004", "osm_way_2002", "osm_way_2003", "osm_node_1005", "osm_way_2004",
    "osm_node_1006", "osm_node_1007", "osm_way_2008", "osm_node_1013", "osm_node_1015",
    "osm_relation_3002", "osm_node_1003", "osm_node_1010", "osm_node_1011", "osm_node_1014",
    "osm_relation_3001", "osm_way_2009", "osm_way_2001",
  ]) {
    assert.ok(!(id in byId), id);
  }
});

test("efsanevi yapıya 300 m'den yakın sonuçlar atılır, uzaktakiler kalır", () => {
  const el = (id: number, lat: number, lon: number) => ({
    type: "node", id, lat, lon, tags: { name: `X${id}`, tourism: "attraction" },
  });
  const out = parseOverpass({ elements: [el(1, 41.0115, 28.9834 + 0.003), el(2, 41.0115, 28.9834 + 0.004)] }, [
    { lat: 41.0115, lng: 28.9834 },
  ]);
  // 0.003° boylam ≈ 252 m (atılır), 0.004° ≈ 336 m (kalır)
  assert.deepEqual(out.map((o) => o.id), ["osm_node_2"]);
});

test("karo başına en fazla 40, önce wikidata'lılar", () => {
  const elements = Array.from({ length: 60 }, (_, i) => ({
    type: "node",
    id: i + 1,
    lat: 40 + i * 0.001,
    lon: 30,
    tags: { name: `Yer ${i}`, tourism: "museum", ...(i % 3 === 0 ? { wikidata: `Q${i}` } : {}) },
  }));
  const out = parseOverpass({ elements });
  assert.equal(out.length, 40);
  assert.equal(out.filter((o) => o.hasWikidata).length, 20);
  assert.ok(out.slice(0, 20).every((o) => o.hasWikidata));
});

test("exclusionReason ve tierOf", () => {
  assert.equal(exclusionReason({ amenity: "place_of_worship" }), "worship");
  assert.equal(exclusionReason({ building: "synagogue" }), "worship");
  assert.equal(exclusionReason({ amenity: "grave_yard" }), "cemetery");
  assert.equal(exclusionReason({ historic: "tomb" }), "memorial");
  assert.equal(exclusionReason({ historic: "wayside_shrine" }), "memorial");
  assert.equal(exclusionReason({ military: "bunker" }), "military");
  assert.equal(exclusionReason({ access: "no" }), "private");
  assert.equal(exclusionReason({ highway: "pedestrian", place: "square" }), null);
  assert.equal(exclusionReason({ historic: "castle" }), null);
  assert.equal(tierOf({ wikidata: "Q1", historic: "castle" }), "historic");
  assert.equal(tierOf({ wikipedia: "x", heritage: "1" }), "historic");
  assert.equal(tierOf({ historic: "castle" }), "local");
  assert.equal(tierOf({ wikidata: "Q1", tourism: "museum" }), "local");
});

test("bozuk yanıt boş liste döner", () => {
  assert.deepEqual(parseOverpass(null), []);
  assert.deepEqual(parseOverpass({ elements: "x" }), []);
  assert.deepEqual(parseOverpass({ elements: [null, { type: "area", id: 1 }] }), []);
});

test("fetchOverpass: POST gövdesi, HTTP hatası ve zaman aşımı", async () => {
  let body = "";
  const ok = (async (_url: string, init: RequestInit) => {
    body = String(init.body);
    return new Response(JSON.stringify({ elements: [] }), { status: 200 });
  }) as unknown as typeof fetch;
  assert.deepEqual(await fetchOverpass("[out:json];", 1000, ok), { elements: [] });
  assert.equal(body, "data=" + encodeURIComponent("[out:json];"));

  const bad = (async () => new Response("busy", { status: 429 })) as unknown as typeof fetch;
  await assert.rejects(fetchOverpass("q", 1000, bad), /429/);

  const hang = ((_u: string, init: RequestInit) =>
    new Promise((_res, rej) => init.signal!.addEventListener("abort", () => rej(new Error("aborted"))))) as unknown as typeof fetch;
  await assert.rejects(fetchOverpass("q", 20, hang), /aborted/);
});

// --- Efsanevi liste --------------------------------------------------------

test("efsanevi liste: ~80 kayıt, benzersiz slug, geçerli koordinat", () => {
  assert.ok(legendary.length >= 75, String(legendary.length));
  const slugs = new Set<string>();
  for (const l of legendary) {
    assert.match(l.slug, /^[a-z0-9_]+$/);
    assert.ok(!slugs.has(l.slug), l.slug);
    slugs.add(l.slug);
    assert.ok(l.lat >= -90 && l.lat <= 90 && l.lng >= -180 && l.lng <= 180, l.slug);
    assert.match(l.country, /^[A-Z]{2}$/);
    assert.ok(l.name && l.nameEn, l.slug);
  }
});

test("efsanevi liste ibadet yeri / mezar anıtı içermez", () => {
  const banned = /ayasofya|hagia|sultanahmet|notre|sagrada|cami|mosque|church|kilise|cathedral|katedral|basilica(?! cistern)|s[üu]mela|monastery|manast[ıi]r|an[ıi]tkabir|vatican|angkor|redeemer|kurtar[ıi]c[ıi]/i;
  for (const l of legendary) {
    assert.ok(!banned.test(l.name) && !banned.test(l.nameEn) && !banned.test(l.slug), l.slug);
  }
});

test("efsanevi yapılar birbirine 300 m'den yakın değil", () => {
  for (let i = 0; i < legendary.length; i++) {
    for (let j = i + 1; j < legendary.length; j++) {
      const a = legendary[i];
      const b = legendary[j];
      assert.ok(haversineMeters(a.lat, a.lng, b.lat, b.lng) >= 300, `${a.slug} ~ ${b.slug}`);
    }
  }
});

test("legendaryDoc: cur_ id, legendary tier, 150 m, Dart ile aynı region", () => {
  const e = legendary.find((l) => l.slug === "machu_picchu")!;
  const d = legendaryDoc(e);
  assert.equal(d.id, "cur_machu_picchu");
  assert.deepEqual(d.data, {
    name: "Machu Picchu",
    nameEn: "Machu Picchu",
    lat: -13.1631,
    lng: -72.545,
    tier: "legendary",
    radiusM: 150,
    region: cellRegion(-13.1631, -72.545),
    source: "curated",
    country: "PE",
  });
  // row = floor(-13.1631/0.0004) = -32908 → floorDiv 25 = -1317
  // col = floor(-72.545/0.0005) = -145090 → -5804
  assert.equal(d.data.region, "-1317:-5804");
  assert.ok(!("ownerUid" in d.data));
  assert.equal(tileKey(e.lat, e.lng), "-264:-1451");
});
