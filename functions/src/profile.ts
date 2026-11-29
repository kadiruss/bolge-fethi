/** Profil, moderasyon ve bildirimlerin saf kısımları (DESIGN §4, §8). */
import { FlagSpec } from "./rules";
import { RuleError } from "./economy";
import type { SiegeEvent } from "./siege";

export const reportsToHide = 3;
export const maxReasonLength = 200;

export function reportId(reporterUid: string, targetUid: string): string {
  return `${reporterUid}_${targetUid}`;
}

export function validateReport(
  reporterUid: string,
  data: unknown,
): { targetUid: string; reason: string } {
  const d = (typeof data === "object" && data !== null ? data : {}) as Record<string, unknown>;
  const targetUid = d.targetUid;
  if (typeof targetUid !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(targetUid)) {
    throw new RuleError("invalid-argument", "Geçersiz kullanıcı.");
  }
  if (targetUid === reporterUid) throw new RuleError("invalid-argument", "Kendini şikayet edemezsin.");
  const reason = typeof d.reason === "string" ? d.reason.trim() : "";
  if (reason.length > maxReasonLength) {
    throw new RuleError("invalid-argument", `Gerekçe en fazla ${maxReasonLength} karakter olmalı.`);
  }
  return { targetUid, reason };
}

export function shouldHidePhoto(distinctReporters: number): boolean {
  return distinctReporters >= reportsToHide;
}

/** `avatars/{uid}.jpg` → uid; başka yol ise null. */
export function avatarOwner(objectName: string | undefined): string | null {
  const m = /^avatars\/([A-Za-z0-9_-]{1,128})\.jpg$/.exec(objectName ?? "");
  return m ? m[1] : null;
}

// --- Sahip alanlarının yapılara yayılması -----------------------------------

export interface OwnerFields {
  ownerName: string | null;
  ownerPhotoUrl: string | null;
  ownerClanId: string | null;
  ownerClanTag: string | null;
  ownerFlag: FlagSpec | null;
}

const PROFILE_KEYS = ["name", "photoUrl", "photoHidden", "flag", "clanId", "clanTag"];

/** Yapılarda görünen profil alanlarından biri değişti mi? */
export function ownerFieldsChanged(
  before: Record<string, unknown> | undefined,
  after: Record<string, unknown> | undefined,
): boolean {
  if (!after) return false;
  return PROFILE_KEYS.some((k) => JSON.stringify(before?.[k] ?? null) !== JSON.stringify(after[k] ?? null));
}

/** Yapıda gösterilecek sahip alanları (klan varsa klan bayrağı). */
export function ownerFields(user: Record<string, unknown>, clanFlag: FlagSpec | null): OwnerFields {
  const s = (v: unknown) => (typeof v === "string" ? v : null);
  const clanId = s(user.clanId);
  const ownFlag = user.flag && typeof user.flag === "object" ? (user.flag as FlagSpec) : null;
  return {
    ownerName: s(user.name),
    ownerPhotoUrl: user.photoHidden === true ? null : s(user.photoUrl),
    ownerClanId: clanId,
    ownerClanTag: clanId ? s(user.clanTag) : null,
    ownerFlag: (clanId ? clanFlag : null) ?? ownFlag,
  };
}

// --- Bildirimler -------------------------------------------------------------

export function buildNotification(e: SiegeEvent): {
  title: string;
  body: string;
  data: Record<string, string>;
} {
  if (e.type === "siegeStarted") {
    return {
      title: `⚔️ ${e.landmarkName} saldırı altında!`,
      body: `${e.attackerName} kuşatma başlattı. Savunmaya koş!`,
      data: { type: e.type, landmarkId: e.landmarkId },
    };
  }
  return {
    title: `🏳️ ${e.landmarkName} elinden gitti`,
    body: `${e.attackerName} yapını ele geçirdi.`,
    data: { type: e.type, landmarkId: e.landmarkId },
  };
}

const INVALID_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
]);

/** FCM jetonu artık geçersiz mi (silinmeli)? */
export function isInvalidTokenError(err: unknown): boolean {
  const code = (err as { code?: unknown; errorInfo?: { code?: unknown } })?.code ??
    (err as { errorInfo?: { code?: unknown } })?.errorInfo?.code;
  return typeof code === "string" && INVALID_TOKEN_CODES.has(code);
}
