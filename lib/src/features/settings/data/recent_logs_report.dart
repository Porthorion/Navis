import 'dart:io';

import 'package:navis/src/features/settings/data/update_repository.dart';
import 'package:navis/src/utils/app_logger.dart';

/// The text "Save Recent Logs" writes and `GET /v1/diagnostics/recent-logs`
/// returns: a header and the redacted recent warnings and errors, with the
/// server address of [serverUrl] and of this session removed.
String recentLogsReport({
  required String version,
  required String? serverUrl,
}) => AppLogger.redactedRecentLogs(
  host: Uri.tryParse(serverUrl ?? '')?.host,
  header: [
    'Navis recent logs',
    'App version: $version',
    'Channel: ${UpdateRepository.channelFor()}',
    'Platform: ${Platform.operatingSystem}',
    'Captured: ${DateTime.now().toUtc().toIso8601String()}',
    'Scope: UI isolate only',
  ],
);
