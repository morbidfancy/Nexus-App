# Decisions, Open Questions and Conflicts

Status: **open** (needs the product owner) · **proposed** (awaiting Codex /
owner review) · **accepted**

## D0 — Platform: Flutter vs the existing Expo scaffold

**Status: accepted — Flutter.** The Expo scaffold moved to `prototype/expo/` as
a reference only.

The addendum specifies **Flutter / Android**. The only code in this repository is
an Expo / React Native scaffold on branch `claude/zen-galileo-4hn5lw`, created
before the addendum.

Options:

1. **Flutter (recommended, matches the addendum).** Start a Flutter project on a
   new feature branch and keep the Expo scaffold only as a reference prototype.
   Its tested logic (catalog, health checks, URL validation, config sanitizing)
   is ported to Dart.
2. **Stay on Expo.** Contradicts the addendum, and the addendum's rules
   (`flutter analyze`, `flutter test`) would need rewording.

Also unresolved: the addendum refers to an existing engineering handoff and
release history. Neither is in this repository nor in
`morbidfancy/nexus-infrastructure`. If they exist elsewhere, that source needs
auditing before M0.

## D1 — Public repository

**Status: accepted (Dashboarr model).**

`morbidfancy/Nexus-App` is **public**, so it stays generic, like Dashboarr: app
code, architecture docs and integration targets only. No real domains,
hostnames, IP addresses or deployment inventory. The operator's deployment
details live in the private `morbidfancy/nexus-infrastructure` repository and
reach the app through config import. Docs and tests use `example.com`.

## D2 — Flutter toolchain

**Status: accepted.** Flutter 3.50.1 is pinned in GitHub Actions
(`.github/workflows/flutter.yml`), which runs format, analyze, test and a debug
APK build on every push. Claude Code sessions install the SDK on demand; the
Android SDK is not installed there, so APK builds are verified only in CI.

The cloud environment running Claude Code has Java and Gradle but **no Flutter
SDK**. Running `flutter analyze` and `flutter test` (addendum §10) needs either
the SDK installed in the environment (a setup script, with network access to the
Flutter download host) or CI in GitHub Actions.

## D3 — URL precedence list

**Status: accepted and implemented** in `lib/domain/url_resolver.dart`.

Items 4 (custom path), 5 (direct IP and port) and 6 (private endpoint) in
REQUIREMENTS §3.4 are not levels of one ordering. Interpretation:

- **Address:** service-specific URL → custom domain/subdomain → generated
  Traefik subdomain.
- **Path:** applied on top of whichever address was chosen.
- **Direct IP:port and private endpoints:** separate endpoints, used only when
  the user's connectivity selection or profile picks them. They never replace
  the address silently, and a failed private endpoint never falls back to a
  public one.

## D4 — Public default domain

**Status: proposed.**

The base domain may be publicly resolvable (for example a dynamic-DNS name),
which sits awkwardly with "never assume public accessibility" and "never expose
management interfaces".
Mitigations:

- Generated URLs are labeled `generated` until an authorized check succeeds.
- Credentials are never sent to a `generated` URL before an unauthenticated check
  confirms it.
- The monitoring agent and management integrations default to private endpoints.
- URL generation never creates routes or DNS records.

Whether a particular deployment's domain routes publicly or only through split
DNS is recorded in its private profile.

## D5 — Monitoring data source

