# Nexus Pulse — Architecture

Describes what is **implemented** (milestones M0–M6 and M7 part 1). Planned work is in
[ROADMAP.md](ROADMAP.md).

## Layers

| Path | Layer | Rule |
|---|---|---|
| `lib/core/` | Network and health primitives | No Flutter UI imports |
| `lib/domain/` | Pure models and logic: slugs, integrations, instances, URL resolver | No I/O, no Flutter |
| `lib/data/` | Persistence, migration, profile import, secure secrets | Only place that reads or writes storage |
| `lib/state/` | Riverpod providers and controllers | Glue between data, domain and UI |
| `lib/features/` | Screens: dashboard, catalog, instance, settings | Never build URLs or send requests directly |
| `lib/ui/` | Shared widgets and dialogs | |

## Read-only network core

- `ReadOnlyClient` wraps the only HTTP client the app uses. It throws
  `ReadOnlyViolation` for anything except GET and HEAD, unless a request matches
  an explicit `AllowedWrite` entry that must state its reason. There are no
  allowlisted writes yet.
- `probe()` never throws. It follows redirects manually (at most 5) so that a
  redirect to an Authentik flow (`/outpost.goauthentik.io/`,
  `/application/o/authorize`, `/if/flow/`) or an Authentik login page is
  reported as **needs sign-in**, not as offline.
- `redactUri()` and `redactHeaders()` mask credentials before anything is shown
  or logged.
- Checks are sent **without credentials**, so a generated URL that points
  somewhere unexpected never receives secrets.

## Integration registry

`IntegrationRegistry` holds `IntegrationDefinition`s (slug, name, category,
description, icon, support level, auth method, health check). Built-ins are in
`lib/domain/builtin_integrations.dart`. Screens read the registry, so adding an
integration needs no screen changes. Support levels:

| Level | Meaning |
|---|---|
| `api` | Known status endpoint; a matching response marks the URL **verified** |
| `reachability` | Placeholder; the best possible state is **reachable** |
| `link` | Launch only; no checks (for example WireGuard, Twingate) |

## Instances

A `ServiceInstance` is one configured service on one host. Several instances can
share an integration (`radarr`, `radarr-2`). Fields map to the URL precedence:

| # | Field | Used for |
|---|---|---|
| 1 | `urlOverride` | Complete URL for the Traefik route; wins over everything |
| 2 | `customDomain` (+ optional `subdomain`) | `https://{subdomain}.{customDomain}` or `https://{customDomain}` |
| — | `subdomain` | Replaces the slug with the base domain |
| 3 | `slug` | Generated `https://{slug}.{baseDomain}` |
| 4 | `path` | Appended to the resolved address (not to an override) |
| 5 | `direct` | Explicit IP/host and port; used only when selected |
| 6 | `privateEndpoints` | LAN, Tailscale, WireGuard, Pangolin, Twingate, custom HTTPS; used only when selected |

## URL resolver

`UrlResolver` (`lib/domain/url_resolver.dart`) is the only code that builds
service URLs. It is pure: no network calls, no routes, no DNS records.

- `resolve(instance, settings, connectivity)` returns a `ResolvedUrl` (with its
  `UrlSource`) or `NotResolvable` with a reason.
- Traefik route order: service override → custom domain → instance subdomain →
  profile subdomain → generated slug. Then the path.
- `DirectConnection` and `PrivateConnection(kind)` never fall back to the
  Traefik route. A missing private endpoint returns `NotResolvable`.
- `candidates(instance, settings, preference)` returns only the connectivities
  listed, in order. Nothing unlisted, such as a public route, is ever added.

### URL states

| State | Meaning |
|---|---|
| Generated | Built from the slug and base domain; never checked |
| Configured | Set by the user or a profile; never checked |
| Verified | The integration's status endpoint answered as expected |
| Reachable | Something answered (including an SSO login or HTTP 401) but was not confirmed to be the service |
| Unavailable | Nothing usable answered (connection error, TLS failure, timeout, HTTP 5xx) |

