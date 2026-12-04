import { describe, expect, it } from "vitest";
import {
  PAIR_COOLDOWN_MS,
  clampDurationMinutes,
  coarsen,
  distanceBucket,
  haversineMeters,
  insideAnyZone,
  isValidCoordinate,
  pairKey,
  parseTag,
  shouldNotifyPair,
  type CandidateFriend,
} from "./logic";

const NOW = 1_700_000_000_000;
const live = { active: true, expiresAtMs: NOW + 3600_000 };
const mall = { lat: 41.0, lng: 29.0 };
// ~500 m kuzeyde
const near = { lat: 41.0045, lng: 29.0 };
// ~3 km kuzeyde
const around = { lat: 41.027, lng: 29.0 };

const friend = (over: Partial<CandidateFriend> = {}): CandidateFriend => ({
  uid: "f",
  blockedEitherWay: false,
  session: live,
  location: { ...near, updatedAtMs: NOW - 60_000 },
  lastPairNotifiedMs: undefined,
  ...over,
});

describe("geometry", () => {
  it("haversine ~500 m", () => {
    const d = haversineMeters(mall, near);
    expect(d).toBeGreaterThan(480);
    expect(d).toBeLessThan(520);
  });

  it("coarsen stays within the grid", () => {
    const c = coarsen({ lat: 41.01234, lng: 29.01234 });
    expect(haversineMeters(c, { lat: 41.01234, lng: 29.01234 })).toBeLessThan(100);
  });

  it("validates coordinates", () => {
    expect(isValidCoordinate({ lat: 91, lng: 0 })).toBe(false);
    expect(isValidCoordinate({ lat: NaN, lng: 0 })).toBe(false);
    expect(isValidCoordinate(mall)).toBe(true);
  });

  it("quiet zones", () => {
    expect(insideAnyZone(mall, [{ ...mall, radiusM: 150 }])).toBe(true);
    expect(insideAnyZone(near, [{ ...mall, radiusM: 150 }])).toBe(false);
  });
});

describe("buckets & helpers", () => {
  it("never exposes exact distance", () => {
    expect(distanceBucket(900)).toBe("near");
    expect(distanceBucket(3000)).toBe("around");
    expect(distanceBucket(30_000)).toBe("far");
  });
  it("pairKey is symmetric", () => {
    expect(pairKey("a", "b")).toBe(pairKey("b", "a"));
  });
  it("clamps duration", () => {
    expect(clampDurationMinutes(1)).toBe(15);
    expect(clampDurationMinutes(99999)).toBe(480);
    expect(clampDurationMinutes("x")).toBe(120);
  });
  it("parses tags", () => {
    expect(parseTag("coffee")).toBe("coffee");
    expect(parseTag("hack")).toBe("any");
  });
});

describe("shouldNotifyPair", () => {
  const me = { session: live, location: mall };

  it("notifies when both active and within 1 km", () => {
    expect(shouldNotifyPair(me, friend(), NOW)).toBe(true);
  });
  it("does nothing if I am not active", () => {
    expect(shouldNotifyPair({ ...me, session: undefined }, friend(), NOW)).toBe(false);
    expect(
      shouldNotifyPair({ ...me, session: { active: true, expiresAtMs: NOW - 1 } }, friend(), NOW),
    ).toBe(false);
  });
  it("does nothing if friend is not active", () => {
    expect(shouldNotifyPair(me, friend({ session: undefined }), NOW)).toBe(false);
    expect(shouldNotifyPair(me, friend({ session: { active: false, expiresAtMs: NOW + 1000 } }), NOW)).toBe(false);
  });
  it("respects blocks", () => {
    expect(shouldNotifyPair(me, friend({ blockedEitherWay: true }), NOW)).toBe(false);
  });
  it("ignores stale locations", () => {
    expect(shouldNotifyPair(me, friend({ location: { ...near, updatedAtMs: NOW - 11 * 60_000 } }), NOW)).toBe(false);
  });
  it("ignores friends beyond 1 km", () => {
    expect(shouldNotifyPair(me, friend({ location: { ...around, updatedAtMs: NOW } }), NOW)).toBe(false);
  });
  it("applies cooldown", () => {
    expect(shouldNotifyPair(me, friend({ lastPairNotifiedMs: NOW - 60_000 }), NOW)).toBe(false);
    expect(shouldNotifyPair(me, friend({ lastPairNotifiedMs: NOW - PAIR_COOLDOWN_MS }), NOW)).toBe(true);
  });
});
