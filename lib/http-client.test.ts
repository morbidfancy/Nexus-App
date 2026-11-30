import { activeUrl, buildRequest, probeService } from "@/lib/http-client";
import type { ServiceConfig } from "@/lib/types";

const cfg = (p: Partial<ServiceConfig> = {}): ServiceConfig => ({
  enabled: true,
  localUrl: "192.168.1.5:7878",
  remoteUrl: "https://media.example.com/radarr",
  useRemote: false,
  ...p,
});

const res = (status: number, body: string) =>
  ({ ok: status >= 200 && status < 300, status, text: async () => body }) as Response;

afterEach(() => jest.restoreAllMocks());

describe("activeUrl", () => {
  it("picks local by default and normalizes", () => expect(activeUrl(cfg())).toBe("http://192.168.1.5:7878"));
  it("picks remote when toggled", () =>
    expect(activeUrl(cfg({ useRemote: true }))).toBe("https://media.example.com/radarr"));
  it("falls back to whichever URL is set", () =>
    expect(activeUrl(cfg({ useRemote: true, remoteUrl: "" }))).toBe("http://192.168.1.5:7878"));
});

describe("buildRequest", () => {
  it("sends arr API keys as a header", () => {
    const r = buildRequest("radarr", cfg(), { apiKey: "k" }, "/api/v3/system/status");
    expect(r.url).toBe("http://192.168.1.5:7878/api/v3/system/status");
    expect(r.headers["X-Api-Key"]).toBe("k");
  });
  it("sends SABnzbd API keys as a query param", () => {
    const r = buildRequest("sabnzbd", cfg(), { apiKey: "a b" }, "/api?mode=version");
    expect(r.url).toBe("http://192.168.1.5:7878/api?mode=version&apikey=a%20b");
  });
});

describe("probeService", () => {
  it("reports unconfigured without a URL", async () => {
    const r = await probeService("radarr", cfg({ localUrl: "", remoteUrl: "" }), {});
    expect(r).toEqual({ status: "unconfigured" });
  });

  it("reports online with version", async () => {
    jest.spyOn(global, "fetch").mockResolvedValue(res(200, JSON.stringify({ version: "5.2.0" })));
    const r = await probeService("radarr", cfg(), { apiKey: "k" });
    expect(r).toMatchObject({ status: "online", version: "5.2.0" });
  });

  it("explains 401", async () => {
    jest.spyOn(global, "fetch").mockResolvedValue(res(401, ""));
    const r = await probeService("radarr", cfg(), { apiKey: "bad" });
    expect(r.status).toBe("offline");
    expect(r.status === "offline" && r.error).toMatch(/Unauthorized/);
  });

  it("never throws on network errors", async () => {
    jest.spyOn(global, "fetch").mockRejectedValue(new TypeError("Network request failed"));
    expect(await probeService("radarr", cfg(), {})).toEqual({
      status: "offline",
      error: "Network request failed",
    });
  });

  it("logs in to qBittorrent before probing", async () => {
    const fetchMock = jest
      .spyOn(global, "fetch")
      .mockResolvedValueOnce(res(200, "Ok."))
      .mockResolvedValueOnce(res(200, "v4.6.2"));
    const r = await probeService("qbittorrent", cfg(), { username: "u", password: "p" });
    expect(fetchMock.mock.calls[0][0]).toBe("http://192.168.1.5:7878/api/v2/auth/login");
    expect(r).toMatchObject({ status: "online", version: "v4.6.2" });
  });

  it("surfaces qBittorrent login failure", async () => {
    jest.spyOn(global, "fetch").mockResolvedValue(res(200, "Fails."));
    const r = await probeService("qbittorrent", cfg(), { username: "u", password: "x" });
    expect(r).toEqual({ status: "offline", error: "Login failed: check username and password" });
  });
});
