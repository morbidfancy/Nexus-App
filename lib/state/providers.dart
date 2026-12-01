import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/health/health_result.dart';
import '../core/health/probe.dart';
import '../core/net/connect_override.dart';
import '../core/net/read_only_client.dart';
import '../core/security/authenticator.dart';
import '../domain/app_lock.dart';
import '../domain/auto_profile.dart';
import '../data/app_config.dart';
import '../data/config_repository.dart';
import '../data/config_transfer.dart';
import '../data/metrics_cache.dart';
import '../data/secret_store.dart';
import '../core/monitoring/agent_client.dart';
import '../domain/host_status.dart';
import '../domain/monitored_host.dart';
import '../domain/slug.dart';
import '../domain/timeline.dart';
import 'timeline.dart';
import '../data/profile_import.dart';

import 'package:pulse_metrics/pulse_metrics.dart';

import '../core/monitoring/pairing_client.dart';
import '../domain/builtin_integrations.dart';
import '../domain/connectivity.dart';
import '../domain/discovery.dart';
import '../domain/profile.dart';
import '../domain/dashboard.dart';
import '../domain/freshness.dart';
import '../domain/instance_factory.dart';
import '../domain/integration.dart';
import '../domain/service_instance.dart';
import '../domain/url_resolver.dart';
import '../domain/url_settings.dart';
import '../integrations/adapter.dart';
import '../integrations/adapters.dart';
import '../integrations/runner.dart';

/// Overridden in `main` (and in tests) with a real store.
final configRepositoryProvider = Provider<ConfigRepository>(
  (ref) => throw UnimplementedError('configRepositoryProvider not overridden'),
);

final registryProvider = Provider<IntegrationRegistry>(
  (ref) => IntegrationRegistry(builtinIntegrations),
);

final resolverProvider = Provider<UrlResolver>((ref) => const UrlResolver());

/// Credentials. Backed by the Android Keystore in the app.
final secretStoreProvider = Provider<SecretStore>((ref) => SecureSecretStore());

/// Device cache of the last snapshot per host. Overridden in `main` with
/// persistent storage; in-memory by default.
final metricsCacheProvider = Provider<MetricsCache>(
  (ref) => MetricsCache(InMemoryStore()),
);

/// Injectable clock for freshness calculations and tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Biometrics or the phone's screen lock, for the app lock.
final authenticatorProvider = Provider<Authenticator>(
  (ref) => DeviceAuthenticator(),
);

/// All app-lock authentications go through this guard.
final authGuardProvider = Provider<AuthGuard>(
  (ref) => AuthGuard(ref.watch(authenticatorProvider)),
);

/// Underlying network client. Never used directly for requests: wrap it in
/// a [ReadOnlyClient] (see [httpClientProvider] and integration runs).
final rawHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Clients that connect to a fixed address (Traefik over Tailscale), cached
/// per address. Raw: always wrap in a [ReadOnlyClient].
final viaClientProvider = Provider<http.Client Function(String connectTo)>((
  ref,
) {
  final cache = <String, http.Client>{};
  ref.onDispose(() {
    for (final c in cache.values) {
      c.close();
    }
  });
  return (connectTo) => cache[connectTo] ??= clientConnectingTo(connectTo);
});

/// The HTTP client the app uses. It refuses anything but GET/HEAD.
final httpClientProvider = Provider<http.Client>(
  (ref) => ReadOnlyClient(ref.watch(rawHttpClientProvider)),
);

final configProvider = AsyncNotifierProvider<ConfigController, AppConfig>(
  ConfigController.new,
);

/// Owns the persisted configuration. Every change is saved immediately.
class ConfigController extends AsyncNotifier<AppConfig> {
  ConfigRepository get _repo => ref.read(configRepositoryProvider);

  @override
  Future<AppConfig> build() => ref.watch(configRepositoryProvider).load();

  Future<void> _update(AppConfig Function(AppConfig) change) async {
    final next = change(await future);
    state = AsyncData(next);
    await _repo.save(next);
  }

