import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/net/url_validation.dart';

void main() {
  group('validateServiceUrl', () {
    test('allows empty', () {
      expect(validateServiceUrl('  ', mayBePublic: true), isA<UrlOk>());
    });
    test('accepts http on a private endpoint', () {
      expect(
        validateServiceUrl('http://192.168.1.10:7878', mayBePublic: false),
        isA<UrlOk>(),
      );
    });
    test('warns on http when the endpoint may be public', () {
      expect(
        validateServiceUrl('http://radarr.example.com', mayBePublic: true),
        isA<UrlWarning>(),
      );
    });
    test('accepts https', () {
      expect(
        validateServiceUrl('https://radarr.example.com', mayBePublic: true),
        isA<UrlOk>(),
      );
    });
    for (final bad in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'ftp://host',
    ]) {
      test('rejects $bad', () {
        expect(validateServiceUrl(bad, mayBePublic: false), isA<UrlInvalid>());
      });
    }
    test('rejects garbage', () {
      expect(
        validateServiceUrl('not a url', mayBePublic: false),
        isA<UrlInvalid>(),
      );
    });
  });

  group('normalizeServiceUrl', () {
    test('adds http://', () {
      expect(normalizeServiceUrl('10.0.0.2:8080'), 'http://10.0.0.2:8080');
    });
    test('keeps https and trims slashes', () {
      expect(
        normalizeServiceUrl(' https://x.io/radarr/ '),
        'https://x.io/radarr',
      );
    });
    test('keeps empty', () => expect(normalizeServiceUrl(''), ''));
  });
}
