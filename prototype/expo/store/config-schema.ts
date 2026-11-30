import { SERVICE_IDS, isServiceId } from "@/lib/service-catalog";
import type { ServiceConfig, ServicesConfig } from "@/lib/types";

export const CONFIG_VERSION = 1;

export const DEFAULT_SERVICE_CONFIG: ServiceConfig = {
  enabled: false,
  localUrl: "",
  remoteUrl: "",
  useRemote: false,
};

export function defaultServicesConfig(): ServicesConfig {
  return Object.fromEntries(
    SERVICE_IDS.map((id) => [id, { ...DEFAULT_SERVICE_CONFIG }]),
  ) as ServicesConfig;
}

/**
 * Coerce untrusted persisted/imported data into a valid ServicesConfig.
 * Unknown services and wrongly-typed fields are dropped; missing ones get defaults,
 * so a newer catalog never crashes on an older saved config.
 */
export function sanitizeServicesConfig(input: unknown): ServicesConfig {
  const result = defaultServicesConfig();
  if (!input || typeof input !== "object") return result;
  for (const [id, raw] of Object.entries(input as Record<string, unknown>)) {
    if (!isServiceId(id) || !raw || typeof raw !== "object") continue;
    const r = raw as Record<string, unknown>;
    result[id] = {
      enabled: typeof r.enabled === "boolean" ? r.enabled : false,
      localUrl: typeof r.localUrl === "string" ? r.localUrl : "",
      remoteUrl: typeof r.remoteUrl === "string" ? r.remoteUrl : "",
      useRemote: typeof r.useRemote === "boolean" ? r.useRemote : false,
    };
  }
  return result;
}