  Future<ServiceInstance> addIntegration(IntegrationDefinition def) async {
    final current = await future;
    final instance = newInstanceOf(def, current.instances.map((i) => i.id));
    await _update((c) => c.copyWith(instances: [...c.instances, instance]));
    return instance;
  }

  /// Adds services found by discovery. Ids taken in the meantime get a
  /// numbered suffix; nothing existing is changed.
  Future<void> addDiscovered(List<ServiceInstance> found) => _update((c) {
    final ids = c.instances.map((i) => i.id).toSet();
    final added = <ServiceInstance>[];
    for (final i in found) {
      var id = i.id;
      var n = 2;
      while (ids.contains(id)) {
        id = '${i.id}-${n++}';
      }
      ids.add(id);
      added.add(
        id == i.id ? i : ServiceInstance.fromJson({...i.toJson(), 'id': id})!,
      );
    }
    return c.copyWith(instances: [...c.instances, ...added]);
  });

  Future<ServiceInstance?> addCustom(String name) async {
    final current = await future;
    final instance = newCustomInstance(
      name,
      current.instances.map((i) => i.id),
    );
    if (instance == null) return null;
    await _update((c) => c.copyWith(instances: [...c.instances, instance]));
    return instance;
  }

  Future<void> updateInstance(ServiceInstance updated) => _update(
    (c) => c.copyWith(
      instances: [
        for (final i in c.instances) i.id == updated.id ? updated : i,
      ],
    ),
  );

  /// Removes a service and its stored credentials. The service itself is
  /// never touched.
  Future<void> removeInstance(String id) async {
    await ref.read(secretStoreProvider).deleteAll(id);
    await _removeInstanceConfig(id);
  }

  Future<void> _removeInstanceConfig(String id) => _update(
    (c) => c.copyWith(instances: c.instances.where((i) => i.id != id).toList()),
  );

  Future<void> setUrlSettings(UrlSettings settings) =>
      _update((c) => c.copyWith(url: settings));

  /// Records that the service was opened, for the "recent" list.
  Future<void> markOpened(String id, {DateTime? at}) async {
    final current = await future;
    final instance = current.instances.where((i) => i.id == id).firstOrNull;
    if (instance == null) return;
    await updateInstance(
      instance.copyWith(lastOpenedAt: (at ?? DateTime.now()).toUtc()),
    );
  }

  /// Export without secrets.
  Future<String> exportJson() async => exportConfig(await future);

  /// Merges an export. Throws [ConfigImportError] when invalid; nothing is
  /// changed in that case.
  Future<ImportResult> importJson(String source) async {
    final result = importConfig(source, await future);
    await _update((_) => result.config);
    await ref
        .read(timelineProvider.notifier)
        .record(EventKind.configImported, 'Configuration', result.summary);
    return result;
  }

  /// Adds a monitored host. The token goes to secure storage only.
  Future<MonitoredHost> addHost({
    required String name,
    required NetworkKind kind,
    required String url,
    required String token,
  }) async {
    final current = await future;
    final base = normalizeSlug(name).isEmpty ? 'host' : normalizeSlug(name);
    final ids = current.hosts.map((h) => h.id).toSet();
    var id = base;
    for (var n = 2; ids.contains(id); n++) {
      id = '$base-$n';
    }
    final host = MonitoredHost(id: id, name: name.trim(), kind: kind, url: url);
    await ref
        .read(secretStoreProvider)
        .write(id, MonitoredHost.tokenSecret, token);
    await _update((c) => c.copyWith(hosts: [...c.hosts, host]));
    return host;
  }

  /// Updates a host. Pass [token] only to replace the stored token.
  Future<void> updateHost(MonitoredHost host, {String? token}) async {
    if (token != null) {
      await ref
          .read(secretStoreProvider)
          .write(host.id, MonitoredHost.tokenSecret, token);
    }
    await _update(
      (c) => c.copyWith(
        hosts: [for (final h in c.hosts) h.id == host.id ? host : h],
      ),
    );
  }

