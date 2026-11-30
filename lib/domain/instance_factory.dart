import 'integration.dart';
import 'service_instance.dart';
import 'slug.dart';

/// Integration slug used for services the user adds by name that have no
/// registered integration.
const customIntegrationSlug = 'custom';

String _uniqueId(String slug, Iterable<String> existingIds) {
  final taken = existingIds.toSet();
  if (!taken.contains(slug)) return slug;
  var n = 2;
  while (taken.contains('$slug-$n')) {
    n++;
  }
  return '$slug-$n';
}

/// A new instance of a registered integration, with nothing configured: its
/// Traefik URL is generated from the slug until the user configures more.
ServiceInstance newInstanceOf(
  IntegrationDefinition integration,
  Iterable<String> existingIds,
) {
  final slug = normalizeSlug(integration.slug);
  return ServiceInstance(
    id: _uniqueId(slug, existingIds),
    integrationSlug: integration.slug,
    displayName: integration.name,
    slug: slug,
  );
}

/// A new instance of a service the catalog does not know, named by the user.
/// Returns null when the name yields no usable slug.
ServiceInstance? newCustomInstance(String name, Iterable<String> existingIds) {
  final slug = normalizeSlug(name);
  if (slug.isEmpty) return null;
  return ServiceInstance(
    id: _uniqueId(slug, existingIds),
    integrationSlug: customIntegrationSlug,
    displayName: name.trim(),
    slug: slug,
  );
}
