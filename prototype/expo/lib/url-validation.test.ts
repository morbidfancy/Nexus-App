import { joinUrl, normalizeServiceUrl, validateServiceUrl } from "@/lib/url-validation";

describe("validateServiceUrl", () => {
  it("allows empty", () => expect(validateServiceUrl("  ", "local")).toEqual({ kind: "ok" }));
  it("accepts http on local", () =>
    expect(validateServiceUrl("http://192.168.1.10:7878", "local").kind).toBe("ok"));
  it("warns on http remote", () =>
    expect(validateServiceUrl("http://radarr.example.com", "remote").kind).toBe("warn"));
  it("accepts https remote", () =>
    expect(validateServiceUrl("https://radarr.example.com", "remote").kind).toBe("ok"));
  it.each(["javascript:alert(1)", "file:///etc/passwd", "ftp://host"])("rejects %s", (url) =>
    expect(validateServiceUrl(url, "local").kind).toBe("invalid"),
  );
  it("rejects garbage", () => expect(validateServiceUrl("not a url", "local").kind).toBe("invalid"));
});

describe("normalizeServiceUrl", () => {
  it("adds http://", () => expect(normalizeServiceUrl("10.0.0.2:8080")).toBe("http://10.0.0.2:8080"));
  it("keeps https and trims slashes", () =>
    expect(normalizeServiceUrl(" https://x.io/radarr/ ")).toBe("https://x.io/radarr"));
  it("keeps empty", () => expect(normalizeServiceUrl("")).toBe(""));
});

describe("joinUrl", () => {
  it("joins without double slash", () => expect(joinUrl("http://h/", "/api")).toBe("http://h/api"));
  it("preserves base path", () =>
    expect(joinUrl("https://h/sonarr", "api/v3")).toBe("https://h/sonarr/api/v3"));
});