  /// Removes a host, its stored token and its cached metrics.
  /// For paired hosts the agent is asked to revoke this phone's token first;
  /// returns false when that could not be confirmed (the host operator can
  /// still revoke it with `nexus-pulse-agent revoke`).
  Future<bool> removeHost(String id) async {
    final current = await future;
    final host = current.hosts.where((h) => h.id == id).firstOrNull;
    var revoked = true;
    if (host != null && host.isPaired) {
      final token = await ref
          .read(secretStoreProvider)
          .read(id, MonitoredHost.tokenSecret);
      final base = Uri.tryParse(host.url);
      revoked =
          token != null &&
          base != null &&
          await revokeSelf(ref.read(rawHttpClientProvider), base, token);
    }
    await ref.read(secretStoreProvider).deleteAll(id);
    await ref.read(metricsCacheProvider).delete(id);
    await _update(
      (c) => c.copyWith(hosts: c.hosts.where((h) => h.id != id).toList()),
    );
    if (host != null) {
      await ref
          .read(timelineProvider.notifier)
          .record(
            EventKind.hostRemoved,
            host.name,
            host.isPaired
                ? (revoked
                      ? 'revoked on the agent'
                      : 'agent not reached; revoke on the host')
                : '',
          );
    }
    return revoked;
  }

  /// Adds a host after a successful pairing. The token goes to secure storage.
  Future<MonitoredHost> addPairedHost({
    required PairingLink link,
    required PairingResult result,
    required NetworkKind kind,
    String? name,
  }) async {
    final current = await future;
    final display = (name ?? link.hostName).trim().isEmpty
        ? 'Host'
        : (name ?? link.hostName).trim();
    final base = normalizeSlug(display).isEmpty
        ? 'host'
        : normalizeSlug(display);
    final ids = current.hosts.map((h) => h.id).toSet();
    var id = base;
    for (var n = 2; ids.contains(id); n++) {
      id = '$base-$n';
    }
    final host = MonitoredHost(
      id: id,
      name: display,
      kind: kind,
      url: link.agentUrl.toString(),
      hostId: result.hostId,
      deviceId: result.deviceId,
      scopes: result.scopes,
    );
    await ref
        .read(secretStoreProvider)
        .write(id, MonitoredHost.tokenSecret, result.token);
    await _update((c) => c.copyWith(hosts: [...c.hosts, host]));
    await ref
        .read(timelineProvider.notifier)
        .record(
          EventKind.hostPaired,
          host.name,
          'scopes: ${result.scopes.map((s) => s.name).join(', ')}',
        );
    return host;
  }

  /// Switches profile. Also switches the dashboard layout when the profile
  /// names one. Credentials and pairings are not touched.
  ///
  /// [automatic] marks a switch made by automatic profile switching.
  Future<void> setActiveProfile(String id, {bool automatic = false}) async {
    await _update((c) {
      final profiles = c.profiles.select(id);
      // Choosing a profile by hand turns automatic switching off, so the
      // choice sticks.
      final auto = automatic
          ? c.autoProfile
          : c.autoProfile.copyWith(enabled: false);
      final layout = profiles.active.dashboardLayoutId;
      final dashboard =
          layout != null && c.dashboard.layouts.any((l) => l.id == layout)
          ? c.dashboard.select(layout)
          : c.dashboard;
      return c.copyWith(
        profiles: profiles,
        dashboard: dashboard,
        autoProfile: auto,
      );
    });
    final name = (await future).profiles.active.name;
    await ref
        .read(timelineProvider.notifier)
        .record(EventKind.profileSwitched, name, automatic ? 'Automatic' : '');
  }

  Future<void> setProfiles(ProfilePrefs prefs) =>
      _update((c) => c.copyWith(profiles: prefs));

  Future<void> setLock(LockPrefs prefs) =>
      _update((c) => c.copyWith(lock: prefs));

  Future<void> setAutoProfile(AutoProfilePrefs prefs) =>
      _update((c) => c.copyWith(autoProfile: prefs));

  Future<void> setDashboard(DashboardPrefs prefs) =>
      _update((c) => c.copyWith(dashboard: prefs));

  /// Throws [ProfileImportError] when the profile is invalid; nothing is
  /// changed in that case.
  Future<void> importProfile(String source) async {
    final profile = parseProfile(source);
    await _update((c) => c.copyWith(url: profile.applyTo(c.url)));
  }
}

