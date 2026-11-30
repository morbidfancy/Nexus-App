import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/builtin_integrations.dart';
import 'package:nexus_pulse/domain/integration.dart';
import 'package:nexus_pulse/domain/slug.dart';

void main() {
  final registry = IntegrationRegistry(builtinIntegrations);

  test('every built-in integration has a normalized, unique slug', () {
    for (final def in builtinIntegrations) {
      expect(normalizeSlug(def.slug), def.slug, reason: def.name);
    }
    expect(registry.all.length, builtinIntegrations.length);
  });

  test('API integrations declare a check; link-only ones do not', () {
    for (final def in builtinIntegrations) {
      switch (def.type) {
        case IntegrationType.api:
        case IntegrationType.reachability:
          expect(def.healthCheck, isNotNull, reason: def.name);
        case IntegrationType.link:
          expect(def.healthCheck, isNull, reason: def.name);
      }
    }
  });

  test('Plex and Portainer are not built in; Dockhand is', () {
    expect(registry.lookup('plex'), isNull);
    expect(registry.lookup('portainer'), isNull);
    expect(registry.lookup('dockhand'), isNotNull);
  });

  test('new integrations register dynamically; duplicates are refused', () {
    final r = IntegrationRegistry(builtinIntegrations)
      ..register(
        const IntegrationDefinition(
          slug: 'gotify',
          name: 'Gotify',
          category: IntegrationCategory.other,
          description: 'Notifications',
          type: IntegrationType.link,
        ),
      );
    expect(r.lookup('gotify'), isNotNull);
    expect(r.byCategory()[IntegrationCategory.other], isNotEmpty);
    expect(
      () => r.register(builtinIntegrations.first),
      throwsA(isA<DuplicateIntegration>()),
    );
  });
}
