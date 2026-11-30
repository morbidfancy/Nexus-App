import type { ServiceId } from "@/lib/service-catalog";

export interface ServiceConfig {
  enabled: boolean;
  localUrl: string;
  remoteUrl: string;
  /** Which URL to use. Nexus does not auto-detect networks yet. */
  useRemote: boolean;
}

export interface ServiceSecrets {
  apiKey?: string;
  username?: string;
  password?: string;
}

export type ServicesConfig = Record<ServiceId, ServiceConfig>;

export type HealthResult =
  | { status: "online"; latencyMs: number; version?: string }
  | { status: "offline"; error: string }
  | { status: "unconfigured" };