/// Latest check result per exact URL. Changing a URL therefore resets its
/// state: a new or edited URL is never shown as verified until checked.
final healthChecksProvider =
    NotifierProvider<HealthChecks, Map<Uri, CheckRecord>>(HealthChecks.new);

final checkingProvider = NotifierProvider<Checking, Set<Uri>>(Checking.new);

class Checking extends Notifier<Set<Uri>> {
  @override
  Set<Uri> build() => const {};

  void set(Uri uri, {required bool active}) =>
      state = active ? {...state, uri} : ({...state}..remove(uri));
}

class HealthChecks extends Notifier<Map<Uri, CheckRecord>> {
  /// Last known up/down per service, for timeline transitions.
  final _serviceUp = <String, bool>{};

  @override
  Map<Uri, CheckRecord> build() => const {};

  /// Checks the Traefik route of every instance that has a checkable URL,
  /// a few at a time. Link-only services are skipped.
  /// Checks every service under the active profile, a few services at a
  /// time. For each service the profile's addresses are tried in order until
  /// one answers (controlled fallback); addresses the profile does not list
  /// are never contacted. Link-only services are skipped.
  Future<void> checkAll({int concurrency = 3}) async {
    final config = await ref.read(configProvider.future);
    final registry = ref.read(registryProvider);
    final resolver = ref.read(resolverProvider);
    final profile = config.profiles.active;
    final jobs = <(ServiceInstance, List<ResolvedUrl>, ProbeSpec)>[];
    for (final i in config.instances) {
      final def = registry.lookup(i.integrationSlug);
      if (def?.type == IntegrationType.link) continue;
      final candidates = profileCandidates(
        i,
        config.url,
        profile,
        integration: def,
        resolver: resolver,
      );
      if (candidates.isNotEmpty) {
        jobs.add((i, candidates, def?.healthCheck ?? const ProbeSpec()));
      }
    }
    var next = 0;
    Future<void> worker() async {
      while (next < jobs.length) {
        final (instance, candidates, spec) = jobs[next++];
        HealthResult? last;
        for (final url in candidates) {
          last = await check(url, spec);
          if (isUp(last)) break;
        }
        final up = isUp(last);
        await ref
            .read(timelineProvider.notifier)
            .add(
              transitionEvents(
                previous: _serviceUp[instance.id],
                now: up,
                at: ref.read(clockProvider)().toUtc(),
                subject: instance.displayName,
                downKind: EventKind.serviceDown,
                upKind: EventKind.serviceUp,
                detail: switch (last) {
                  Unavailable(:final reason) => reason,
                  _ => '',
                },
              ),
            );
        _serviceUp[instance.id] = up;
      }
    }

    await Future.wait([for (var w = 0; w < concurrency; w++) worker()]);
  }

  /// Runs an unauthenticated check. No credentials are sent, so a generated
  /// URL that points somewhere unexpected never receives secrets.
  Future<HealthResult> check(ResolvedUrl url, ProbeSpec spec) async {
    final checking = ref.read(checkingProvider.notifier)
      ..set(url.checkKey, active: true);
    try {
      final result = await probe(
        url.connectTo == null
            ? ref.read(httpClientProvider)
            : ReadOnlyClient(ref.read(viaClientProvider)(url.connectTo!)),
        url.uri,
        ProbeSpec(
          path: spec.path,
          expectJson: spec.expectJson,
          versionField: spec.versionField,
        ),
      );
      state = {
        ...state,
        url.checkKey: CheckRecord(result, ref.read(clockProvider)()),
      };
      return result;
    } finally {
      checking.set(url.checkKey, active: false);
    }
  }
}

/// Latest known state of each monitored host, keyed by host id.
final hostMetricsProvider =
    NotifierProvider<HostMetrics, Map<String, HostState>>(HostMetrics.new);

class HostMetrics extends Notifier<Map<String, HostState>> {
  final _hostUp = <String, bool>{};
  final _containers = <String, Map<String, String>>{};

  bool _cacheLoaded = false;

  @override
  Map<String, HostState> build() => const {};

