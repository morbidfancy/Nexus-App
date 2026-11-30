# Nexus Pulse

The centralized Android control center for **Nexus**, a self-hosted homelab
ecosystem: monitoring, service catalog and launching, connectivity, container
status and diagnostics.

> **Status: audit complete, implementation paused pending approval.**
>
> - The target platform is **Flutter / Android**. The code currently in this
>   repository is an **Expo / React Native prototype** written before that was
>   decided. See [DECISIONS.md D0](docs/DECISIONS.md#d0--platform-flutter-vs-the-existing-expo-scaffold).
> - Most of [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md) is **planned, not built**.
>   See [Implemented vs planned](#implemented-vs-planned) and
>   [docs/ROADMAP.md](docs/ROADMAP.md).

## Documentation

| Document | Contents |
|---|---|
| [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md) | Master requirements: vision, core features, monitoring, URL resolver, connectivity, security, phases, handoff rules |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Audit: status, architecture, gaps, dependencies, security, milestones, first milestone |
| [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md) | Integration targets with candidate APIs and support levels, all **unverified** |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Architecture decisions, open questions and requirement conflicts |

## Implemented vs planned

Implemented items exist only in the Expo prototype.

| Area | Status |
|---|---|
| App shell: Dashboard and Services tabs, per-service config screen | ✅ Prototype (Expo) |
| Health/version check (Sonarr, Radarr, Prowlarr, plus scaffold-only qBittorrent, SABnzbd, Glances) | ✅ Prototype, not verified against Nexus |
| URL validation, credentials in secure storage, config sanitized on load | ✅ Prototype |
| Flutter project, lint and CI | 🗓 M0 |
| Instance/endpoint data model, persistent settings, Traefik URL resolver, profile import | 🗓 M1 |
| Universal catalog: search, favorites, import/export, dynamic integrations | 🗓 M2 |
| Configurable dashboard widgets, Command Center search | 🗓 M3 |
| Monitoring agent, host metrics, offline cache | 🗓 M4 |
| Dockhand, Authentik, Infisical, Traefik, Beszel, ARR, QUI, containers | 🗓 M5 |
| Connectivity manager, multi-host pairing, profiles | 🗓 M6 |
| Alerts, diagnostics, timeline, backups, history charts | 🗓 M7 |
| Home-screen widgets and advanced features | 🗓 M8 |

Like Dashboarr, this repository is **generic**: it contains no real domains,
hostnames or deployment inventory. Each operator's setup lives in a private
profile imported into the app.

Nexus Pulse is **read-only by design**: it must never change production
infrastructure without explicit authorization.

## Prototype code layout (Expo)

| Path | Purpose |
|---|---|
| `app/(tabs)/index.tsx` | Dashboard: a health card for each enabled service, pull-to-refresh |
| `app/(tabs)/services.tsx` | Enable or disable services, grouped by category |
| `app/service/[id].tsx` | Local/remote URLs, credentials, Test connection, Save |
| `lib/service-catalog.ts` | Service definitions: port, auth shape, health endpoint |
| `lib/http-client.ts` | Request building, auth, timeouts, health probe (never throws) |
| `lib/url-validation.ts` | Allow only http/https; warn on plain-http remote URLs |
| `store/config-store.ts` | Persisted config (zustand + AsyncStorage), sanitized on load |
| `store/secure-secrets.ts` | API keys and passwords in SecureStore |

## Running the prototype

```bash
npm install
npm start
```

## Validation

```bash
npm run validate   # tsc --noEmit + jest + iOS/Android bundle export
npm run doctor     # expo-doctor dependency/config checks
```
