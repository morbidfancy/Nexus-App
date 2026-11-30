# Decisions, Open Questions and Conflicts

Status: **open** (needs the product owner) · **proposed** (awaiting Codex /
owner review) · **accepted**

## D0 — Platform: Flutter vs the existing Expo scaffold

**Status: open. Blocks all implementation.**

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

**Status: open.**

The cloud environment running Claude Code has Java and Gradle but **no Flutter
SDK**. Running `flutter analyze` and `flutter test` (addendum §10) needs either
the SDK installed in the environment (a setup script, with network access to the
Flutter download host) or CI in GitHub Actions.

## D3 — URL precedence list

**Status: proposed.**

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

**Status: proposed.** A dedicated read-only Nexus Pulse agent (addendum §7).
Beszel becomes an optional integration in Phase 3 and possibly an interim
source. See [ROADMAP.md §4](ROADMAP.md#4-dependency-and-integration-assessment).

## D6 — Container data access

**Status: proposed.** No raw or generically proxied Docker socket. Docker's
per-container inspect view includes environment variables, which often hold
secrets. Container data comes from the agent (allowlisted fields only), or from a
read-only Dockhand, Arcane or Komodo API once verified.

## D7 — Scaffold leftovers

**Status: proposed.** qBittorrent, SABnzbd and Glances are not in the Nexus
inventory and will not be ported. Plex and Portainer are not included by default.