Check results are stored per exact URL. Editing a URL resets its state, so a
changed URL is never shown as verified until it is checked again.

## Persistence and migration

- Settings are JSON in `SharedPreferencesAsync` under `nexus_pulse.config`, with
  `schemaVersion` (currently 1). Secrets go only to `flutter_secure_storage`
  (Android Keystore), keyed per instance.
- Invalid fields are dropped individually; they never fail the whole load.
- Unreadable JSON is copied to `nexus_pulse.config.unreadable.<timestamp>`
  before defaults are used.
- A config written by a newer app version is refused and left untouched.
- **Saved URLs are never overwritten.** Migration from the pre-versioned
  prototype format turns a saved remote URL into the URL override (highest
  precedence) and a saved local URL into a LAN endpoint. Generated URLs only
  apply where nothing was configured.

## Profile format

A profile carries one deployment's URL defaults and is imported in Settings. It
changes global settings only; values set on individual instances always win.

```json
{
  "format": "nexus-pulse-profile",
  "version": 1,
  "url": {
    "baseDomain": "example.com",
    "protocol": "https",
    "defaultPath": "/",
    "subdomainOverrides": { "immich": "photos", "authentik": "auth" }
  }
}
```

Every field in `url` is optional. Invalid values reject the whole import, and
nothing is changed.

## Catalog features (M2)

Pure logic lives in `lib/domain/catalog.dart`.

- **Filters:** `CatalogFilter` matches on name, slug or description, plus
  category, support level and "added only".
- **Favorites** appear first on the dashboard. **Recently opened** (last 5)
  comes from `lastOpenedAt`, set when a service is opened in the browser.
- **Custom categories:** an instance's `category` overrides its integration's
  category; the dashboard groups by the effective category.
- **Duplicate detection** (`findDuplicates`) flags another instance when:
  - it has the same integration and resolves to the same Traefik route, or
  - it shares any explicitly configured URL (override, direct address or
    private endpoint), compared case- and trailing-slash-insensitively.
  Unconfigured instances of different services are never flagged. Duplicates
  are shown on the instance screen, confirmed when adding a second instance of
  an integration, and skipped on import.
- **Check all** runs unauthenticated checks of every checkable Traefik route,
  three at a time. There is no background polling yet (refresh intervals are M3).

## Export and import (M2)

`lib/data/config_transfer.dart`. Exports never contain secrets, which live only
in secure storage.

```json
{
  "format": "nexus-pulse-config",
  "version": 1,
  "exportedAt": "2026-11-30T12:00:00.000Z",
  "config": { "schemaVersion": 1, "url": { }, "instances": [ ] }
}
```

Import **merges** and never overwrites:

- Duplicate instances are skipped and listed.
- An imported id that is already taken gets a new id (`radarr-2`).
- Global settings are filled only where unset, and imported subdomain overrides
  never replace existing ones.
- Invalid documents, or ones from a newer app version, are rejected with no
  changes.

## Dashboard (M3)

`lib/domain/dashboard.dart` (model) and `lib/features/dashboard/` (screens).

- A `DashboardLayout` holds every `WidgetKind` once, in order, each with
  `visible` and `size` (compact or wide), plus a refresh interval (manual,
  30 s, 1, 5 or 15 min). `DashboardPrefs` holds several named layouts and the
  active one, persisted in the config under `dashboard`. Older saves get the
  default layout; unknown or duplicate widget kinds are dropped and missing
  ones are appended hidden.
- Compact widgets are laid out two per row; wide widgets take a full row.
- Each widget kind declares its `DataSource`. Sources that do not exist yet
  (alerts, M7) render **"Unavailable · arrives in …"** and never show a number.
