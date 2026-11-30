import { SERVICE_IDS } from "@/lib/service-catalog";
import { DEFAULT_SERVICE_CONFIG, sanitizeServicesConfig } from "@/store/config-schema";

describe("sanitizeServicesConfig", () => {
  it("returns defaults for non-objects", () => {
    for (const input of [undefined, null, 3, "x"]) {
      const c = sanitizeServicesConfig(input);
      for (const id of SERVICE_IDS) expect(c[id]).toEqual(DEFAULT_SERVICE_CONFIG);
    }
  });

  it("keeps valid fields, drops unknown services and bad types", () => {
    const c = sanitizeServicesConfig({
      radarr: { enabled: true, localUrl: "http://h:7878", remoteUrl: 5, useRemote: "yes" },
      bogus: { enabled: true },
    });
    expect(c.radarr).toEqual({ enabled: true, localUrl: "http://h:7878", remoteUrl: "", useRemote: false });
    expect("bogus" in c).toBe(false);
    expect(c.sonarr).toEqual(DEFAULT_SERVICE_CONFIG);
  });
});
