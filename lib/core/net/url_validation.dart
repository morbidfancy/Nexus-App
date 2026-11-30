/// Result of validating a user-entered service URL.
sealed class UrlValidation {
  const UrlValidation();
}

class UrlOk extends UrlValidation {
  const UrlOk();
}

class UrlInvalid extends UrlValidation {
  const UrlInvalid(this.message);
  final String message;
}

class UrlWarning extends UrlValidation {
  const UrlWarning(this.message);
  final String message;
}

/// Validates a URL before it is saved. Empty input is allowed (not configured).
///
/// Only `http` and `https` are accepted. Plain `http` on an endpoint that may
/// be reachable from the internet is a warning, since credentials would travel
/// in cleartext.
UrlValidation validateServiceUrl(String raw, {required bool mayBePublic}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const UrlOk();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) return const UrlInvalid('Not a valid URL');
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return UrlInvalid(
      'URL scheme ${uri.scheme}: is not allowed. Use http:// or https://.',
    );
  }
  if (uri.host.isEmpty) return const UrlInvalid('URL has no host');
  if (mayBePublic && uri.scheme == 'http') {
    return const UrlWarning(
      'This URL uses http:// — credentials would be sent in cleartext. '
      'Prefer https://.',
    );
  }
  return const UrlOk();
}

/// Adds `http://` when the user typed only `host:port`, and drops trailing
/// slashes.
String normalizeServiceUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final hasScheme = RegExp(
    r'^[a-z][a-z0-9+.-]*://',
    caseSensitive: false,
  ).hasMatch(trimmed);
  final withScheme = hasScheme ? trimmed : 'http://$trimmed';
  return withScheme.replaceFirst(RegExp(r'/+$'), '');
}