- **Freshness** (`lib/domain/freshness.dart`): check results carry a timestamp.
  The infrastructure-health widget shows *Not checked yet*, *Live*, *Stale*
  (older than twice the refresh interval, or 10 minutes when manual) or
  *Disconnected* (every check failed, which usually means the phone has no
  route to Nexus). The headline never claims more than was checked.
- Auto-refresh runs `Check all` on a timer only while the dashboard is shown
  and the app is in the foreground. Pull-to-refresh runs it on demand.

## Command Center (M3)

`lib/domain/command_center.dart` (pure search) and
`lib/features/command/command_center_screen.dart`.

- Matches services by name, slug or integration, plus topic words:
  unhealthy/down, storage/CPU/memory, containers, network/VPN, alerts,
  settings/profile/backup.
- Results only **search and navigate**: open a service in the browser, show a
  service, add one from the catalog, go to a screen, or show information.
  There are no operational commands.
- Topics without data yet (host metrics, containers, alerts) return an
  explanation, never an estimate. "Unhealthy" lists only services whose last
  check was unavailable.
- Opened from the search button on each tab. Enter runs the top result; every
  result is a large touch target.

## Host monitoring (M4)

```
phone (Nexus Pulse) --Tailscale, GET + Bearer token--> agent on Nexus
                                                       reads /proc, /sys, df
```

- **Format:** `packages/pulse_metrics` defines `HostSnapshot`. Every metric is a
  `Metric<T>`: `Measured`, `Unsupported` or `NotAvailable`, each with a reason.
  Malformed values decode as `NotAvailable`, never as numbers. The snapshot has
  a schema version; newer versions are refused with "update the app".
- **Agent:** see [agent/README.md](../agent/README.md).
- **App configuration:** Settings → Monitoring adds a `MonitoredHost` (name,
  private network kind, agent URL). The token goes to secure storage only, and
  "Test" checks the connection before saving.
- **Client:** `fetchSnapshot` uses the read-only HTTP client, sends the token
  only to the configured address (redirects are not followed), and maps every
  failure to a typed error (unreachable, token rejected, starting, unexpected
  response, update the app).
- **State:** `HostMetrics` keeps the latest `HostState` per host. A failed
  refresh keeps the last snapshot and records the error.
- **Freshness:** *Live*; *Stale* (older than twice the refresh interval, loaded
  from the device cache, or the agent's own snapshot is older than three of its
  intervals); *Disconnected* (last attempt failed); *Not checked yet*.
- **Offline cache:** the last snapshot per host is saved on the device and
  shown (marked as cached and stale) on the next start until a live reading
  arrives.
- **Refresh:** host data is fetched when the dashboard opens and on resume,
  then with service checks at the layout's refresh interval, in the foreground
  only.
- **Dashboard and details:** host availability, CPU, RAM and swap, storage and
  network widgets show the first configured host; tapping opens
  `/host/:id` with all metrics, per-interface details and the metrics not
  collected yet. Multiple hosts on the dashboard arrive with M6.
- **Command Center:** "storage", "CPU", "memory" and similar queries return
  measured values from the latest reading, or say that no agent or reading
  exists.

## Container monitoring (M5)

- The agent optionally collects containers through a restricted Docker API
  proxy (`NEXUS_AGENT_DOCKER_API`), using only `GET /containers/json` and
  one-shot `GET /containers/{id}/stats`. CPU is computed from consecutive
  samples, as `docker stats` does; memory excludes page cache. Health comes
  from Docker's status text. Restart count is unsupported because it needs
  inspect.
- The snapshot carries `containers` as a `Metric<List<ContainerInfo>>`. Older
  agents without the field read as unsupported.
- The container-health widget shows running, total, unhealthy or restarting,
  and stopped. It opens `/host/:id/containers`, a read-only list with filters
  (all, unhealthy, stopped, running), problems first. There are no start, stop
  or restart actions.
- The Command Center answers "stopped containers", "unhealthy containers" and
  "containers" from the latest reading and links to the filtered list.

