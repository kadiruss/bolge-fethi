/**
 * Efsanevi yapıları `landmarks/cur_{slug}` olarak yazar. Yalnızca statik alanlar
 * merge edilir: mevcut sahiplik/kule/kuşatma alanları korunur.
 *
 * Komut satırı: `npm run seed` (Application Default Credentials veya
 * FIRESTORE_EMULATOR_HOST + GCLOUD_PROJECT ile).
 */
import type { Firestore } from "firebase-admin/firestore";
import { LegendaryEntry, legendary, legendaryDoc } from "./legendary";

export async function writeLegendary(
  firestore: Firestore,
  entries: LegendaryEntry[] = legendary,
): Promise<number> {
  for (let i = 0; i < entries.length; i += 400) {
    const batch = firestore.batch();
    for (const e of entries.slice(i, i + 400)) {
      const d = legendaryDoc(e);
      batch.set(firestore.doc(`landmarks/${d.id}`), d.data, { merge: true });
    }
    await batch.commit();
  }
  return entries.length;
}

if (require.main === module) {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const { db } = require("./admin") as typeof import("./admin");
  writeLegendary(db())
    .then((n) => {
      console.log(`${n} efsanevi yapı yazıldı.`);
      process.exit(0);
    })
    .catch((e) => {
      console.error(e);
      process.exit(1);
    });
}
