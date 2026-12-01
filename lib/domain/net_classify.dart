import 'dart:io';

/// What kind of address something resolved to. Pure, so it is unit-tested.
enum AddressKind {
  /// A stand-in address handed out by a VPN app's DNS (sing-box, used by
  /// unbraid and others, answers from 198.18.0.0/15 by default). The real
  /// address is looked up again on whichever exit the VPN app picks.
  fakeIp('VPN stand-in address'),
  tailscale('Tailscale address'),
  private('Private network address'),
  loopback('This device'),
  public('Public address');

  const AddressKind(this.label);
  final String label;
}

AddressKind classifyAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (a.isLoopback) return AddressKind.loopback;
  if (a.type == InternetAddressType.IPv4 && b.length == 4) {
    if (b[0] == 198 && (b[1] == 18 || b[1] == 19)) return AddressKind.fakeIp;
    if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return AddressKind.tailscale;
    if (b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254)) {
      return AddressKind.private;
    }
    return AddressKind.public;
  }
  if (b.length == 16) {
    // Tailscale IPv6: fd7a:115c:a1e0::/48.
    if (b[0] == 0xfd &&
        b[1] == 0x7a &&
        b[2] == 0x11 &&
        b[3] == 0x5c &&
        b[4] == 0xa1 &&
        b[5] == 0xe0) {
      return AddressKind.tailscale;
    }
    // sing-box's default IPv6 fake range: fc00::/18 (inside fc00::/7).
    if ((b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80)) {
      return b[0] == 0xfc && b[1] == 0x00 && (b[2] & 0xc0) == 0x00
          ? AddressKind.fakeIp
          : AddressKind.private;
    }
    return AddressKind.public;
  }
  return AddressKind.public;
}

/// Network interface names that indicate an active VPN on Android.
bool isVpnInterface(String name) => RegExp(
  r'^(tun|ppp|wg|tailscale|ipsec|utun)\d*',
  caseSensitive: false,
).hasMatch(name);
