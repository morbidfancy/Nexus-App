import 'dart:convert';

import '../domain/slug.dart';
import '../domain/url_settings.dart';

const profileFormat = 'nexus-pulse-profile';
const profileVersion = 1;

class ProfileImportError implements Exception {
  ProfileImportError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A deployment profile: URL defaults for one environment, kept outside the
/// public app repository and imported at runtime.
///
/// ```json
/// {
///   "format": "nexus-pulse-profile",
///   "version": 1,
///   "url": {
///     "baseDomain": "example.com",
///     "protocol": "https",
///     "defaultPath": "/",
///     "subdomainOverrides": {"immich": "photos"}
///   }
/// }
/// ```
class Profile {
  const Profile({
    required this.baseDomain,
    this.protocol,
    this.defaultPath,
    this.subdomainOverrides = const {},
  });

  final String? baseDomain;
  final String? protocol;
  final String? defaultPath;
  final Map<String, String> subdomainOverrides;

  /// Applies the profile to global settings only. Values configured on
  /// individual instances always take precedence in the resolver and are
  /// never modified by an import.
  UrlSettings applyTo(UrlSettings current) => current.copyWith(
    baseDomain: baseDomain,
    protocol: protocol,
    defaultPath: defaultPath,
    subdomainOverrides: {...current.subdomainOverrides, ...subdomainOverrides},
  );
}

/// Parses and strictly validates a profile. Rejects anything unexpected rather
/// than guessing.
Profile parseProfile(String source) {
  final Object? json;
  try {
    json = jsonDecode(source);
  } on FormatException {
    throw ProfileImportError('Not valid JSON');
  }
  if (json is! Map) throw ProfileImportError('Profile must be a JSON object');
  if (json['format'] != profileFormat) {
    throw ProfileImportError('Not a Nexus Pulse profile ("format" is missing)');
  }
  final version = json['version'];
  if (version is! int || version > profileVersion) {
    throw ProfileImportError(
      'Unsupported profile version $version. Update the app.',
    );
  }
  final url = json['url'];
  if (url is! Map) throw ProfileImportError('Missing "url" section');

  final base = url['baseDomain'];
  if (base != null && (base is! String || !isValidDomain(base))) {
    throw ProfileImportError('baseDomain must be a domain such as example.com');
  }
  final protocol = url['protocol'];
  if (protocol != null && protocol != 'https' && protocol != 'http') {
    throw ProfileImportError('protocol must be "https" or "http"');
  }
  final path = url['defaultPath'];
  if (path != null && (path is! String || !path.startsWith('/'))) {
    throw ProfileImportError('defaultPath must start with "/"');
  }
  final overrides = <String, String>{};
  final rawOverrides = url['subdomainOverrides'];
  if (rawOverrides != null) {
    if (rawOverrides is! Map) {
      throw ProfileImportError('subdomainOverrides must be an object');
    }
    for (final e in rawOverrides.entries) {
      final key = e.key;
      final value = e.value;
      if (key is! String || normalizeSlug(key) != key) {
        throw ProfileImportError('Invalid service slug "$key"');
      }
      if (value is! String || !isValidSubdomain(value)) {
        throw ProfileImportError('Invalid subdomain for "$key"');
      }
      overrides[key] = value;
    }
  }
  return Profile(
    baseDomain: base as String?,
    protocol: protocol as String?,
    defaultPath: path as String?,
    subdomainOverrides: overrides,
  );
}
