/**
 * Saf (Firebase'den bağımsız) iş kuralları. Gizlilik kararlarının tamamı burada
 * olduğu için kolayca test edilebilir.
 */

export const PROXIMITY_RADIUS_M = 1000; // "1 km içinde"
export const AROUND_RADIUS_M = 5000;
export const LOCATION_FRESH_MS = 10 * 60 * 1000; // 10 dk'dan eski konum geçersiz
export const PAIR_COOLDOWN_MS = 60 * 60 * 1000; // aynı çifte 1 saatte en fazla 1 bildirim
export const INVITE_COOLDOWN_MS = 3 * 60 * 60 * 1000; // aynı kişiye 3 saatte 1 davet
export const GRID_M = 100; // konum ~100 m'lik ızgaraya yuvarlanır
export const MIN_DURATION_MIN = 15;
export const MAX_DURATION_MIN = 8 * 60;

export const TAGS = ["any", "coffee", "walk", "food"] as const;
export type Tag = (typeof TAGS)[number];

export interface LatLng {
  lat: number;
  lng: number;
}

export interface Zone extends LatLng {
  radiusM: number;
}

export function isValidCoordinate(p: LatLng): boolean {
  return (
    Number.isFinite(p.lat) &&
    Number.isFinite(p.lng) &&
    Math.abs(p.lat) <= 90 &&
    Math.abs(p.lng) <= 180
  );
}

export function haversineMeters(a: LatLng, b: LatLng): number {
  const R = 6371000;
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(b.lat - a.lat);
  const dLng = toRad(b.lng - a.lng);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(a.lat)) * Math.cos(toRad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** Konumu ~gridM metrelik ızgaraya yuvarlar; tam konum sunucuda bile tutulmaz. */
export function coarsen(p: LatLng, gridM: number = GRID_M): LatLng {
  const latStep = gridM / 111320;
  const lngStep = gridM / (111320 * Math.max(0.01, Math.cos((p.lat * Math.PI) / 180)));
  return {
    lat: Math.round(p.lat / latStep) * latStep,
    lng: Math.round(p.lng / lngStep) * lngStep,
  };
}

/** Ev/iş gibi sessiz bölgelerden birinin içinde mi? */
export function insideAnyZone(p: LatLng, zones: Zone[]): boolean {
  return zones.some((z) => haversineMeters(p, z) <= z.radiusM);
}

export interface SessionLike {
  active: boolean;
  expiresAtMs: number;
}

export function isSessionLive(s: SessionLike | undefined, nowMs: number): boolean {
  return !!s && s.active && s.expiresAtMs > nowMs;
}

export function isLocationFresh(updatedAtMs: number, nowMs: number): boolean {
  return nowMs - updatedAtMs <= LOCATION_FRESH_MS;
}

export function pairKey(a: string, b: string): string {
  return a < b ? `${a}_${b}` : `${b}_${a}`;
}

export type DistanceBucket = "near" | "around" | "far";

/** Kesin mesafe asla dışarı verilmez; sadece kaba kova. */
export function distanceBucket(meters: number): DistanceBucket {
  if (meters <= PROXIMITY_RADIUS_M) return "near";
  if (meters <= AROUND_RADIUS_M) return "around";
  return "far";
}

export function cooldownPassed(lastMs: number | undefined, nowMs: number, cooldownMs: number): boolean {
  return lastMs === undefined || nowMs - lastMs >= cooldownMs;
}

export function clampDurationMinutes(m: unknown): number {
  const n = typeof m === "number" && Number.isFinite(m) ? Math.round(m) : 120;
  return Math.min(MAX_DURATION_MIN, Math.max(MIN_DURATION_MIN, n));
}

export function parseTag(t: unknown): Tag {
  return (TAGS as readonly string[]).includes(t as string) ? (t as Tag) : "any";
}

export interface CandidateFriend {
  uid: string;
  blockedEitherWay: boolean;
  session: SessionLike | undefined;
  location: (LatLng & { updatedAtMs: number }) | undefined;
  lastPairNotifiedMs: number | undefined;
}

/**
 * Bildirim kararı: iki taraf da aktif, engel yok, konumlar taze, 1 km içinde ve
 * soğuma süresi geçmiş olmalı.
 */
export function shouldNotifyPair(
  me: { session: SessionLike | undefined; location: LatLng },
  friend: CandidateFriend,
  nowMs: number,
): boolean {
  if (friend.blockedEitherWay) return false;
  if (!isSessionLive(me.session, nowMs)) return false;
  if (!isSessionLive(friend.session, nowMs)) return false;
  if (!friend.location || !isLocationFresh(friend.location.updatedAtMs, nowMs)) return false;
  if (haversineMeters(me.location, friend.location) > PROXIMITY_RADIUS_M) return false;
  return cooldownPassed(friend.lastPairNotifiedMs, nowMs, PAIR_COOLDOWN_MS);
}
