# Nexus

A mobile dashboard for a self-hosted media/server stack, built with Expo (SDK 54),
expo-router and TypeScript. Architecture is inspired by
[Dashboarr](https://github.com/RenzoBeux/dashboarr): no backend, the app talks
directly to each service's REST API, and API keys stay in the device keychain
(`expo-secure-store`), never in AsyncStorage.

## Services

Radarr, Sonarr, Prowlarr, qBittorrent, SABnzbd, Glances. Each one is defined once
in `lib/service-catalog.ts` (port, auth shape, health endpoint). Adding a service
means adding an entry there.

## Layout

| Path | Purpose |
|---|---|
| `app/(tabs)/index.tsx` | Dashboard: a health card for each enabled service, pull-to-refresh |
| `app/(tabs)/services.tsx` | Enable or disable services, grouped by category |
| `app/service/[id].tsx` | Local/remote URLs, credentials, Test connection, Save |
| `lib/http-client.ts` | Request building, auth, timeouts, health probe (never throws) |
| `lib/url-validation.ts` | Allow only http/https; warn on plain-http remote URLs |
| `store/config-store.ts` | Persisted config (zustand + AsyncStorage), sanitized on load |
| `store/secure-secrets.ts` | API keys and passwords in SecureStore |

## Development

```bash
npm install
npm start
```

## Validation

```bash
npm run validate   # tsc --noEmit + jest + iOS/Android bundle export
npm run doctor     # expo-doctor dependency/config checks
```
