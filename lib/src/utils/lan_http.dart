import 'dart:io';

import 'package:navis/src/utils/constants.dart';

/// The one `dart:io` client factory for Navis requests that bypass Dio, so
/// every origin sees [AppConstants.userAgent].
HttpClient createNavisHttpClient() =>
    HttpClient()..userAgent = AppConstants.userAgent;

/// Whether [address] is only reachable from a home network: loopback,
/// RFC 1918, link-local, carrier-grade NAT (100.64/10) or unique-local IPv6.
/// Tests the address itself, never a hostname.
bool isPrivateLanAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return true;
  final b = address.rawAddress;
  return address.type == InternetAddressType.IPv4
      ? b[0] == 10 ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
            (b[0] == 192 && b[1] == 168) ||
            (b[0] == 100 && b[1] >= 64 && b[1] <= 127)
      : (b[0] & 0xfe) == 0xfc;
}