  void _set(String id, HostState s) => state = {...state, id: s};

  /// Shows cached snapshots (marked as cached) before the first live fetch.
  Future<void> loadCache() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    final config = await ref.read(configProvider.future);
    final cache = ref.read(metricsCacheProvider);
    for (final h in config.hosts) {
      if (state.containsKey(h.id)) continue;
      final cached = await cache.load(h.id);
      if (cached != null) {
        _set(
          h.id,
          HostState(
            snapshot: cached.snapshot,
            fetchedAt: cached.fetchedAt,
            fromCache: true,
          ),
        );
      }
    }
  }

  Future<void> refreshAll() async {
    final config = await ref.read(configProvider.future);
    await Future.wait(config.hosts.map(refresh));
  }

  /// Clears data for a host, for example after removing it.
  void forget(String hostId) => state = {...state}..remove(hostId);

  /// Fetches one host. On failure the last snapshot is kept and the error is
  /// recorded, so the UI can show cached data as disconnected.
  Future<void> refresh(MonitoredHost host) async {
    final previous = state[host.id] ?? const HostState();
    if (previous.loading) return;
    _set(host.id, previous.copyWith(loading: true));
    final token = await ref
        .read(secretStoreProvider)
        .read(host.id, MonitoredHost.tokenSecret);
    final base = Uri.tryParse(host.url);
    final profile = (await ref.read(configProvider.future)).profiles.active;
    final AgentResult result;
    if (!profile.allowsKind(host.kind)) {
      result = AgentError(
        AgentErrorKind.notInProfile,
        '${host.kind.label} is not used in the ${profile.name} profile',
      );
    } else if (token == null) {
      result = const AgentError(
        AgentErrorKind.unauthorized,
        'No token saved for this host',
      );
    } else if (base == null || base.host.isEmpty) {
      result = const AgentError(
        AgentErrorKind.badResponse,
        'Invalid agent URL',
      );
    } else {
      final fetched = await fetchSnapshot(
        ref.read(httpClientProvider),
        base,
        token,
      );
      // A paired host's identity is pinned: refuse readings from any other.
      result = switch (fetched) {
        AgentOk(:final snapshot)
            when host.hostId != null && snapshot.hostId != host.hostId =>
          const AgentError(
            AgentErrorKind.identityMismatch,
            'A different host answered at this address. Its readings were '
            'not shown.',
          ),
        _ => fetched,
      };
    }
    final current = state[host.id] ?? previous;
    switch (result) {
      case AgentOk(:final snapshot):
        final now = ref.read(clockProvider)().toUtc();
        _set(host.id, HostState(snapshot: snapshot, fetchedAt: now));
        await ref.read(metricsCacheProvider).save(host.id, snapshot, now);
        final containers = {
          for (final c
              in snapshot.containers.valueOrNull ?? const <ContainerInfo>[])
            c.name: c.isStopped
                ? 'stopped'
                : (c.isUnhealthy || c.isRestarting)
                ? 'unhealthy'
                : 'ok',
        };
        await ref.read(timelineProvider.notifier).add([
          ...transitionEvents(
            previous: _hostUp[host.id],
            now: true,
            at: now,
            subject: host.name,
            downKind: EventKind.hostOffline,
            upKind: EventKind.hostOnline,
          ),
          ...containerEvents(
            previous: _containers[host.id] ?? const {},
            current: containers,
            at: now,
            hostName: host.name,
          ),
        ]);
        _hostUp[host.id] = true;
        _containers[host.id] = containers;
      case final AgentError error:
        _set(host.id, current.copyWith(error: error, loading: false));
        if (error.kind != AgentErrorKind.notInProfile) {
          await ref
              .read(timelineProvider.notifier)
              .add(
                transitionEvents(
                  previous: _hostUp[host.id],
                  now: false,
                  at: ref.read(clockProvider)().toUtc(),
                  subject: host.name,
                  downKind: EventKind.hostOffline,
                  upKind: EventKind.hostOnline,
                  detail: error.message,
                ),
              );
          _hostUp[host.id] = false;
        }
    }
  }
}

