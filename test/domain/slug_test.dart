import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/slug.dart';

void main() {
  test('normalizes names into DNS-safe slugs', () {
    expect(normalizeSlug('QUI'), 'qui');
    expect(normalizeSlug('Uptime Kuma'), 'uptime-kuma');
    expect(normalizeSlug('  Technitium DNS!! '), 'technitium-dns');
    expect(normalizeSlug('a__b--c'), 'a-b-c');
    expect(normalizeSlug('***'), '');
    expect(normalizeSlug('x' * 80).length, 63);
  });

  test('validates domains and subdomains', () {
    expect(isValidDomain('example.com'), isTrue);
    expect(isValidDomain('localhost'), isFalse);
    expect(isValidDomain('bad_domain.com'), isFalse);
    expect(isValidDomain('-x.com'), isFalse);
    expect(isValidSubdomain('photos'), isTrue);
    expect(isValidSubdomain('media.photos'), isTrue);
    expect(isValidSubdomain('Photos'), isFalse);
    expect(isValidSubdomain(''), isFalse);
  });
}
