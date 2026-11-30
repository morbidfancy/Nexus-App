# Nexus Pulse — Architecture

Describes what is **implemented** (milestones M0 and M1). Planned work is in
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
