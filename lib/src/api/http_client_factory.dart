import 'dart:io';

import 'package:navis/src/utils/constants.dart';

/// The one `dart:io` client Navis builds outside Dio, so every request carries
/// the app User-Agent. Callers set their own timeouts, proxy and redirects.
HttpClient createNavisHttpClient() =>
    HttpClient()..userAgent = AppConstants.userAgent;
