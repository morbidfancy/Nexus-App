import '../core/health/probe.dart';

enum IntegrationCategory {
  containers('Containers'),
  media('Media'),
  infrastructure('Infrastructure'),
  connectivity('Connectivity'),
  monitoring('Monitoring'),
  files('Files and personal'),
  other('Other');

  const IntegrationCategory(this.label);
  final String label;
}

/// How deeply Nexus Pulse supports a service.
enum IntegrationType {
  /// A status/version check against a known API endpoint.
  api('API check'),

  /// Placeholder: only checks that the address answers.
  reachability('Reachability only'),

  /// Launch button only; no checks (for services without an HTTP endpoint).
  link('Link only');

  const IntegrationType(this.label);
  final String label;
}

enum AuthMethod {
  none,
  apiKeyHeader,
  apiKeyQuery,
  sessionLogin,
  subsonicToken,
  oidc,
  unknown,
}

/// Static description of a kind of service. Pure data: a registry of these
/// drives the catalog, so screens never hardcode individual integrations.
class IntegrationDefinition {
  const IntegrationDefinition({
    required this.slug,
    required this.name,
    required this.category,
    required this.description,
    required this.type,
    this.auth = AuthMethod.unknown,
    this.healthCheck,
    this.icon = 'apps',
    this.hasWebUi = true,
  });

  /// Stable id and default subdomain.
  final String slug;
  final String name;
  final IntegrationCategory category;
  final String description;
  final IntegrationType type;
  final AuthMethod auth;

  /// Unauthenticated check used to verify an endpoint. Null for link-only.
  final ProbeSpec? healthCheck;

  /// Material icon name; resolved by the UI.
  final String icon;

  /// False for services with no browser UI (for example WireGuard), which get
  /// no generated Traefik URL.
  final bool hasWebUi;
}

class DuplicateIntegration implements Exception {
  DuplicateIntegration(this.slug);
  final String slug;
  @override
  String toString() => 'An integration with slug "$slug" is already registered';
}

/// Registry of integration definitions. New integrations register here and
/// appear everywhere without changes to individual screens.
class IntegrationRegistry {
  IntegrationRegistry([Iterable<IntegrationDefinition> initial = const []]) {
    initial.forEach(register);
  }

  final _bySlug = <String, IntegrationDefinition>{};

  void register(IntegrationDefinition def) {
    if (_bySlug.containsKey(def.slug)) throw DuplicateIntegration(def.slug);
    _bySlug[def.slug] = def;
  }

  IntegrationDefinition? lookup(String slug) => _bySlug[slug];

  List<IntegrationDefinition> get all =>
      _bySlug.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  Map<IntegrationCategory, List<IntegrationDefinition>> byCategory() {
    final out = <IntegrationCategory, List<IntegrationDefinition>>{};
    for (final def in all) {
      (out[def.category] ??= []).add(def);
    }
    return Map.fromEntries(
      IntegrationCategory.values
          .where(out.containsKey)
          .map((c) => MapEntry(c, out[c]!)),
    );
  }
}
