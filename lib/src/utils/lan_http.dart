import 'dart:io';

/// Whether [address] is only reachable from a home network: loopback, RFC 1918,
/// link-local or unique-local IPv6. [includeCgnat] also accepts carrier-grade
/// NAT (100.64/10, Tailscale): fine for a login or server-URL rule, never for
/// a listener bind. Tests the address itself, never a hostname.
bool isPrivateLanAddress(InternetAddress address, {bool includeCgnat = false}) {
  if (address.isLoopback || address.isLinkLocal) return true;
  var b = address.rawAddress;
  // A dual-stack peer shows up as ::ffff:a.b.c.d; judge the IPv4 inside.
  final mapped =
      b.length == 16 &&
      b.take(10).every((x) => x == 0) &&
      b[10] == 0xff &&
      b[11] == 0xff;
  if (mapped) b = b.sublist(12);
  return b.length == 4
      ? b[0] == 127 || // only reachable after unwrapping a mapped address
            (b[0] == 169 && b[1] == 254) ||
            b[0] == 10 ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
            (b[0] == 192 && b[1] == 168) ||
            (includeCgnat && b[0] == 100 && b[1] >= 64 && b[1] <= 127)
      : (b[0] & 0xfe) == 0xfc; // fc00::/7
}
