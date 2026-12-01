# Nexus Pulse — Integration Targets

The services Nexus Pulse is designed to integrate with, and how we expect to talk
to each one.

> **This is a catalog of supported targets, not anyone's deployment.** As in
> Dashboarr, the public repository holds no real domains, hostnames or service
> inventories. Each operator's deployment (which services run, on which hosts and
> URLs) lives in a private profile that is imported into the app.
>
> **API details below are unverified.** Each must be confirmed against a running
> instance before its integration is marked verified. Listing a service here is
> never an instruction to install it.

## Columns

- **Candidate check:** the endpoint we expect to use for a status check.
- **Auth:** the authentication we expect for that check.
- **Support level:** `api` = status/version check · `reachability` =
  only checks that the address answers · `link` = launch button only.
- **Adapter (M5):** read-only API report shown on the service screen. Every
  adapter follows the service's public documentation and is **not yet verified
  against the Nexus deployment**.

| Adapter | Reports | Credentials |
|---|---|---|
| Sonarr, Radarr (`/api/v3`), Lidarr (`/api/v1`) | Version, health issues, queue size | API key (`X-Api-Key`) |
| Prowlarr (`/api/v1`) | Version, health issues, configured and disabled indexers | API key |
| Seerr | Version, update or restart needed; request counts with a key | Optional API key |
| Jellyfin | Server name, version, setup state | None |
| Authentik | Live and ready | None |
| Infisical | Status | None |
| Autobrr | Live and ready | None |
| Traefik | Version; HTTP routers, services and middlewares with warnings and errors | Optional basic auth; the API must be reachable on a private endpoint |
| Beszel | Monitored systems, how many are up, which are down | Beszel user email and password (sign-in is the only allowlisted POST) |

Dockhand, Arcane, Komodo, QUI, Navidrome and the remaining services stay
reachability-only until their APIs are verified.

Default URLs are produced by the URL resolver as
`https://{service-slug}.{base-domain}` (for example `https://qui.example.com`).
A generated URL never implies a Traefik route or DNS record exists.

## Container and deployment management

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Docker Engine / Compose | none (no direct socket access) | n/a | via monitoring agent (M4/M5) |
| Dockhand (preferred Docker manager) | unknown | unknown | reachability |
| Arcane | unknown | unknown | reachability |
| Komodo | unknown (has an API) | API key + secret | reachability |

## Media

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Jellyfin | `/System/Info/Public` | none | api |
| Sonarr | `/api/v3/system/status` | `X-Api-Key` header | api |
| Radarr | `/api/v3/system/status` | `X-Api-Key` header | api |
| Lidarr | `/api/v1/system/status` | `X-Api-Key` header | api |
| Prowlarr | `/api/v1/system/status` | `X-Api-Key` header | api |
| Autobrr | `/api/healthz/liveness` | none (API key for data) | api |
| Seerr | `/api/v1/status` | none (API key for data) | api |
| Navidrome | Subsonic `/rest/ping.view` | Subsonic token + salt | reachability first |
| QUI | unknown | unknown | reachability |

## Infrastructure and identity

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Traefik | `/api/version` (only if the API is enabled) | usually behind auth | reachability |
| Technitium DNS | unknown | API token | reachability |
| Authentik | `/-/health/live/` | none | api |
| Infisical | `/api/status` | none | api |

## Connectivity

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Tailscale | control-plane API (cloud) | API key | link |
| WireGuard | no HTTP API | n/a | link |
| Pangolin | unknown | unknown | reachability |
| Twingate | cloud service | n/a | link |

## Monitoring

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Beszel | `/api/health` | none (user login for metrics) | api; optional integration ([D5](DECISIONS.md#d5--monitoring-data-source)) |
| Uptime Kuma | unknown | unknown | reachability |
| Network speed testing / latency | not chosen yet | n/a | n/a |

## Files, personal and other

| Service | Candidate check | Auth | Support level |
|---|---|---|---|
| Immich | `/api/server/ping` | none | api |
| Nextcloud | `/status.php` | none | api |
| Syncthing | `/rest/noauth/health` | none | api |
| Forgejo | `/api/v1/version` | none (unless sign-in is required) | api |
| Homarr | unknown | unknown | reachability |

## Orchestration

| Platform | Status |
|---|---|
| Docker Compose | Supported target |
| K3s | Future |

## Not included by default

Plex and Portainer are not in the default catalog; Dockhand is the preferred
Docker management application. The catalog is extensible, so other services can
be added without code changes to every screen.

## Prototype leftovers

qBittorrent, SABnzbd and Glances are in the Expo prototype
(`lib/service-catalog.ts`) but are not integration targets. They will not be
ported (see [DECISIONS.md D7](DECISIONS.md#d7--scaffold-leftovers)).
