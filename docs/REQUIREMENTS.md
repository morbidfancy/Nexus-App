# Nexus Pulse — Requirements

Consolidated from the product owner's briefs. The **Master Product Requirements
Addendum** is the governing document. Earlier briefs (ecosystem inventory,
monitoring requirements, Traefik URL policy) are folded in where they add detail
the addendum does not repeat.

This file records **what is required**. For what is built, see
[ROADMAP.md](ROADMAP.md).

| Item | Value |
|---|---|
| Platform | **Flutter / Android** (see [DECISIONS.md D0](DECISIONS.md#d0--platform-flutter-vs-the-existing-expo-scaffold)) |
| Implementation agent | Claude Code |
| Architecture and review agent | Codex |
| Source of truth | GitHub |

---

## 1. Product vision

Nexus Pulse is the centralized Android control center for the Nexus homelab
ecosystem. It provides infrastructure monitoring, service discovery, service
launching and management, remote connectivity, container monitoring, secure host
management, diagnostics and notifications, and later infrastructure automation.

It must stay modular, extensible and secure, and remain useful when optional
integrations are unavailable. **It must not become a collection of hardcoded
integrations.** Core monitoring, service discovery, connectivity and diagnostics
must work independently of any single third-party application. Prioritize
reliability, security, performance, maintainability and a polished Android
experience over feature count.

## 2. Ecosystem

Integration targets are listed in [INTEGRATIONS.md](INTEGRATIONS.md). They are
targets, not instructions to install anything. Dockhand is the preferred Docker
management application; Plex and Portainer are not assumed active.

The operator's actual deployment (services, hosts, domain) is kept in a **private
profile**, not in this public repository
([D1](DECISIONS.md#d1--public-repository)). That inventory is historical and
current information, **not an authoritative live inventory**.

Before implementing an integration: verify what is running, separate deployed
from planned, identify the API and its authentication, document the integration
method, and mark verified integrations apart from placeholders.

---

## 3. Core features (highest priority)

### 3.1 Configurable dashboard and widgets

Shows: overall infrastructure health, CPU, RAM and swap, storage, network
throughput, host availability, container health, service availability and active
alerts.

Users can show or hide widgets, reorder sections, resize widgets where
appropriate, set refresh intervals, save preferences and keep multiple layouts.
The dashboard has clear **loading**, **disconnected**, **stale** and
**unavailable** states.

### 3.2 Basic system monitoring

A core feature, not an optional integration. Initial target: the Nexus Linux host.

Initial metrics: CPU utilization and core count; RAM total, used, available and
utilization; swap; storage capacity and utilization per mount; network upload and
download throughput; network interface status; uptime; load average; hostname
and operating system.

When supported: CPU temperature, disk health and SMART, GPU utilization and
temperature, network latency.

**Unavailable metrics are explicitly marked unavailable. Never fabricate a
measurement.**

### 3.3 Universal service catalog and discovery

Each service has: name and slug, category, icon, description, default URL, custom
URL, health-check configuration, authentication method, integration type, host
assignment, availability status and favorite status.

Capabilities: search and filtering, custom categories, favorites, recently
accessed, discovery, import and export, duplicate detection and per-service
configuration.

**Discovery is separate from installation.** Discovering a service never deploys
it. Integrations register dynamically, without changes to every dashboard screen.

### 3.4 Default Traefik URL resolver

| Setting | Default |
|---|---|
| Base domain | Set by the operator's private profile (`example.com` in docs) |
| Protocol | `https` |
| Routing style | Traefik subdomain |
| URL format | `https://{service-slug}.{base-domain}` |
| Path | `/` |
| Launch behavior | External browser |

Examples with base domain `example.com` (generated, not verified routes):
`https://qui.example.com`, `https://jellyfin.example.com`,
`https://dockhand.example.com`.

**Precedence:**

1. Explicit service-specific URL.
2. Custom domain and subdomain.
3. Default Traefik HTTPS subdomain.
4. Configured custom URL path.
5. Explicit direct IP and port override.
6. Selected private-network endpoint.

How items 4 to 6 combine is interpreted in
[DECISIONS.md D3](DECISIONS.md#d3--url-precedence-list).

**Configurable:** base domain, default protocol, service slug, subdomain, custom
domain, URL path, direct IP and port, private endpoint, per-service override.

**Rules:**

- One centralized resolver. No screen or integration builds hostnames itself.
- Generating a URL never creates a Traefik router or DNS record, and never
  exposes an application.
- URLs are labeled **generated**, **configured**, **verified**, **reachable** or
  **unavailable**. A generated URL is never shown as verified until checked.
- Verify routes only through authorized checks. Traefik handles TLS where
  configured; do not assume apps support HTTPS natively.
- Migrations preserve saved endpoints and never silently overwrite user URLs.

**Acceptance criteria:**

- With base domain `example.com`, a new QUI service defaults to `https://qui.example.com`.
  With the operator's profile imported, it uses that profile's base domain.
- A new service uses its normalized slug.
- Custom paths and domains override defaults.
- Direct IP and port remain available as explicit alternatives.
- Custom URLs survive upgrades and migrations.
- Generated URLs are never shown as verified until checked.

### 3.5 Connectivity manager and endpoint selection

Supports Tailscale, WireGuard, Pangolin, Twingate, LAN and custom HTTPS endpoints.

Capabilities: multiple endpoints per service, endpoint priority, connectivity
status, reachability checks, latency measurement, user-set preference, and
controlled fallback between **authorized** endpoints.

**Never silently fall back to a public endpoint when private connectivity fails.**

### 3.6 Nexus Command Center

A global command and search interface, for example "Open Jellyfin", "Find
Immich", "Check Nexus storage", "Show stopped containers", "Check network
status", "Show unhealthy services".

It starts as **search and navigation only**. Operational commands come later,
and only through explicitly authorized integrations. Keyboard- and
touch-friendly.

---

## 4. Important secondary features

### 4.1 Alerts and notifications

Alerts for: host unavailable, container stopped or unhealthy, disk threshold,
memory pressure, service unavailable, SSL certificate expiry, Syncthing sync
failure, backup overdue.

Channels: Android notifications, Telegram, email, Gotify or ntfy.

Configurable thresholds, severity and preferences, with alert history. No
duplicate notifications or notification storms.

### 4.2 Diagnostics and activity timeline

Collects host metrics, container health, service availability, connectivity
status, network information and recent infrastructure events. Produces diagnostic
reports, likely causes, suggested remediation, and a timeline of container
restarts, outages, configuration changes and deployments.

**Read-only at first. Suggested remediation never runs automatically.**

### 4.3 Offline mode

Caches the service catalog and last known metrics, shows the last successful
sync, separates stale from live data, degrades gracefully and preserves settings.
**Never queues dangerous infrastructure operations while offline.**

### 4.4 Secure multi-host pairing

QR-based pairing, expiring enrollment tokens, explicit host approval,
authenticated communication, host identification, revocation, connection status
and per-host permissions. **Never enroll automatically without approval.**

---

## 5. Optional and future features

- **Android home-screen widgets:** overall health, CPU and RAM, storage,
  containers, favorite services, active alerts. Efficient, configurable and
  mindful of Android background limits.
- **Backup monitoring:** last successful backup, destination, age, size,
  failures, destination availability, retention and verification status.
  Monitoring only; never manages or deletes backups.
- **Nexus profiles** (Home, Remote, Hospital, Travel): preferred connectivity,
  endpoint priorities, service visibility, dashboard layout and notification
  preferences. **Switching profiles never bypasses authentication or security.**

## 6. Container management

Integrations: Dockhand, Arcane, Komodo.

Initial, read-only: container inventory; running, stopped and unhealthy status;
CPU and memory; restart counts; health-check status; logs where authorized;
Compose project overview.

Any management operation needs least-privilege authorization and explicit
confirmation. **Never grant unrestricted Docker socket access by default.**

## 7. Monitoring agent architecture

A lightweight Nexus monitoring agent.

Initial: Linux host monitoring, read-only collection, authenticated API,
configurable polling, efficient communication, local caching, graceful offline
handling.

Future: more Linux hosts, Windows hosts, multiple Nexus environments, K3s nodes,
GPU and AI workloads.

The agent is **separate from container management and infrastructure
automation**. It is never exposed publicly by default, prefers Tailscale or an
approved private path, runs with minimal privileges and never writes secrets to
logs.

## 8. Security and infrastructure principles

1. Authentik is the preferred identity provider.
2. Infisical is the preferred secrets manager.
3. Avoid plaintext environment files and hardcoded secrets.
4. Never expose private management interfaces publicly.
5. Prefer private connectivity through Tailscale or approved alternatives.
6. Never assume Docker socket access is safe.
7. Never modify production Nexus infrastructure without approval.
8. Keep monitoring and management permissions separate.
9. Log sensitive operations without recording secrets.
10. Optional integrations must never block core functionality.

Also carried over: Docker Compose stays the production standard during the
transition; K3s migration is incremental, service by service, after testing;
never assume an application is publicly accessible.

## 9. Development phases

| Phase | Scope |
|---|---|
| 1 — Foundation and core experience | Audit, stabilize architecture, dashboard and navigation, configurable widgets, universal catalog, Traefik URL resolver, persistent settings, Command Center search and navigation |
| 2 — System monitoring | Lightweight Linux agent; CPU, RAM, swap, storage, network; host availability; uptime and load; monitoring dashboard; basic offline and stale handling |
| 3 — Infrastructure integrations | Dockhand, Authentik, Infisical, Traefik, Beszel, ARR apps, QUI, container monitoring |
| 4 — Connectivity and multi-host | Tailscale, WireGuard, Pangolin, Twingate, endpoint selection, secure pairing, profiles |
| 5 — Operational intelligence | Alerts and notifications, diagnostics, activity timeline, backup monitoring, historical charts |
| 6 — Android and advanced | Home-screen widgets, advanced dashboard customization, expanded offline mode, advanced monitoring, multi-host expansion, AI-assisted diagnostics |

These phases are a roadmap, **not permission to build everything at once**.

## 10. Implementation and handoff rules

- Claude Code implements; Codex owns architecture plans, specs and independent review.
- GitHub is the source of truth.
- Dedicated feature branches; no simultaneous edits by multiple agents.
- Incremental changes with tests.
- Run Flutter analysis and tests, and report actual results.
- Document architecture decisions; preserve release history.
- **No merging, tagging, releasing or changing `main` without approval.**
- **No changes to production infrastructure.**
- Audit first, then present status, architecture assessment, gap analysis,
  dependency and integration assessment, security concerns, milestone plan and a
  recommended first milestone. **Wait for approval before implementing.**