/// Latest integration report per instance id.
final integrationReportsProvider =
    NotifierProvider<IntegrationReports, Map<String, IntegrationRun>>(
      IntegrationReports.new,
    );

final integrationLoadingProvider =
    NotifierProvider<IntegrationLoading, Set<String>>(IntegrationLoading.new);

class IntegrationLoading extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void set(String id, {required bool active}) =>
      state = active ? {...state, id} : ({...state}..remove(id));
}

class IntegrationReports extends Notifier<Map<String, IntegrationRun>> {
  @override
  Map<String, IntegrationRun> build() => const {};

  Future<Map<String, String>> _secrets(
    ServiceInstance instance,
    IntegrationAdapter adapter,
  ) async {
    final store = ref.read(secretStoreProvider);
    return {
      for (final f in adapter.credentials)
        f.name: ?await store.read(instance.id, f.name),
    };
  }

  /// Saves credentials for an instance. Empty values remove nothing; use
  /// [clearCredentials] to forget them.
  Future<void> saveCredentials(
    String instanceId,
    Map<String, String> values,
  ) async {
    final store = ref.read(secretStoreProvider);
    for (final e in values.entries) {
      if (e.value.isNotEmpty) await store.write(instanceId, e.key, e.value);
    }
  }

  Future<void> clearCredentials(String instanceId) async {
    await ref.read(secretStoreProvider).deleteAll(instanceId);
    state = {...state}..remove(instanceId);
  }

  /// Names of credentials currently stored (values are never returned).
  Future<Set<String>> storedCredentialNames(ServiceInstance instance) async {
    final adapter = adapterFor(instance.integrationSlug);
    if (adapter == null) return const {};
    return (await _secrets(instance, adapter)).keys.toSet();
  }

  Future<IntegrationRun?> fetch(ServiceInstance instance) async {
    final adapter = adapterFor(instance.integrationSlug);
    if (adapter == null) return null;
    final loading = ref.read(integrationLoadingProvider.notifier);
    if (ref.read(integrationLoadingProvider).contains(instance.id)) return null;
    loading.set(instance.id, active: true);
    try {
      final config = await ref.read(configProvider.future);
      final run = await runIntegration(
        adapter: adapter,
        instance: instance,
        settings: config.url,
        secrets: await _secrets(instance, adapter),
        checks: ref.read(healthChecksProvider),
        rawClient: ref.read(rawHttpClientProvider),
        clock: ref.read(clockProvider),
        integration: ref
            .read(registryProvider)
            .lookup(instance.integrationSlug),
        resolver: ref.read(resolverProvider),
        order: config.profiles.active.order,
        viaClient: ref.read(viaClientProvider),
      );
      state = {...state, instance.id: run};
      return run;
    } finally {
      loading.set(instance.id, active: false);
    }
  }

  /// Fetches every instance whose adapter has the credentials it requires.
  Future<void> fetchAll() async {
    final config = await ref.read(configProvider.future);
    for (final i in config.instances) {
      final adapter = adapterFor(i.integrationSlug);
      if (adapter == null) continue;
      final have = (await _secrets(i, adapter)).keys.toSet();
      if (!adapter.requiredCredentials.every(have.contains)) continue;
      await fetch(i);
    }
  }
}

/// Services found in the Traefik labels of containers reported by paired
/// agents. Read-only suggestions; see [discoverServices].
final discoveredServicesProvider = Provider<List<DiscoveredService>>((ref) {
  final config = ref.watch(configProvider).value;
  if (config == null) return const [];
  final states = ref.watch(hostMetricsProvider);
  return discoverServices(
    containersByHost: {
      for (final h in config.hosts)
        h.name: ?states[h.id]?.snapshot?.containers.valueOrNull,
    },
    instances: config.instances,
    settings: config.url,
    registry: ref.watch(registryProvider),
    resolver: ref.watch(resolverProvider),
  );
});