## Integrations (M5)

`lib/integrations/`:

- `adapter.dart`: `IntegrationAdapter` declares credentials, required
  credentials and any allowlisted login calls, and returns a `ReportOk` (status
  items with severity, optional version). `runAdapter` maps every failure to a
  typed `ReportError` (credentials needed or rejected, behind SSO, unreachable,
  unexpected response, not sent).
- `adapters.dart`: the adapters, looked up by integration slug. Services
  without an adapter stay reachability-only.
- `runner.dart`: chooses the address and enforces the credential rules in
  [DECISIONS.md D11](DECISIONS.md#d11--integration-credentials-and-endpoints).
  Each run uses a `ReadOnlyClient` with only that adapter's allowlist.
- The service screen has an Integration section: credential fields (stored
  values are never shown), Fetch status, and the report with the address used.
- The dashboard shows a one-line summary per service (OK, warnings, errors,
  or the error kind). "Check all" runs the unauthenticated checks first, then
  every adapter whose required credentials are stored.
- Removing a service deletes its stored credentials.

## Profiles and connectivity (M6)

- `lib/domain/profile.dart`: `NexusProfile` (name, connectivity order, hidden
  services, dashboard layout, notification preference) and `ProfilePrefs`,
  persisted under `profiles` in the config.
- `lib/domain/connectivity.dart`:
  - `profileCandidates` resolves an instance's addresses in profile order,
    using only the listed connectivities.
  - `chooseEndpoint` picks the first address whose last check answered, or the
    first address if none has been checked. It flags fallbacks and use of the
    public route while private endpoints exist.
  - `connectivityStats` gives reachability and median latency per network.
- **Check all** tries each service's candidates in order and stops at the
  first answer. **Integrations** use the profile's private networks in order,
  and the route only if the profile lists it. A **monitoring agent** on a
  network the profile excludes is not contacted.
- **Screens.** The profile switcher sits in the dashboard app bar. `/profiles`
  edits profiles. `/connectivity` shows per-network reachability and latency,
  each service's chosen address and each agent's state.
- **Visibility.** Hidden services are left off the dashboard only. They stay
  in the catalog and Command Center.

## Pairing and multiple hosts (M6)

- **Shared format.** `packages/pulse_metrics/lib/src/pairing.dart` defines
  `PairingLink`
  (`nexuspulse://pair?u=…&c=…&h=…&n=…&e=…`), `Scope` and `PairingResult`.
- **Agent registry.** `agent/lib/src/devices.dart` (`DeviceRegistry`) holds
  the host identity, devices and pending codes in `state.json`, written
  atomically and reloaded when the CLI changes it.
- **Agent CLI.** `agent/bin`: `serve`, `pair`, `devices`, `revoke`. `pair`
  prints the QR code with Unicode blocks; the printed code was confirmed to
  decode back to the link.
- **App pairing.** `lib/core/monitoring/pairing_client.dart` and
  `lib/features/settings/pairing.dart`: scan with the camera
  (`mobile_scanner`) or paste the link, confirm the fingerprint, then the app
  checks identity, redeems the code and stores the token in secure storage.
- **Pinning and removal.** `HostMetrics` refuses snapshots whose `hostId`
  differs from the pinned one. Removing a paired host calls self-revoke.
- **Multiple hosts.** Every host widget shows a section per host when several
  are configured.

## VPN apps, diagnostics and activity (M7 part 1)

- **`TraefikVia(kind)`** (`lib/domain/url_resolver.dart`) resolves the Traefik
  route with `connectTo` set to `UrlSettings.traefikAddresses[kind]`.
  - `ResolvedUrl.checkKey` adds `#via=…` so results for the same URL reached
    another way stay separate. The fragment is never sent.
  - `clientConnectingTo` (`lib/core/net/connect_override.dart`) opens the TCP
    connection to that address and does TLS with the URL host (SNI and
    verification). It ignores environment proxies.
  - Tests cover plain HTTP and real HTTPS with a certificate for a domain that
    never resolves, including that a wrong host name fails verification.
  - Service checks and integrations use it; default profiles include it, and
    saved default profiles are upgraded.
- **Diagnostics.**
  - `lib/core/diagnostics/trace.dart` gathers DNS, TCP and HTTP facts plus VPN
    interfaces.
  - `lib/domain/diagnosis.dart` turns them into a `Finding` (verdict, likely
    cause, suggestions). It is pure and tested per scenario: unbraid stand-in
    addresses, MagicDNS while unbraid is on, no route or refused on
    Tailscale, LAN away from home, TLS mismatch, and others.
  - `lib/state/diagnostics.dart` runs every address the active profile allows
    and every monitoring agent. `/diagnostics` shows the results and copies a
    report without credentials.
- **VPN banner.** Shown on the dashboard while a VPN is detected and the
  profile may use the public route or no Traefik Tailscale address is set.
- **Activity timeline.**
  - `lib/domain/timeline.dart` and `lib/state/timeline.dart`.
  - Records transitions only (service down/up, host offline/online, container
    stopped/unhealthy/recovered) and profile switches, pairing, host removal
    and imports.
  - Persisted on the device, newest first, capped at 500; shown at `/timeline`.

## Improvements batch (app 0.8.0, agent 0.3.0)

- **Release signing.** `android/app/build.gradle.kts` signs release builds
  with the keystore in `NEXUS_KEYSTORE_PATH` and its passwords, and falls
  back to the debug key with a warning. CI decodes the key from repository
  secrets and removes it after the build; the run number is the build
  number, so updates install over earlier builds.
- **App lock.** `lib/features/security/app_lock_gate.dart` wraps the router
  output. It covers the app (kept offstage, not painted) at start and after
  the chosen time in the background, and asks through `AuthGuard`
  (`lib/core/security/authenticator.dart`, backed by `local_auth`). The
  system prompt itself backgrounds the app; the guard tells the gate to
  ignore that. A phone without a screen lock is never locked out. Settings
  are per phone (`AppConfig.lock`) and never imported.
- **Automatic profiles.** `lib/state/auto_profile.dart` runs before each
  refresh, at start and on return to the app. Home when Traefik's LAN
  address answers (over HTTPS also with a valid certificate for one of the
  user's service names, via `lib/core/net/home_probe.dart`), away
  otherwise. Choosing a profile by hand turns it off. Switches are recorded
  in the timeline as automatic.
- **Discovery.** The agent extracts `Host(...)` names from
  `traefik.http.routers.*.rule` labels (`traefikHostsFromLabels` in
  `pulse_metrics`). `lib/domain/discovery.dart` matches them to catalog
  integrations by image and container name, proposes an instance (generated
  address, subdomain or URL override) and marks existing ones.
  `/discover` adds only what the user taps.
- **History.** `HistoryBuffer` (`pulse_metrics`) keeps a day of one-minute
  points in the agent; `GET /v1/history` downsamples to 360 points.
  `lib/features/host/history_section.dart` draws one chart per measure with
  `lib/ui/line_chart.dart` (no dual axes; touch crosshair and tooltip;
  legend and end labels for two series; colors validated for color vision
  deficiency on the dark surface).
- **Alerts.** `AlertEngine` (`pulse_metrics`) evaluates rules per snapshot
  with sustain times, start and end notices, and a burst limit;
  `AlertService` (agent) saves rules and posts to ntfy. The app reads
  `/v1/alerts`, and with the `alerts` scope writes rules (`PUT`) and asks
  for a test (`POST`), each allowlisted in `ReadOnlyClient` for its exact
  path (`lib/core/monitoring/agent_client.dart`). `lib/state/providers.dart`
  holds `alertsProvider`; `/alerts` shows and edits them.
