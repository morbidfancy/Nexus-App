import { SERVICE_CATALOG, type ServiceId } from "@/lib/service-catalog";
import type { HealthResult, ServiceConfig, ServiceSecrets } from "@/lib/types";
import { joinUrl, normalizeServiceUrl, validateServiceUrl } from "@/lib/url-validation";

export const DEFAULT_TIMEOUT_MS = 10_000;

export function activeUrl(config: ServiceConfig): string {
  const raw = config.useRemote ? config.remoteUrl : config.localUrl;
  return normalizeServiceUrl(raw || config.localUrl || config.remoteUrl);
}

export interface BuiltRequest {
  url: string;
  headers: Record<string, string>;
}

/** Build the authenticated request for `path` on a service. Pure — no I/O. */
export function buildRequest(
  id: ServiceId,
  config: ServiceConfig,
  secrets: ServiceSecrets,
  path: string,
): BuiltRequest {
  const entry = SERVICE_CATALOG[id];
  let url = joinUrl(activeUrl(config), path);
  const headers: Record<string, string> = { Accept: "application/json" };

  if (entry.authShape === "apiKey" && secrets.apiKey) {
    if (entry.apiKeyHeader) headers[entry.apiKeyHeader] = secrets.apiKey;
    if (entry.apiKeyQueryParam) {
      const sep = url.includes("?") ? "&" : "?";
      url += `${sep}${entry.apiKeyQueryParam}=${encodeURIComponent(secrets.apiKey)}`;
    }
  }
  return { url, headers };
}

export async function fetchWithTimeout(
  url: string,
  init: RequestInit = {},
  timeoutMs = DEFAULT_TIMEOUT_MS,
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

function extractVersion(body: unknown): string | undefined {
  if (typeof body === "string") return body.trim() || undefined;
  if (body && typeof body === "object" && "version" in body) {
    const v = (body as { version: unknown }).version;
    return typeof v === "string" ? v : undefined;
  }
  return undefined;
}

/** qBittorrent uses a cookie session, so log in before probing. */
async function qbittorrentLogin(base: string, secrets: ServiceSecrets, timeoutMs: number) {
  if (!secrets.username) return;
  const body = `username=${encodeURIComponent(secrets.username)}&password=${encodeURIComponent(
    secrets.password ?? "",
  )}`;
  const res = await fetchWithTimeout(
    joinUrl(base, "/api/v2/auth/login"),
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Referer: base },
      body,
      credentials: "include",
    },
    timeoutMs,
  );
  const text = (await res.text()).trim();
  if (!res.ok || text === "Fails.") throw new Error("Login failed: check username and password");
}

/** Probe a service's health endpoint. Never throws. */
export async function probeService(
  id: ServiceId,
  config: ServiceConfig,
  secrets: ServiceSecrets,
  timeoutMs = DEFAULT_TIMEOUT_MS,
): Promise<HealthResult> {
  const base = activeUrl(config);
  if (!base) return { status: "unconfigured" };
  const check = validateServiceUrl(base, config.useRemote ? "remote" : "local");
  if (check.kind === "invalid") return { status: "offline", error: check.message };

  const started = Date.now();
  try {
    if (id === "qbittorrent") await qbittorrentLogin(base, secrets, timeoutMs);
    const req = buildRequest(id, config, secrets, SERVICE_CATALOG[id].healthPath);
    const res = await fetchWithTimeout(req.url, { headers: req.headers }, timeoutMs);
    if (res.status === 401 || res.status === 403) {
      return { status: "offline", error: `Unauthorized (HTTP ${res.status}) — check credentials` };
    }
    if (!res.ok) return { status: "offline", error: `HTTP ${res.status}` };
    const text = await res.text();
    let body: unknown = text;
    try {
      body = JSON.parse(text);
    } catch {
      // plain-text responses (qBittorrent version) are fine
    }
    return { status: "online", latencyMs: Date.now() - started, version: extractVersion(body) };
  } catch (e) {
    const err = e as Error;
    const message = err.name === "AbortError" ? "Timed out" : err.message || "Network error";
    return { status: "offline", error: message };
  }
}