/// Address and token for talking to a monitored host's agent, applying the
/// same rules as the snapshot: the active profile must allow the host's
/// network, and nothing is sent while its identity does not match.
/// Throws an [AgentError].
Future<(MonitoredHost, Uri, String)> _agentAccess(
  Ref ref,
  String hostId,
) async {
  final config = await ref.read(configProvider.future);
  final host = config.hosts.where((h) => h.id == hostId).firstOrNull;
  if (host == null) {
    throw const AgentError(AgentErrorKind.badResponse, 'Unknown host');
  }
  if (!config.profiles.active.allowsKind(host.kind)) {
    throw AgentError(
      AgentErrorKind.notInProfile,
      '${host.kind.label} is not used in the '
      '${config.profiles.active.name} profile',
    );
  }
  final error = ref.read(hostMetricsProvider)[hostId]?.error;
  if (error?.kind == AgentErrorKind.identityMismatch) throw error!;
  final token = await ref
      .read(secretStoreProvider)
      .read(host.id, MonitoredHost.tokenSecret);
  final base = Uri.tryParse(host.url);
  if (token == null || base == null || base.host.isEmpty) {
    throw const AgentError(
      AgentErrorKind.unauthorized,
      'No token or address for this host',
    );
  }
  return (host, base, token);
}

/// History of a monitored host for a window (`1h`, `6h` or `24h`).
/// Fails with an [AgentError].
final hostHistoryProvider = FutureProvider.autoDispose
    .family<HostHistory, (String, String)>((ref, args) async {
      final (hostId, window) = args;
      final (_, base, token) = await _agentAccess(ref, hostId);
      final result = await fetchHistory(
        ref.read(httpClientProvider),
        base,
        token,
        window,
      );
      if (result case final HostHistory history) return history;
      throw result as AgentError;
    });

/// Alerts of one host as last fetched.
class HostAlerts {
  const HostAlerts({this.report, this.error, this.fetchedAt});
  final AlertsReport? report;
  final AgentError? error;
  final DateTime? fetchedAt;
}

/// Alerts evaluated by each host's agent. The agent decides and notifies
/// through ntfy; the app only reads them and, with the alerts permission,
/// edits the rules.
class AlertsController extends Notifier<Map<String, HostAlerts>> {
  @override
  Map<String, HostAlerts> build() => const {};

  Future<void> refreshAll() async {
    final config = await ref.read(configProvider.future);
    await Future.wait(config.hosts.map((h) => refresh(h.id)));
  }

  Future<void> refresh(String hostId) async {
    final previous = state[hostId];
    Object result;
    try {
      final (_, base, token) = await _agentAccess(ref, hostId);
      result = await fetchAlerts(ref.read(httpClientProvider), base, token);
    } on AgentError catch (e) {
      result = e;
    }
    state = {
      ...state,
      hostId: switch (result) {
        final AlertsReport r => HostAlerts(
          report: r,
          fetchedAt: ref.read(clockProvider)(),
        ),
        // Keep the last report, marked with the error.
        _ => HostAlerts(
          report: previous?.report,
          error: result as AgentError,
          fetchedAt: previous?.fetchedAt,
        ),
      },
    };
  }

  /// Saves rules on the agent. Returns an error message, or null.
  Future<String?> saveRules(String hostId, AlertRules rules) async {
    try {
      final (_, base, token) = await _agentAccess(ref, hostId);
      final result = await putAlertRules(
        ref.read(rawHttpClientProvider),
        base,
        token,
        rules,
      );
      if (result case final AgentError e) return e.message;
      state = {
        ...state,
        hostId: HostAlerts(
          report: result as AlertsReport,
          fetchedAt: ref.read(clockProvider)(),
        ),
      };
      return null;
    } on AgentError catch (e) {
      return e.message;
    }
  }

  /// Asks the agent to send a test notification. Returns an error message,
  /// or null.
  Future<String?> sendTest(String hostId) async {
    try {
      final (_, base, token) = await _agentAccess(ref, hostId);
      final error = await sendTestAlert(
        ref.read(rawHttpClientProvider),
        base,
        token,
      );
      await refresh(hostId);
      return error?.message;
    } on AgentError catch (e) {
      return e.message;
    }
  }
}

final alertsProvider =
    NotifierProvider<AlertsController, Map<String, HostAlerts>>(
      AlertsController.new,
    );
