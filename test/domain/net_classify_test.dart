import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/domain/net_classify.dart';

AddressKind k(String ip) => classifyAddress(InternetAddress(ip));

void main() {
  test('IPv4 classes', () {
    expect(k('198.18.0.7'), AddressKind.fakeIp);
    expect(k('198.19.255.1'), AddressKind.fakeIp);
    expect(k('100.64.0.5'), AddressKind.tailscale);
    expect(k('100.127.1.1'), AddressKind.tailscale);
    expect(k('100.128.0.1'), AddressKind.public);
    expect(k('192.168.1.5'), AddressKind.private);
    expect(k('10.8.0.1'), AddressKind.private);
    expect(k('172.20.0.1'), AddressKind.private);
    expect(k('127.0.0.1'), AddressKind.loopback);
    expect(k('203.0.113.7'), AddressKind.public);
  });

  test('IPv6 classes', () {
    expect(k('fd7a:115c:a1e0::1'), AddressKind.tailscale);
    expect(k('fc00::1'), AddressKind.fakeIp);
    expect(k('fd12:3456::1'), AddressKind.private);
    expect(k('2001:db8::1'), AddressKind.public);
  });

  test('VPN interface names', () {
    for (final n in ['tun0', 'tun1', 'ppp0', 'wg0', 'tailscale0', 'ipsec0']) {
      expect(isVpnInterface(n), isTrue, reason: n);
    }
    for (final n in ['wlan0', 'rmnet_data0', 'eth0', 'lo']) {
      expect(isVpnInterface(n), isFalse, reason: n);
    }
  });
}
