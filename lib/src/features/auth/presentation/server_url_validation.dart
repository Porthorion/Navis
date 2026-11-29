import 'dart:io';

import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_identity_url.dart';

String normalizeServerUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.endsWith('/')) {
    return trimmed.substring(0, trimmed.length - 1);
  }
  return trimmed;
}

Uri? parseServerUrl(String rawUrl) {
  final normalized = normalizeServerUrl(rawUrl);
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
    return null;
  }
  return uri;
}

bool isInsecureHttpUrl(String rawUrl) {
  final uri = parseServerUrl(rawUrl);
  return uri?.scheme.toLowerCase() == 'http';
}

/// True for `http://` to a non-loopback host (loopback traffic never leaves
/// the machine).
bool isInsecureRemoteHttpUrl(String rawUrl) {
  final uri = parseServerUrl(rawUrl);
  if (uri == null || uri.scheme.toLowerCase() != 'http') return false;
  return uri.host.toLowerCase() != 'localhost' &&
      !(InternetAddress.tryParse(uri.host)?.isLoopback ?? false);
}

String? validateServerUrl(String? rawUrl, AppLocalizations l10n) {
  if (rawUrl == null || rawUrl.trim().isEmpty) {
    return l10n.loginValidationServerUrlRequired;
  }

  final uri = parseServerUrl(rawUrl);
  if (uri == null) {
    return l10n.loginValidationServerUrlInvalid;
  }

  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    return l10n.loginValidationServerUrlInvalid;
  }

  return null;
}

/// Validates the optional second address against the [primaryUrl]. Empty is
/// valid (no second address).
String? validateAlternateServerUrl(
  String? rawUrl,
  String primaryUrl,
  AppLocalizations l10n,
) {
  if (rawUrl == null || rawUrl.trim().isEmpty) return null;
  final invalid = validateServerUrl(rawUrl, l10n);
  if (invalid != null) return invalid;
  if (parseServerUrl(rawUrl)!.userInfo.isNotEmpty) {
    return l10n.loginAlternateUserInfo;
  }
  if (canonicalServerIdentityUrl(rawUrl) ==
      canonicalServerIdentityUrl(primaryUrl)) {
    return l10n.loginAlternateSameAsPrimary;
  }
  return null;
}

/// True for a host that is only reachable from a home network: private,
/// loopback or link-local IPs, unique-local IPv6, `.local`, `.lan`,
/// `.home.arpa`, `.internal` and single-label names.
bool looksInternal(String host) {
  final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  final ip = InternetAddress.tryParse(h);
  if (ip != null) {
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    return ip.type == InternetAddressType.IPv4
        ? b[0] == 10 ||
              (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
              (b[0] == 192 && b[1] == 168)
        : (b[0] & 0xfe) == 0xfc; // fc00::/7
  }
  return !h.contains('.') ||
      ['.local', '.lan', '.home.arpa', '.internal'].any(h.endsWith);
}

/// What to tell the user when a second address was reached and refused; null
/// for an address that is fine or only unreachable from here (that one is
/// saved anyway, it may only work at home).
String? secondAddressRefusal(
  AddressProbeStatus status,
  AppLocalizations l10n,
) => switch (status) {
  AddressProbeStatus.authFailed => l10n.loginSecondAddressAuthRejected,
  AddressProbeStatus.insecureLegacy => l10n.loginErrorInsecureLegacyAuth,
  AddressProbeStatus.differentServer => l10n.loginSecondAddressDifferentServer,
  AddressProbeStatus.ok ||
  AddressProbeStatus.unreachable ||
  AddressProbeStatus.unverified => null,
};
