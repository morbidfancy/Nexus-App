# Using Nexus Pulse with unbraid, Proton VPN and Tailscale

Nexus Pulse works next to a per-app VPN such as
[unbraid](https://github.com/quiet-crafts/unbraid). It does not include a VPN
itself: unbraid stays a separate app.

## What changes when a VPN app is on

- **Only one VPN app runs at a time.** Android allows a single VPN app. While
  unbraid is on, the Tailscale app is stopped, so Tailscale has to be enabled
  inside unbraid.
- **Names are looked up on the app's exit.** unbraid answers DNS with stand-in
  addresses (`198.18.x.x`) and looks each name up again on the exit the app
  uses. If Nexus Pulse uses Proton VPN in unbraid, `jellyfin.<your domain>` is
  resolved and reached from Proton's side. That fails when your Traefik routes
  are only reachable at home or on the tailnet.
- **Tailscale addresses still work.** unbraid applies its Tailscale (home) rules
  before an app's VPN route, so `100.x.y.z` addresses and MagicDNS names reach
  your tailnet even while Nexus Pulse's other traffic goes through Proton.

## Recommended setup

1. **In unbraid:** enable Tailscale. Nexus Pulse can keep Proton as its route,
   or you can route it through Tailscale (home).
2. **In Nexus Pulse:** set Traefik's address on Tailscale in Settings → Reach
   Traefik over private networks. Use the Nexus host's Tailscale IP, or its
   MagicDNS name.
3. **Use the Remote profile.** It tries "Traefik over Tailscale" right after
   any Tailscale endpoints and never uses the public route. To switch between
   Home and Remote by itself, set Traefik's LAN address too and turn on
   Profiles → Switch automatically.

"Traefik over Tailscale" connects to Traefik's Tailscale address but keeps each
service's domain for TLS and routing. Certificates are still verified for the
real domain, and Traefik still routes by hostname. Every service behind
Traefik becomes reachable without configuring each one.

**Requirements on the server side:**

- Traefik listens on the Tailscale interface. If it binds only a LAN address,
  enter that LAN address and advertise the LAN from a Tailscale subnet router.
- Traefik serves certificates for your service domains on that entrypoint.

## When something is still unreachable

Open Settings → Diagnostics (or "Diagnose" on a service). For each address
Nexus Pulse:

1. looks the name up and shows what kind of address came back (stand-in from a
   VPN app, Tailscale, private or public);
2. opens a connection;
3. runs the usual check without credentials.

It then names the likely cause and suggests fixes; nothing is changed
automatically. "Copy report" gives a text version without credentials.

While a VPN is active, the dashboard shows a banner offering the Remote
profile, diagnostics, and the Traefik address setting.