**Status: accepted.** A dedicated read-only agent, written in Dart in this
repository (`agent/`), sharing its format with the app through
`packages/pulse_metrics`. Beszel stays an optional integration for M5.
Deployment on Nexus is proposed as a pull request to the infrastructure
repository's `staging` branch and is the owner's decision. See [ROADMAP.md §4](ROADMAP.md#4-dependency-and-integration-assessment).

## D6 — Container data access

**Status: accepted and implemented (M5).** The agent reads containers through a
dedicated HAProxy metrics proxy that allows only GET on `_ping`, `version`,
`containers/json` and `containers/<hex id>/stats`, published on host loopback
(proposed in the infrastructure repository). Restart counts are reported as
unsupported because they need inspect. Original reasoning: No raw or generically proxied Docker socket. Docker's
per-container inspect view includes environment variables, which often hold
secrets. Container data comes from the agent (allowlisted fields only), or from a
read-only Dockhand, Arcane or Komodo API once verified.

## D7 — Scaffold leftovers

**Status: accepted.** qBittorrent, SABnzbd and Glances are not in the Nexus
inventory and will not be ported. Plex and Portainer are not included by default.

## D8 — No built-in base domain

**Status: accepted.** The app ships with no base domain (Dashboarr model, D1).
Until one is set in Settings or imported from a profile, generated URLs show
"No base domain set". The operator's domain comes from their private profile.
The §3.4 acceptance criteria are tested with `example.com`.

## D9 — Per-service subdomains differ from slugs

**Status: accepted.** The private infrastructure repository shows production
routes that do not use the service slug (for example Immich under `photos`).
Profiles therefore carry `subdomainOverrides`, applied after any
instance-level subdomain and before the slug default.

## D10 — Agent transport and auth

**Status: accepted.** Plain HTTP over a private network (Tailscale encrypts the
link) with a bearer token of at least 32 characters, stored on the phone in
secure storage. The agent binds to localhost by default and refuses all
interfaces without an explicit opt-in. The app never follows redirects from the
agent, so the token is only sent to the configured address. Monitoring and
container-management credentials are separate.

## D11 — Integration credentials and endpoints

**Status: accepted (M5).**

- Integration credentials live in secure storage per service and are never
  shown back or exported.
- An integration uses the service's private endpoints or direct address when
  any are configured, with Tailscale tried first, and never falls back to the
  Traefik route. Otherwise it uses the Traefik route.
- A route that is only *generated* must pass an unauthenticated check before
  credentials are sent to it.
- Redirects are never followed, so credentials stay on the configured address.
  A redirect to Authentik is reported as "behind single sign-on".
- The only non-GET request is Beszel's sign-in, allowlisted for that adapter
  alone.

## D12 — Device pairing

**Status: accepted (M6).**

- **Explicit approval on the host.** The operator runs `nexus-pulse-agent pair`
  on the host; that is the approval. There is no automatic enrollment.
- **Pairing codes.** The QR code holds a single-use code that expires after 10
  minutes by default, plus the agent address and the host identity.
- **Check before sending.** The phone confirms the identity on `/v1/health`
  before sending the code, and again in the answer.
- **Per-device tokens.** Each phone gets its own token with scopes (`metrics`,
  optionally `containers`). The agent stores only SHA-256 hashes of tokens and
  codes.
- **Identity pinning.** The app pins the host identity and refuses readings
  from any other host.
- **Revocation.** Devices can be revoked on the host (`revoke`) or by the phone
  itself (removing the host).
- **Limitation.** The identity is a random identifier, not a cryptographic
  signature. Transport security relies on Tailscale or the private network.
- **The only writes.** The two pairing POSTs, plus the alert settings in
  D19, are the agent's only non-GET endpoints. They change its own device
  list and alert rules, never the host.

## D13 — Profiles and fallback

**Status: accepted (M6).**

- **Order.** A profile lists the connectivities to use, in order. Checks,
  "Open", integrations and monitoring agents only use what the active profile
  lists.
- **Defaults.** "Home": LAN, Tailscale, WireGuard, direct, then the Traefik
  route. "Remote": private networks only, never the public route.
- **Fallback.** Within a profile, fallback is controlled: addresses are tried
  in order and the first that answers is used. A fallback, or use of the public
  route while private endpoints exist, is shown on the dashboard.
- **Credentials.** Profiles never hold or change credentials or pairings.

## D14 — VPN apps and "Traefik over" connections

**Status: accepted (M7 part 1).**

- **No embedded VPN.** Nexus Pulse does not include a VPN engine. unbraid stays
  a separate app; the owner chose not to embed it, which would have required
  relicensing under GPL-3.0.
- **"Traefik over Tailscale/LAN/WireGuard."** This connectivity connects to
  Traefik's private address while keeping the service domain for TLS (SNI and
  certificate verification) and the `Host` header. That makes services
  reachable when a VPN app resolves names on a remote exit.
- **Restrictions.** It is not used for services with their own URL override,
  which may not go through Traefik. The connection is always direct: no HTTP
  proxy.
- **VPN detection.** An active VPN is detected from the phone's network
  interfaces (`tun*`, `wg*` and similar). Stand-in DNS answers from
  198.18.0.0/15 are recognized as a sing-box-style VPN app.
- **Diagnostics are read-only.** A lookup, a TCP connection that is closed
  immediately, and the usual unauthenticated check. Suggestions are text only.

## D15 — Release signing

**Status: accepted.** Release APKs are signed with one stable key so updates
install over earlier versions. The key lives only in repository secrets
(`NEXUS_KEYSTORE_BASE64`, `NEXUS_KEYSTORE_PASSWORD`, `NEXUS_KEY_ALIAS`,
`NEXUS_KEY_PASSWORD`) and the owner's own backup; it is never committed.
Without the secrets (forks, pull requests from forks) CI signs with a
throwaway debug key and warns. The build number is the CI run number.

## D16 — App lock

**Status: accepted.** Optional, per phone. Biometrics or the phone's screen
lock (PIN, pattern, password) through Android's prompt; the app stores no
PIN of its own. Turning it on or off needs authentication. Timeouts:
immediately, 1 or 5 minutes in the background. A phone without any screen
lock is not locked out, since the lock could not protect anything there.

## D17 — Automatic profile switching

**Status: accepted.** No location permission. The phone counts as home when
Traefik answers on its LAN address; over HTTPS the TLS handshake must also
present a valid certificate for one of the user's service names, so an
identical private address on another network does not count. Only the TLS
handshake is sent. A manual profile choice turns automatic switching off.

## D18 — Discovery and history

**Status: accepted.**

- **Discovery** reads only `Host(...)` names from Traefik router labels; no
  other label leaves the host. Routes defined in Traefik's files are not
  found. Discovery only proposes: nothing is added without a tap, nothing is
  deployed.
- **History** is kept in the agent's memory for 24 hours at one point per
  minute and restarts with the agent. Long-term storage is left to tools
  such as Beszel.

## D19 — Alerts through ntfy

**Status: accepted.**

- **Evaluated by the agent**, so alerts arrive when the phone app is closed
  and without a background service on Android.
- **Delivered through ntfy** (`NEXUS_AGENT_NTFY_URL`, optional token), the
  only outbound write the agent makes. Android notifications come from the
  ntfy app. Gotify, Telegram and email are not implemented.
- **Fixed rule set** (disk, memory, swap thresholds; container stopped or
  unhealthy; muted containers; sustain time) rather than a rule language.
- **Noise control.** One notice when an alert starts and one when it ends,
  a sustain time for thresholds and unhealthy containers, stopped alerts
  only for containers seen running before, and at most 6 notifications per
  10 minutes with a summary of the rest.
- **Permissions.** Reading alerts needs `metrics`. Changing rules and
  sending a test need the new `alerts` scope, granted at pairing
  (`--scopes metrics,containers,alerts`). These writes change only the
  agent's own settings.
