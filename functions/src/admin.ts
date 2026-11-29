/** Firebase Admin tembel başlatma + callable yardımcıları. */
import { getApps, initializeApp } from "firebase-admin/app";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import { CallableRequest, HttpsError, onCall } from "firebase-functions/v2/https";
import { RuleError } from "./economy";

export function db(): Firestore {
  if (!getApps().length) initializeApp();
  return getFirestore();
}

/** Giriş zorunlu callable; RuleError → HttpsError (Türkçe mesaj). */
export function authedCall<T>(
  handler: (uid: string, data: Record<string, unknown>, req: CallableRequest) => Promise<T>,
) {
  return onCall(async (req) => {
    const uid = req.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Oturum gerekli.");
    const data =
      typeof req.data === "object" && req.data !== null ? (req.data as Record<string, unknown>) : {};
    try {
      return await handler(uid, data, req);
    } catch (e) {
      if (e instanceof RuleError) throw new HttpsError(e.code, e.message);
      throw e;
    }
  });
}

export function requireId(v: unknown, what = "Kimlik"): string {
  if (typeof v !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(v)) {
    throw new RuleError("invalid-argument", `${what} geçersiz.`);
  }
  return v;
}

export function requireLatLng(lat: unknown, lng: unknown): { lat: number; lng: number } {
  if (
    typeof lat !== "number" || typeof lng !== "number" ||
    !Number.isFinite(lat) || !Number.isFinite(lng) ||
    Math.abs(lat) > 90 || Math.abs(lng) > 180
  ) {
    throw new RuleError("invalid-argument", "Konum geçersiz.");
  }
  return { lat, lng };
}
