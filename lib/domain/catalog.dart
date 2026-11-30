import 'integration.dart';
import 'service_instance.dart';
import 'url_resolver.dart';
import 'url_settings.dart';

/// Category label shown for an instance: the user's custom category, else the
/// integration's category, else "Other".
String effectiveCategory(
  ServiceInstance instance,
  IntegrationDefinition? integration,
) =>
    instance.category ??
    integration?.category.label ??
    IntegrationCategory.other.label;

/// Every category name in use, built-in labels first, then custom ones.
List<String> knownCategories(Iterable<ServiceInstance> instances) {
  final builtIn = [for (final c in IntegrationCategory.values) c.label];
  final custom = {
    for (final i in instances)
      if (i.category != null && !builtIn.contains(i.category)) i.category!,
  }.toList()..sort();
  return [...builtIn, ...custom];
}

/// Most recently opened instances, newest first.
List<ServiceInstance> recentInstances(
  Iterable<ServiceInstance> instances, {
  int limit = 5,
}) {
  final opened = instances.where((i) => i.lastOpenedAt != null).toList()
    ..sort((a, b) => b.lastOpenedAt!.compareTo(a.lastOpenedAt!));
  return opened.take(limit).toList();
}

/// Filters for the integration catalog.
class CatalogFilter {
  const CatalogFilter({
    this.query = '',
    this.categories = const {},
    this.types = const {},
    this.onlyAdded = false,
  });

  final String query;

  /// Empty means all categories.
  final Set<IntegrationCategory> categories;

  /// Empty means all support levels.
  final Set<IntegrationType> types;
  final bool onlyAdded;

  bool get isActive =>
      query.trim().isNotEmpty ||
      categories.isNotEmpty ||
      types.isNotEmpty ||
      onlyAdded;

  CatalogFilter copyWith({
    String? query,
    Set<IntegrationCategory>? categories,
    Set<IntegrationType>? types,
    bool? onlyAdded,
  }) => CatalogFilter(
    query: query ?? this.query,
    categories: categories ?? this.categories,
    types: types ?? this.types,
    onlyAdded: onlyAdded ?? this.onlyAdded,
  );

  bool matches(IntegrationDefinition def, {required int addedCount}) {
    final q = query.trim().toLowerCase();
    if (q.isNotEmpty &&
        !def.name.toLowerCase().contains(q) &&
        !def.slug.contains(q) &&
        !def.description.toLowerCase().contains(q)) {
      return false;
    }
    if (categories.isNotEmpty && !categories.contains(def.category)) {
      return false;
    }
    if (types.isNotEmpty && !types.contains(def.type)) return false;
    if (onlyAdded && addedCount == 0) return false;
    return true;
  }
}

/// Why two instances look like the same service.
class Duplicate {
  const Duplicate(this.other, this.reason);
  final ServiceInstance other;
  final String reason;
}

/// Finds existing instances that look like duplicates of [candidate]:
/// - the same integration resolving to the same Traefik route, or
/// - any explicitly configured URL (override, direct address, private
///   endpoint) that matches one configured on another instance.
///
/// Only explicit URLs are compared across integrations, so two different
/// services are never flagged just because both are unconfigured. Callers
/// pass the instances to compare against; [candidate] itself is ignored.
List<Duplicate> findDuplicates(
  ServiceInstance candidate,
  Iterable<ServiceInstance> existing,
  UrlSettings settings, {
  UrlResolver resolver = const UrlResolver(),
}) {
  final candidateRoute = resolver.resolve(
    candidate,
    settings,
    const TraefikRoute(),
  );
  final candidateExplicit = _explicitUrls(candidate);
  final out = <Duplicate>[];
  for (final other in existing) {
    if (identical(other, candidate)) continue;
    if (other.integrationSlug == candidate.integrationSlug &&
        candidateRoute is ResolvedUrl) {
      final otherRoute = resolver.resolve(
        other,
        settings,
        const TraefikRoute(),
      );
      if (otherRoute is ResolvedUrl && otherRoute.uri == candidateRoute.uri) {
        out.add(Duplicate(other, 'Same address: ${candidateRoute.uri}'));
        continue;
      }
    }
    final shared = candidateExplicit.intersection(_explicitUrls(other));
    if (shared.isNotEmpty) {
      out.add(Duplicate(other, 'Shares ${shared.first}'));
    }
  }
  return out;
}

Set<String> _explicitUrls(ServiceInstance i) => {
  if (i.urlOverride case final u?) _canonical(u),
  if (i.direct case final d?) _canonical('${d.scheme}://${d.host}:${d.port}'),
  for (final e in i.privateEndpoints) _canonical(e.url),
};

String _canonical(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return url.trim().toLowerCase();
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  return uri
      .replace(
        scheme: uri.scheme.toLowerCase(),
        host: uri.host.toLowerCase(),
        path: path,
      )
      .toString();
}
