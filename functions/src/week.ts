/** ISO-8601 hafta anahtarı, ör. "2026-W48". Dart'taki isoWeekKey ile aynı. */
export function isoWeekKey(date: Date): string {
  const d = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()));
  const weekday = d.getUTCDay() === 0 ? 7 : d.getUTCDay();
  d.setUTCDate(d.getUTCDate() + 4 - weekday); // perşembe
  const firstDay = Date.UTC(d.getUTCFullYear(), 0, 1);
  const week = Math.floor((d.getTime() - firstDay) / 86400000 / 7) + 1;
  return `${d.getUTCFullYear()}-W${String(week).padStart(2, "0")}`;
}

/** Play abonelik durumu Pro sayılır mı? */
export function isEntitled(state: string | null | undefined): boolean {
  return (
    state === "SUBSCRIPTION_STATE_ACTIVE" ||
    state === "SUBSCRIPTION_STATE_IN_GRACE_PERIOD" ||
    // İptal edildi ama dönem sonuna kadar hâlâ geçerli.
    state === "SUBSCRIPTION_STATE_CANCELED"
  );
}
