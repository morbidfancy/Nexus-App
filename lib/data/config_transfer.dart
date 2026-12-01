import 'dart:convert';

import '../domain/catalog.dart';
import '../domain/service_instance.dart';
import '../domain/url_settings.dart';
import 'app_config.dart';
import 'config_codec.dart';

const exportFormat = 'nexus-pulse-config';
const exportVersion = 1;

class ConfigImportError implements Exception {
  ConfigImportError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Serializes the configuration for backup or transfer. Secrets are stored
/// separately in secure storage and are never part of an export.
String exportConfig(AppConfig config, {DateTime? now}) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': exportFormat,
      'version': exportVersion,
      'exportedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'config': encodeConfig(config),
    });

class SkippedInstance {
  const SkippedInstance(this.instance, this.reason);
  final ServiceInstance instance;
  final String reason;
}

/// Result of merging an export into the current configuration.
class ImportResult {
  const ImportResult({
    required this.config,
    required this.added,
    required this.skipped,
    required this.settingsFilled,
  });

  final AppConfig config;
  final List<ServiceInstance> added;
  final List<SkippedInstance> skipped;

  /// Names of global settings that were empty and taken from the import.
  final List<String> settingsFilled;

  String get summary {
    final parts = [
      '${added.length} added',
      if (skipped.isNotEmpty) '${skipped.length} skipped as duplicates',
      if (settingsFilled.isNotEmpty) 'filled ${settingsFilled.join(', ')}',
    ];
    return parts.join(' · ');
  }
}

/// Merges an exported configuration into [current]. Nothing already
/// configured is overwritten:
/// - instances that duplicate an existing one are skipped and reported;
/// - an imported id that is already taken gets a new id;
/// - global settings are only filled where the current value is unset, and
///   imported subdomain overrides never replace existing ones.
ImportResult importConfig(String source, AppConfig current) {
  final Object? json;
  try {
    json = jsonDecode(source);
  } on FormatException {
    throw ConfigImportError('Not valid JSON');
  }
  if (json is! Map || json['format'] != exportFormat) {
    throw ConfigImportError('Not a Nexus Pulse configuration export');
  }
  final version = json['version'];
  if (version is! int || version > exportVersion) {
    throw ConfigImportError('Export version $version is newer than this app');
  }
  final AppConfig incoming;
  try {
    incoming = decodeConfig(json['config']);
  } on UnsupportedConfigVersion catch (e) {
    throw ConfigImportError(e.toString());
  }

  final instances = [...current.instances];
  final added = <ServiceInstance>[];
  final skipped = <SkippedInstance>[];
  for (final candidate in incoming.instances) {
    final dupes = findDuplicates(
      candidate,
      instances,
      _merged(current.url, incoming.url),
    );
    if (dupes.isNotEmpty) {
      skipped.add(
        SkippedInstance(
          candidate,
          '${dupes.first.reason} (${dupes.first.other.displayName})',
        ),
      );
      continue;
    }
    final ids = instances.map((i) => i.id).toSet();
    var id = candidate.id;
    for (var n = 2; ids.contains(id); n++) {
      id = '${candidate.id}-$n';
    }
    final toAdd = id == candidate.id ? candidate : _withId(candidate, id);
    instances.add(toAdd);
    added.add(toAdd);
  }

  final filled = <String>[];
  final cur = current.url;
  final inc = incoming.url;
  if (cur.baseDomain == null && inc.baseDomain != null) {
    filled.add('base domain');
  }
  final newOverrides = {
    for (final e in inc.subdomainOverrides.entries)
      if (!cur.subdomainOverrides.containsKey(e.key)) e.key: e.value,
  };
  if (newOverrides.isNotEmpty) {
    filled.add('${newOverrides.length} subdomain overrides');
  }

  return ImportResult(
    // Start from the current config so dashboard layouts and monitored hosts
    // are kept. Hosts are not imported: their tokens are never exported.
    config: current.copyWith(
      url: cur.copyWith(
        baseDomain: cur.baseDomain ?? inc.baseDomain,
        subdomainOverrides: {...cur.subdomainOverrides, ...newOverrides},
      ),
      instances: instances,
    ),
    added: added,
    skipped: skipped,
    settingsFilled: filled,
  );
}

UrlSettings _merged(UrlSettings current, UrlSettings incoming) =>
    current.copyWith(baseDomain: current.baseDomain ?? incoming.baseDomain);

ServiceInstance _withId(ServiceInstance i, String id) =>
    ServiceInstance.fromJson({...i.toJson(), 'id': id})!;
