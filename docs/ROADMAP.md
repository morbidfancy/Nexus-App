# Nexus Pulse — Audit and Roadmap

Audit of `morbidfancy/Nexus-App` against [REQUIREMENTS.md](REQUIREMENTS.md),
in the format the addendum (§10) asks for.

Legend: ✅ implemented · 🗓 planned · ⛔ blocked on a decision ([DECISIONS.md](DECISIONS.md))

> **Status:** Flutter confirmed (D0) and milestones M0–M6 approved and
> complete. Sections 1–4 record the original audit of the Expo scaffold;
> current status is in section 6.

## 1. Current implementation status

### Repository

| Fact | Value |
|---|---|
| Visibility | **Public** (see [DECISIONS.md D1](DECISIONS.md#d1--public-repository)) |
| `main` | Initial commit only (one-line README) |
| Feature branch | `claude/zen-galileo-4hn5lw`: Expo scaffold + these docs |
| Releases / tags | None |
| Flutter code | **None** |

The addendum mentions an existing engineering handoff and release history.
Neither is in this repository or in the private infrastructure repository.

### What exists on the feature branch ✅ (Expo / React Native, not Flutter)

- Dashboard and Services tabs plus a per-service settings screen.
- Six services. Sonarr, Radarr and Prowlarr are in the Nexus inventory;
  qBittorrent, SABnzbd and Glances are leftovers from the Dashboarr-inspired scaffold.
- Read-only health/version check per service, every 30 s.
- One config per service with a local URL, a remote URL and a manual toggle;
  sanitized on load.
- Credentials in the OS keychain (SecureStore).
- URL validation (http/https only; warning for plain-http remote URLs).
- 35 unit tests; type-check, iOS/Android bundle and `expo-doctor` pass.

## 2. Architecture assessment

**Worth keeping regardless of platform** (they port directly to Dart):

- A single data-only service catalog that screens read from.
- Health checks that never throw and return a typed result
  (online / offline with reason / unconfigured).
- Secrets kept apart from ordinary settings, in platform secure storage.
- Persisted config sanitized on load, so bad or old data cannot crash the app.
- URL validation that rejects non-http(s) schemes.

**Not fit for the requirements:**

- **Wrong platform.** The addendum specifies Flutter; the scaffold is Expo.
- Config is keyed by service ID, so there is no room for instances, hosts or
  multiple endpoints.
- The catalog is a hardcoded TypeScript record, not dynamic registration.
- URLs are typed by hand; there is no resolver.
- The read-only rule is a convention, not enforced in code.
- No dashboard or widget model, no offline cache, no monitoring.

**Conclusion:** treat the Expo scaffold as a **reference prototype**. Its tested
logic and patterns carry over; its code does not, if Flutter is confirmed.

## 3. Feature gap analysis

| Requirement (§) | Status |
|---|---|
| Configurable dashboard and widgets (3.1) | 🗓 Not started; fixed list of health cards only |
| System monitoring (3.2) | 🗓 Not started |
| Universal catalog and discovery (3.3) | 🗓 Partial: 6 hardcoded entries, no search, favorites, import/export or dynamic registration |
| Traefik URL resolver (3.4) | 🗓 Not started |
| Connectivity manager (3.5) | 🗓 Not started; local/remote toggle only |
| Command Center (3.6) | 🗓 Not started |
| Alerts and notifications (4.1) | 🗓 Not started |
| Diagnostics and timeline (4.2) | 🗓 Not started |
| Offline mode (4.3) | 🗓 Not started; React Query cache is in-memory only |
| Multi-host pairing (4.4) | 🗓 Not started |
| Home-screen widgets, backups, profiles (5) | 🗓 Not started |
| Container management (6) | 🗓 Not started |
| Monitoring agent (7) | 🗓 Not started; no agent exists |
| App lock, external-browser launch | 🗓 Not started |

## 4. Dependency and integration assessment

### App platform (assuming Flutter)

| Concern | Candidate | Note |
|---|---|---|
| State management | Riverpod | Testable, no `BuildContext` dependency |
| Navigation | go_router | Deep links for Command Center results |
| HTTP | dio | Interceptors for the read-only guard and auth |
| Secrets | flutter_secure_storage | Android Keystore |
| Settings and offline cache | drift (SQLite) or Hive | Catalog, layouts, last metrics, alert history |
| App lock | local_auth | Biometric / device credential |
| Launch in browser | url_launcher | External browser mode |
| QR pairing | mobile_scanner | Phase 4 |
| Notifications | flutter_local_notifications | Phase 5; background limits apply |
| Home-screen widgets | home_widget | Phase 6 |

All of these are proposals for Codex to review. The Flutter SDK is **not
installed** in this session's environment, so `flutter analyze` and
`flutter test` cannot run here yet ([D2](DECISIONS.md#d2--flutter-toolchain)).

### Monitoring data

| Option | Pros | Cons |
|---|---|---|
| Beszel | Nothing new to install | Its API needs a Beszel user login; may lack per-interface status, all mounts or load average depending on version; no container health or restart counts |
| **Dedicated Nexus Pulse agent** (addendum §7) | Covers every required metric; reports unsupported metrics explicitly; separate monitoring-only token | New component to build and deploy (deployment needs your approval) |

The addendum asks for a dedicated agent, so the plan uses one. Beszel becomes an
optional Phase 3 integration and possibly an interim source.

### Integrations

See [INTEGRATIONS.md](INTEGRATIONS.md). Every API detail there is **unverified**.
Verification needs access to the Nexus network, which this cloud session does
not have.

## 5. Security concerns

1. **Public repository.** Deployment details (domain, hosts, inventory) must
   stay out of this repo ([D1](DECISIONS.md#d1--public-repository)).
2. **Publicly resolvable base domain.** A dynamic-DNS base domain resolves
   publicly. Credentials
   must never be sent to a *generated* URL before an unauthenticated check
   confirms it, and monitoring must default to the private endpoint
   ([D4](DECISIONS.md#d4--public-default-domain)).
3. **Docker access.** Docker's per-container inspect view (needed for restart
   counts) includes environment variables, which often hold secrets. A generic
   socket proxy is therefore not acceptable; the agent must return only
   allowlisted fields.
4. **Read-only guarantee.** Must be enforced in the HTTP layer (refuse anything
   but GET/HEAD except a named allowlist), not by convention.
5. **No silent public fallback.** The connectivity manager must fail closed when
   private connectivity fails.
6. **Secrets in logs.** The HTTP layer must redact auth headers, tokens and
   query-string keys.
7. **Pairing.** Enrollment tokens expire, hosts need explicit approval, and
   revocation must take effect immediately.
8. **Agent exposure.** Bind the agent to the Tailscale interface by default,
   never a public interface.

## 6. Proposed milestone plan

Milestones follow the addendum's phases. Each one is a separate feature branch,
reviewed by Codex before the next starts.

| Milestone | Addendum phase | Scope | Status |
|---|---|---|---|
| M0 — Platform decision and project setup | 1 | Flutter project, strict lints, CI (format, analyze, test, debug APK); read-only HTTP client, redaction, health probe with Authentik detection | ✅ Done |
| M1 — Data model and URL resolver | 1 | Integration registry, instance and endpoint model; versioned persistent settings with URL-preserving migration; central resolver with all §3.4 acceptance criteria as tests; URL states; profile import; catalog, instance and settings screens | ✅ Done (see [ARCHITECTURE.md](ARCHITECTURE.md)) |
| M2 — Catalog | 1 | Search and filters, favorites, recently opened, custom categories, config export/import without secrets, duplicate detection, Check all | ✅ Done. Live discovery moved to M5 (needs integrations) |
| M3 — Dashboard shell and Command Center | 1 | Widget framework (show/hide, reorder, compact/wide, multiple layouts, refresh intervals); loading, live, stale, disconnected, unavailable states; Command Center search and navigation | ✅ Done. Host, container and alert widgets are placeholders marked unavailable until M4, M5 and M7 |
| M4 — Monitoring agent and host dashboard | 2 | Read-only Linux agent with a token, bound to Tailscale; host metrics model with explicit unavailable values; host widgets and details screen; offline cache | ✅ Done in code. Deployment proposed to the infrastructure repo; not deployed |
| M5 — Integrations | 3 | Dockhand, Authentik, Infisical, Traefik, Beszel, ARR apps, QUI, container monitoring, each after verification | ✅ Done in code: container monitoring via a restricted proxy; adapters for arr apps, Seerr, Jellyfin, Authentik, Infisical, Autobrr, Traefik and Beszel (unverified). Dockhand and QUI remain reachability-only until their APIs are verified |
| M6 — Connectivity and multi-host | 4 | Endpoint priority and fail-closed fallback, latency, QR pairing, per-host permissions, profiles | ✅ Done: profiles, controlled fallback with latency, connectivity screen, QR pairing with identity pinning and scoped revocable tokens, multi-host widgets. WireGuard, Pangolin and Twingate are endpoint kinds; their own APIs are not integrated |
| M7 — Operational intelligence | 5 | Alerts, diagnostics, timeline, backups, history charts | 🔄 Part 1 done: VPN-app compatibility (Traefik over Tailscale, VPN detection), diagnostics, activity timeline. Improvements batch done: alerts evaluated by the agent and delivered through ntfy, 24-hour history charts, service discovery from Traefik labels, automatic Home/Remote profile, app lock, stable signing. Remaining: backup monitoring, other notification channels |
| M8 — Android extras | 6 | Home-screen widgets and advanced features | 🗓 |

## 7. Recommended first milestone

**Done:** M0–M6, M7 part 1 and the improvements batch (signing, app lock, automatic profiles, discovery, history, ntfy alerts). **Remaining in M7:** backup monitoring and other notification channels. The agent and metrics proxy still have to be deployed on Nexus by the owner, and the integrations verified against the live services.

Original recommendation: **M0 followed by M1.** The URL resolver and the data model are dependencies of
every later feature (catalog, dashboard, connectivity, monitoring), and the §3.4
acceptance criteria give clear, testable completion.

M0 is needed first because the platform is unresolved. If Flutter is confirmed,
M0 creates the Flutter project and its CI on a new feature branch and ports the
tested logic from the Expo prototype. M1 then adds the instance/endpoint model
and the resolver, with the acceptance criteria as unit tests and `flutter analyze`
and `flutter test` results reported.

**Remaining M7 work and M8 await approval.**
