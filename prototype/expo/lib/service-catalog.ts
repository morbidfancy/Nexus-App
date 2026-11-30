/**
 * Single source of truth for every service Nexus can talk to.
 * Pure data + selectors: no React, no storage, so it is trivially testable.
 */
export const SERVICE_IDS = [
  "radarr",
  "sonarr",
  "prowlarr",
  "qbittorrent",
  "sabnzbd",
  "glances",
] as const;

export type ServiceId = (typeof SERVICE_IDS)[number];

export type ServiceCategory = "automation" | "indexers" | "downloads" | "monitoring";

export type AuthShape = "apiKey" | "userPass" | "none";

export interface ServiceCatalogEntry {
  name: string;
  category: ServiceCategory;
  tagline: string;
  defaultPort: number;
  authShape: AuthShape;
  /** Path probed by the "Test connection" button and the dashboard health dot. */
  healthPath: string;
  /** How the API key travels: header name, or query param name. */
  apiKeyHeader?: string;
  apiKeyQueryParam?: string;
}

export const SERVICE_CATALOG: Record<ServiceId, ServiceCatalogEntry> = {
  radarr: {
    name: "Radarr",
    category: "automation",
    tagline: "Movie automation",
    defaultPort: 7878,
    authShape: "apiKey",
    healthPath: "/api/v3/system/status",
    apiKeyHeader: "X-Api-Key",
  },
  sonarr: {
    name: "Sonarr",
    category: "automation",
    tagline: "TV automation",
    defaultPort: 8989,
    authShape: "apiKey",
    healthPath: "/api/v3/system/status",
    apiKeyHeader: "X-Api-Key",
  },
  prowlarr: {
    name: "Prowlarr",
    category: "indexers",
    tagline: "Indexer manager",
    defaultPort: 9696,
    authShape: "apiKey",
    healthPath: "/api/v1/system/status",
    apiKeyHeader: "X-Api-Key",
  },
  qbittorrent: {
    name: "qBittorrent",
    category: "downloads",
    tagline: "Torrent client",
    defaultPort: 8080,
    authShape: "userPass",
    healthPath: "/api/v2/app/version",
  },
  sabnzbd: {
    name: "SABnzbd",
    category: "downloads",
    tagline: "Usenet client",
    defaultPort: 8080,
    authShape: "apiKey",
    healthPath: "/api?mode=version&output=json",
    apiKeyQueryParam: "apikey",
  },
  glances: {
    name: "Glances",
    category: "monitoring",
    tagline: "Server monitoring",
    defaultPort: 61208,
    authShape: "none",
    healthPath: "/api/4/status",
  },
};

export const CATEGORY_LABELS: Record<ServiceCategory, string> = {
  automation: "Automation",
  indexers: "Indexers",
  downloads: "Downloads",
  monitoring: "Monitoring",
};

export function isServiceId(value: unknown): value is ServiceId {
  return typeof value === "string" && (SERVICE_IDS as readonly string[]).includes(value);
}

export function servicesByCategory(): [ServiceCategory, ServiceId[]][] {
  const groups = new Map<ServiceCategory, ServiceId[]>();
  for (const id of SERVICE_IDS) {
    const cat = SERVICE_CATALOG[id].category;
    groups.set(cat, [...(groups.get(cat) ?? []), id]);
  }
  return [...groups.entries()];
}
