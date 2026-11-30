import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/health/health_result.dart';
import '../core/health/probe.dart';
import '../core/net/read_only_client.dart';
import '../data/app_config.dart';
import '../data/config_repository.dart';
import '../data/config_transfer.dart';
import '../data/profile_import.dart';
import '../domain/builtin_integrations.dart';
import '../domain/dashboard.dart';
import '../domain/freshness.dart';
import '../domain/instance_factory.dart';
import '../domain/integration.dart';
import '../domain/service_instance.dart';
import '../domain/url_resolver.dart';
import '../domain/url_settings.dart';

/// Overridden in `main` (and in tests) with a real store.
final configRepositoryProvider = Provider<ConfigRepository>(
  (ref) => throw UnimplementedError('configRepositoryProvider not overridden'),
);

final registryProvider = Provider<IntegrationRegistry>(
  (ref) => IntegrationRegistry(builtinIntegrations),
);

final resolverProvider = Provider<UrlResolver>((ref) => const UrlResolver());

/// Injectable clock for freshness calculations and tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The only HTTP client the app uses. It refuses anything but GET/HEAD.
final httpClientProvider = Provider<http.Client>((ref) {
  final client = ReadOnlyClient(http.Client());
  ref.onDispose(client.close);
  return client;
});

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

  Future<void> removeInstance(String id) => _update(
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
    return result;
  }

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
  @override
  Map<Uri, CheckRecord> build() => const {};

  /// Checks the Traefik route of every instance that has a checkable URL,
  /// a few at a time. Link-only services are skipped.
  Future<void> checkAll({int concurrency = 3}) async {
    final config = await ref.read(configProvider.future);
    final registry = ref.read(registryProvider);
    final resolver = ref.read(resolverProvider);
    final jobs = <(ResolvedUrl, ProbeSpec)>[];
    for (final i in config.instances) {
      final def = registry.lookup(i.integrationSlug);
      if (def?.type == IntegrationType.link) continue;
      final r = resolver.resolve(
        i,
        config.url,
        const TraefikRoute(),
        integration: def,
      );
      if (r is ResolvedUrl) {
        jobs.add((r, def?.healthCheck ?? const ProbeSpec()));
      }
    }
    var next = 0;
    Future<void> worker() async {
      while (next < jobs.length) {
        final (url, spec) = jobs[next++];
        await check(url, spec);
      }
    }

    await Future.wait([for (var w = 0; w < concurrency; w++) worker()]);
  }

  /// Runs an unauthenticated check. No credentials are sent, so a generated
  /// URL that points somewhere unexpected never receives secrets.
  Future<HealthResult> check(ResolvedUrl url, ProbeSpec spec) async {
    final checking = ref.read(checkingProvider.notifier)
      ..set(url.uri, active: true);
    try {
      final result = await probe(
        ref.read(httpClientProvider),
        url.uri,
        ProbeSpec(
          path: spec.path,
          expectJson: spec.expectJson,
          versionField: spec.versionField,
        ),
      );
      state = {
        ...state,
        url.uri: CheckRecord(result, ref.read(clockProvider)()),
      };
      return result;
    } finally {
      checking.set(url.uri, active: false);
    }
  }
}
