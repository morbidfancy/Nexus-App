/// Normalizes a service name into a slug that is also a valid DNS label:
/// lowercase letters, digits and single hyphens, at most 63 characters, no
/// leading or trailing hyphen. Returns an empty string when nothing usable
/// remains.
String normalizeSlug(String input) {
  var s = input.trim().toLowerCase();
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
  s = s.replaceAll(RegExp(r'-+'), '-');
  s = s.replaceAll(RegExp(r'^-|-$'), '');
  if (s.length > 63) s = s.substring(0, 63).replaceAll(RegExp(r'-$'), '');
  return s;
}

final _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// True when [value] is a single valid lowercase DNS label.
bool isValidDnsLabel(String value) => _label.hasMatch(value);

/// True when [value] is a valid lowercase hostname made of DNS labels, with at
/// least two labels (for example `example.com`).
bool isValidDomain(String value) {
  if (value.length > 253) return false;
  final labels = value.split('.');
  return labels.length >= 2 && labels.every(isValidDnsLabel);
}

/// True when [value] is one or more dot-separated DNS labels (a subdomain such
/// as `photos` or `media.photos`).
bool isValidSubdomain(String value) =>
    value.isNotEmpty && value.split('.').every(isValidDnsLabel);
