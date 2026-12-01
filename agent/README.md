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
| Traefik route host names (0.3.0) | `traefik.http.routers.*.rule` labels in the container list | Only the `Host(...)` names, for service discovery in the app. No other label leaves the host; `traefik.enable=false` containers report none |
| CPU temperature, GPU, SMART | — | Reported as **unsupported** in this version, never estimated |

Every value is either measured, **unsupported** or **unavailable** with a
reason.

## API

| Method and path | Auth | Response |
|---|---|---|
| `GET /v1/health` | none | `{"status":"ok","agentVersion":…,"schema":1}`; no host data |
| `GET /v1/snapshot` | `Authorization: Bearer <token>` with the `metrics` scope | Latest snapshot (gzip when requested), `Cache-Control: no-store`. Containers are replaced by "not permitted" unless the token has the `containers` scope |
| `POST /v1/pair` | single-use code in the body | Exchanges an enrollment code for a device token (pairing only) |
| `POST /v1/devices/self/revoke` | device token | The device revokes its own token |
| `GET /v1/history?window=1h\|6h\|24h` | `metrics` scope | CPU, memory, fullest disk and network in/out, one point per minute, averaged down to at most 360 points (0.3.0) |
| `GET /v1/alerts` | `metrics` scope | Alert rules, active alerts, recent events and delivery status (0.3.0) |
| `PUT /v1/alerts/rules` | `alerts` scope | Replaces the alert rules (JSON); saved in the state directory |
| `POST /v1/alerts/test` | `alerts` scope | Sends one test notification |

- Only GET and HEAD are accepted, plus the POSTs and the one PUT above;
  anything else returns 405. They change only the agent's own device list
  and alert settings, never the host.
- A wrong or missing token returns 401. After 10 failures in a minute from one
  address, that address gets 429 for a minute.
- Before the first collection, `/v1/snapshot` returns 503.
- Collection runs on its own timer and requests are served from the cached
  snapshot, so request rate never drives collection load.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `NEXUS_AGENT_TOKEN` or `NEXUS_AGENT_TOKEN_FILE` | optional with pairing | Static operator token (all scopes), at least 32 characters. Required if pairing is off |
| `NEXUS_AGENT_STATE_DIR` | off | Writable directory for the host identity and paired devices. Enables pairing |
| `NEXUS_AGENT_PAIR_URL` | `http://BIND:PORT` | Address written into pairing QR codes (what the phone should use) |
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
| `NEXUS_AGENT_NTFY_URL` | off | ntfy topic URL for alert notifications, for example `https://ntfy.example.com/nexus-alerts`. Never logged: on a public ntfy server the topic name is the secret |
| `NEXUS_AGENT_NTFY_TOKEN` or `NEXUS_AGENT_NTFY_TOKEN_FILE` | none | Access token for a protected topic (sent as a bearer token). Never logged |

The token is never logged. The log contains one line per request with method,
path and status only.

Generate a token, for example:

```bash
openssl rand -base64 48
```

## Pairing devices

Pairing gives each phone its own revocable token with chosen permissions.

1. On the host, approve a new device (this prints a QR code):

   ```bash
   nexus-pulse-agent pair --name "Pixel" --scopes metrics,containers,alerts
   ```

   In Docker: `docker exec -it <container> nexus-pulse-agent pair --name "Pixel"`.
2. In the app: Settings → Monitoring → **Pair with QR code** (or **Paste link**).
   Check that the fingerprint shown matches the one printed on the host.
3. The app checks the host identity on `/v1/health` before sending the code,
   then pins it: readings from a different host are refused.

- Codes are single-use and expire after 10 minutes (`--ttl-minutes`, 1-60).
- Scopes: `metrics` (always granted; includes history and reading alerts),
  `containers`, and `alerts` (change alert rules, send a test).
- `nexus-pulse-agent devices` lists paired devices; `nexus-pulse-agent revoke
  DEVICE_ID` revokes one. The running agent notices changes to the state file
  immediately. Removing a host in the app also asks the agent to revoke it.
- The state file stores the host identity and SHA-256 hashes of tokens and
  codes, never the tokens themselves.
- The identity check detects a different or replaced host at the same address.
  It is not a cryptographic proof: transport security comes from Tailscale or
  the private network.

## History

The agent keeps one point per minute for 24 hours in memory: CPU, memory,
the fullest disk, and network throughput summed over all interfaces except
loopback. History starts again when the agent restarts.

## Alerts

The agent evaluates alerts on every collection, so notifications arrive even
when the phone app is closed.

| Rule | Default |
|---|---|
| Disk full (any mount) | 90% |
| Memory used | 90% |
| Swap used | off |
| Container stopped (only after it was seen running, so scheduled jobs that are already exited stay quiet) | on |
| Container unhealthy | on |
| Must last (thresholds and unhealthy; stopped alerts at once) | 5 minutes |
| Muted containers | none |

- Each alert notifies once when it starts and once when it ends.
- At most 6 notifications go out per 10 minutes; the rest are counted and
  summarized in one message when room frees up.
- Notifications are posted to `NEXUS_AGENT_NTFY_URL` with `Title`,
  `Priority` and `Tags` headers. Without it, alerts are still evaluated and
  shown in the app, but nothing is sent.
- Rules are saved in `alert-rules.json` in the state directory. Without a
  state directory the defaults apply and cannot be changed. Active alerts and
  the last 200 events are kept in memory.
- Pair a phone with `--scopes metrics,containers,alerts` to let it change
  rules and send a test.

## Security model

- **Read-only towards the host.** The only writes change the agent's own
  device list and alert rules. No shell beyond `df`. The one outbound write
  is the ntfy notification, to the topic the operator configured.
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
