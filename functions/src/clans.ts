/** Klan kurallarının saf kısımları (DESIGN §6). */
import { FlagSpec, maxClanMembers, validateFlag } from "./rules";
import { RuleError } from "./economy";

/** Karışmayan harfler (0/O, 1/I yok). */
export const inviteAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
export const inviteCodeLength = 6;

export interface ClanInput {
  name: string;
  tag: string;
  flag: FlagSpec;
}

/** Girdiyi doğrular, adı kırpar ve etiketi büyük harfe çevirir. */
export function validateClanInput(data: unknown): ClanInput {
  const d = (typeof data === "object" && data !== null ? data : {}) as Record<string, unknown>;
  const name = typeof d.name === "string" ? d.name.trim().replace(/\s+/g, " ") : "";
  if (name.length < 3 || name.length > 24) {
    throw new RuleError("invalid-argument", "Klan adı 3-24 karakter olmalı.");
  }
  const tag = typeof d.tag === "string" ? d.tag.trim().toLocaleUpperCase("tr-TR") : "";
  // Türkçe büyük harfler de geçerli (ör. "RÜZ"); istemci ve demo ile aynı.
  if (!/^[A-Z0-9ÇĞİÖŞÜ]{2,4}$/u.test(tag)) {
    throw new RuleError("invalid-argument", "Etiket 2-4 harf/rakam olmalı.");
  }
  // Klan kurmak zaten Pro gerektirir: tüm desen/amblemler serbest.
  const flag = validateFlag(d.flag, true);
  if (!flag) throw new RuleError("invalid-argument", "Bayrak geçersiz.");
  return { name, tag, flag };
}

export function normalizeInviteCode(code: unknown): string {
  const c = typeof code === "string" ? code.trim().toUpperCase() : "";
  if (c.length !== inviteCodeLength || [...c].some((ch) => !inviteAlphabet.includes(ch))) {
    throw new RuleError("invalid-argument", "Davet kodu geçersiz.");
  }
  return c;
}

export function generateInviteCode(random: () => number = Math.random): string {
  let s = "";
  for (let i = 0; i < inviteCodeLength; i++) {
    s += inviteAlphabet[Math.floor(random() * inviteAlphabet.length) % inviteAlphabet.length];
  }
  return s;
}

export function checkCanJoin(
  user: { clanId?: string | null },
  clan: { memberCount?: number } | null,
): void {
  if (user.clanId) throw new RuleError("failed-precondition", "Zaten bir klandasın.");
  if (!clan) throw new RuleError("not-found", "Klan bulunamadı.");
  if ((clan.memberCount ?? 0) >= maxClanMembers) {
    throw new RuleError("resource-exhausted", `Klan dolu (en fazla ${maxClanMembers}).`);
  }
}

/** Lider ayrılırken yeni lider: ayrılan hariç en eski üye. */
export function pickNewLeader(
  members: { uid: string; joinedAt: number }[],
  leavingUid: string,
): string | null {
  const rest = members
    .filter((m) => m.uid !== leavingUid)
    .sort((a, b) => a.joinedAt - b.joinedAt || (a.uid < b.uid ? -1 : 1));
  return rest[0]?.uid ?? null;
}
