import {
  SERVICE_CATALOG,
  SERVICE_IDS,
  isServiceId,
  servicesByCategory,
} from "@/lib/service-catalog";

describe("service catalog", () => {
  it("has an entry for every id", () => {
    expect(Object.keys(SERVICE_CATALOG).sort()).toEqual([...SERVICE_IDS].sort());
  });

  it.each(SERVICE_IDS)("%s has a valid definition", (id) => {
    const e = SERVICE_CATALOG[id];
    expect(e.healthPath.startsWith("/")).toBe(true);
    expect(e.defaultPort).toBeGreaterThan(0);
    if (e.authShape === "apiKey") {
      expect(Boolean(e.apiKeyHeader) || Boolean(e.apiKeyQueryParam)).toBe(true);
    }
  });

  it("groups every service exactly once", () => {
    const flat = servicesByCategory().flatMap(([, ids]) => ids);
    expect(flat.sort()).toEqual([...SERVICE_IDS].sort());
  });

  it("isServiceId guards unknown values", () => {
    expect(isServiceId("radarr")).toBe(true);
    expect(isServiceId("nope")).toBe(false);
    expect(isServiceId(42)).toBe(false);
  });
});
