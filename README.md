# Nexus Pulse

The centralized Android control center for **Nexus**, a self-hosted homelab
ecosystem: monitoring, service catalog and launching, connectivity, container
status and diagnostics. Built with **Flutter** for Android.

> **Status: milestones M0–M6 complete, M7 in progress** (Flutter project, read-only network
> core, service model, central URL resolver, profile import, catalog features,
> configurable dashboard, Command Center, host monitoring agent, container
> monitoring, read-only integrations, connectivity profiles, QR pairing,
> diagnostics, alerts through ntfy, history charts, discovery, app lock). The agent is not deployed on Nexus, and
> no integration has been verified against the live deployment. Most of
> [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md) is still **planned, not built**:
> see [Implemented vs planned](#implemented-vs-planned) and
> [docs/ROADMAP.md](docs/ROADMAP.md).

Like [Dashboarr](https://github.com/RenzoBeux/dashboarr), this repository is
**generic**: it contains no real domains, hostnames or deployment inventory.
Each operator's setup lives in a private profile imported into the app.

Nexus Pulse is **read-only by design**. Its HTTP client refuses everything but
GET and HEAD, except a short allowlist of calls to its own monitoring agent
(pairing, revoking its own token, alert rules and a test notification), and
it never changes infrastructure.

## Documentation

| Document | Contents |
|---|---|
| [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md) | Master requirements: vision, core features, monitoring, URL resolver, connectivity, security, phases, handoff rules |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Code layout, URL resolution and states, persistence, profile format |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Audit, milestone plan and status |
| [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md) | Integration targets with candidate APIs and support levels, all **unverified** |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Architecture decisions, open questions and requirement conflicts |
| [agent/README.md](agent/README.md) | Monitoring agent: metrics, API, configuration, security model |
| [docs/VPN-APPS.md](docs/VPN-APPS.md) | Using Nexus Pulse with unbraid, Proton VPN and Tailscale |

## Implemented vs planned

| Area | Status |
|---|---|
| Flutter Android project, strict lints, CI (format, analyze, test, debug APK) | ✅ M0 |
| Read-only HTTP client, secret redaction, health probe with Authentik sign-in detection | ✅ M0 |
| Service catalog of 27 integration targets with support levels; dynamic registration | ✅ M1 |
| Instances with URL override, custom domain, subdomain, path, direct IP:port, private endpoints | ✅ M1 |
| Central URL resolver with precedence and URL states (generated, configured, verified, reachable, unavailable) | ✅ M1 |
| Persistent, versioned settings with migration that preserves saved URLs | ✅ M1 |
| Profile import (base domain, protocol, path, subdomain overrides) | ✅ M1 |
| Open in external browser; manual unauthenticated checks | ✅ M1 |
| Catalog search and filters (category, support level, added); favorites; recently opened; custom categories | ✅ M2 |
| Config export/import without secrets; duplicate detection on add, edit and import; Check all | ✅ M2 |
| Service discovery from Traefik router labels reported by the agent; add with one tap | ✅ (agent 0.3.0) |
| Configurable dashboard: show/hide, reorder, compact/wide, multiple layouts, refresh interval | ✅ M3 |
| Loading, live, stale, disconnected and unavailable states; monitoring widgets marked unavailable until their data exists | ✅ M3 |
| Command Center: search and navigation (no operational commands) | ✅ M3 |
| Read-only Linux monitoring agent (`agent/`) with token auth and private bind | ✅ M4 (not deployed) |
| Host CPU, RAM, swap, storage, network, uptime, load, OS; host details screen; offline cache | ✅ M4 |
| Container monitoring through a restricted Docker API proxy: counts, health, CPU, memory; read-only list | ✅ M5 (not deployed) |
| Read-only integration adapters: arr apps, Seerr, Jellyfin, Authentik, Infisical, Autobrr, Traefik, Beszel | ✅ M5 (unverified against Nexus) |
| Dockhand, QUI and other API integrations | 🗓 After their APIs are verified |
| Profiles (Home, Remote, custom): connectivity order, hidden services, layout, notification preference | ✅ M6 |
| Controlled fallback between allowed addresses, latency, connectivity status screen | ✅ M6 |
| QR pairing with single-use expiring codes, per-device scoped tokens, host identity pinning, revocation; multiple hosts on the dashboard | ✅ M6 (agent not deployed) |
| Works next to VPN apps (unbraid, Proton VPN, Tailscale inside unbraid): VPN detection, "Traefik over Tailscale" | ✅ M7 part 1, see [docs/VPN-APPS.md](docs/VPN-APPS.md) |
| Diagnostics: DNS, connection and HTTP per address with likely causes and suggested fixes; copyable report | ✅ M7 part 1 |
| Activity timeline: outages, recoveries, container problems, profile and pairing changes | ✅ M7 part 1 |
| Alerts evaluated by the agent (disk, memory, swap, stopped or unhealthy containers) and delivered through ntfy, with deduplication and burst limits; rules editable from the app | ✅ (agent 0.3.0) |
| Gotify, Telegram and email notifications | 🗓 Not scheduled |
| History charts: CPU, memory, disk, network over 1 h, 6 h, 24 h | ✅ (agent 0.3.0) |
| Automatic Home/Remote profile from Traefik's LAN address (no location permission) | ✅ |
| Backup monitoring | 🗓 M7 |
| Home-screen widgets and advanced features | 🗓 M8 |
| App lock with biometrics or the screen lock | ✅ |
| Release APKs signed with one stable key (updates install over earlier builds) | ✅ once the signing secrets are set |
| Credentials UI, Authentik SSO for the app | 🗓 not yet scheduled |

Nothing has been verified against a live Nexus deployment.

## Development

Requires Flutter 3.50.1 (Dart 3.14).

```bash
flutter pub get
```

```bash
flutter run
```

## Validation

The same checks run in GitHub Actions (`.github/workflows/flutter.yml`).

```bash
dart format --output=none --set-exit-if-changed lib test
```

```bash
flutter analyze
```

```bash
flutter test
```

```bash
flutter build apk --debug
```

## Repository layout

| Path | Contents |
|---|---|
| `lib/`, `test/`, `android/` | Flutter app |
| `agent/` | Monitoring agent (Dart, compiled to one binary) |
| `packages/pulse_metrics/` | Metrics format shared by app and agent |
| `prototype/expo/` | Earlier Expo prototype, reference only |

## Prototype

`prototype/expo/` holds the earlier Expo / React Native prototype. It is kept
for reference only and is not built or maintained.
