# Nexus Pulse agent

A small, read-only Linux host monitoring agent for Nexus Pulse. It reads
`/proc`, `/sys`, `/etc/os-release` and `df`, and serves the latest snapshot over
an authenticated HTTP API. Written in Dart and compiled to a single binary
(about 7 MB). It shares its data format with the app through
`packages/pulse_metrics`.

## What it reports

| Metric | Source | Notes |
|---|---|---|
| Hostname, kernel, uptime | `/proc/sys/kernel/*`, `/proc/uptime` | |
| Operating system | `/etc/os-release` | |
| CPU utilization and cores | `/proc/stat` | Utilization needs two samples; the first reading says "warming up" |
| Load average | `/proc/loadavg` | |
| RAM total, used, available; swap | `/proc/meminfo` | Used = total − available |
| Storage per mount | `/proc/1/mounts` and `df -P -k` | Data filesystems only, one entry per device; `df` has a 5 s timeout so a stale network mount cannot hang the agent |
| Network throughput and interface status | `/proc/1/net/dev`, `/sys/class/net/*` | Rates need two samples; `veth*`, `br-*`, `docker*`, `cni*` and `flannel*` are excluded by default |
| Containers (optional) | Docker API through a restricted proxy: `GET /containers/json`, one-shot `GET /containers/{id}/stats` | Name, image, state, status text, health (from the status), Compose project, CPU and memory. Restart count is **unsupported**: it needs container inspect, which the proxy must deny |
| CPU temperature, GPU, SMART | — | Reported as **unsupported** in this version, never estimated |

Every value is either measured, **unsupported** or **unavailable** with a
reason.

## API

| Method and path | Auth | Response |
|---|---|---|
| `GET /v1/health` | none | `{"status":"ok","agentVersion":…,"schema":1}`; no host data |
| `GET /v1/snapshot` | `Authorization: Bearer <token>` | Latest snapshot (gzip when requested), `Cache-Control: no-store` |

- Only GET and HEAD are accepted; anything else returns 405. There are no write
  endpoints.
- A wrong or missing token returns 401. After 10 failures in a minute from one
  address, that address gets 429 for a minute.
- Before the first collection, `/v1/snapshot` returns 503.
- Collection runs on its own timer and requests are served from the cached
  snapshot, so request rate never drives collection load.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `NEXUS_AGENT_TOKEN` or `NEXUS_AGENT_TOKEN_FILE` | required | Bearer token, at least 32 characters. Prefer the file (Docker secret or Infisical injection) |
| `NEXUS_AGENT_BIND` | `127.0.0.1` | Address to listen on. Use the host's Tailscale IP. `0.0.0.0` or `::` is refused unless `NEXUS_AGENT_ALLOW_ALL_INTERFACES=true` |
| `NEXUS_AGENT_PORT` | `9465` | |
| `NEXUS_AGENT_INTERVAL_SECONDS` | `10` | 2 to 300 |
| `NEXUS_AGENT_PROC_ROOT` | `/proc` | Host `/proc` when containerized (for example `/host/proc`) |
| `NEXUS_AGENT_SYS_ROOT` | `/sys` | Host `/sys` when containerized |
| `NEXUS_AGENT_HOST_ROOT` | `/` | Host root filesystem when containerized (for example `/hostfs`) |
| `NEXUS_AGENT_MOUNTS` | automatic | Comma-separated mount points to report instead of automatic detection |
| `NEXUS_AGENT_EXCLUDE_INTERFACES` | see above | Regular expression of interface names to skip |
| `NEXUS_AGENT_DOCKER_API` | off | `http(s)://` URL of a restricted Docker API proxy. Enables container monitoring. A `unix://` socket is refused |
| `NEXUS_AGENT_CONTAINER_INTERVAL_SECONDS` | `30` | 10 to 600 |

The token is never logged. The log contains one line per request with method,
path and status only.

Generate a token, for example:

```bash
openssl rand -base64 48
```

## Security model

- **Read-only.** No write endpoints and no shell beyond `df`.
- **Private by default.** Binds to localhost unless told otherwise, and refuses
  to listen on all interfaces without an explicit opt-in. Intended to listen
  only on the host's Tailscale address.
- **Authenticated.** Constant-time token comparison and a lockout after
  repeated failures.
- **No Docker socket.** Container monitoring is optional and goes through an
  HTTP proxy that should allow only GET on `_ping`, `version`,
  `containers/json` and `containers/<id>/stats`, never inspect, logs, exec or
  writes. The agent itself only ever sends those GET requests. Monitoring and
  container-management permissions stay separate.
- **Least privilege in a container.** Runs as `nobody`, read-only root
  filesystem, all capabilities dropped, host `/proc`, `/sys` and `/` mounted
  read-only. See `compose.example.yaml`.

## Build and run

```bash
dart pub get
```

```bash
dart test
```

```bash
dart compile exe bin/nexus_pulse_agent.dart -o nexus-pulse-agent
```

```bash
NEXUS_AGENT_TOKEN_FILE=./token ./nexus-pulse-agent
```

Container image, from the repository root:

```bash
docker build -f agent/Dockerfile -t nexus-pulse-agent .
```

CI builds the image on every push but does not publish it. Publishing and
deploying to Nexus are proposed separately in the infrastructure repository and
need the owner's approval.
