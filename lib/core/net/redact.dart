const _sensitiveKey =
    r'(api[-_]?key|apikey|token|key|password|passwd|secret|auth|session|sid|cookie)';

final _sensitiveName = RegExp('^$_sensitiveKey\$', caseSensitive: false);
final _sensitiveHeader = RegExp(
  r'^(authorization|cookie|set-cookie|proxy-authorization|x-api-key|x-api-token|x-auth-token)$',
  caseSensitive: false,
);

/// Returns [uri] as a string with credentials and sensitive query values
/// replaced, safe for logs and error messages.
String redactUri(Uri uri) {
  final safe = uri.replace(
    userInfo: uri.userInfo.isEmpty ? null : '***',
    queryParameters: uri.hasQuery
        ? {
            for (final e in uri.queryParametersAll.entries)
              e.key: _sensitiveName.hasMatch(e.key)
                  ? List.filled(e.value.length, '***')
                  : e.value,
          }
        : null,
  );
  // Uri.replace with an empty map leaves a dangling "?".
  return uri.hasQuery
      ? safe.toString()
      : safe.toString().replaceFirst(RegExp(r'\?$'), '');
}

/// Returns a copy of [headers] with sensitive values masked.
Map<String, String> redactHeaders(Map<String, String> headers) => {
  for (final e in headers.entries)
    e.key: _sensitiveHeader.hasMatch(e.key) ? '***' : e.value,
};
