import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:logger/logger.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/diagnostics_build_gate.dart';
import 'package:logging/logging.dart' as package_logging;
import 'package:navis/src/utils/startup_timeline.dart';

import 'package:flutter/foundation.dart';

export 'package:navis/src/utils/startup_timeline.dart'
    show StartupEvent, StartupOutcome, StartupFailure;

/// Minimal application logger used during bootstrap and early infrastructure.
///
/// Also keeps the recent warnings, errors and info lines of the UI isolate in
/// memory, whatever the build mode, for the Save Recent Logs export. Other
/// isolates (Android's background sync engine, `Isolate.run` helpers) have
/// their own statics and are not included.
class AppLogger {
  new _();

  static const bool _isReleaseMode = bool.fromEnvironment('dart.vm.product');

  static final StartupTimeline _startupTimeline = StartupTimeline();

  static void startup(
    StartupEvent event, {
    int? attempt,
    int? elapsedMs,
    StartupOutcome? outcome,
    StartupFailure? failureType,
  }) {
    unawaited(
      _startupTimeline
          .record(
            event,
            attempt: attempt,
            elapsedMs: elapsedMs,
            outcome: outcome,
            failureType: failureType,
          )
          .catchError((Object error) {
            warning('Startup details write failed: ${error.runtimeType}');
          }),
    );
  }

  static Future<String> startupDetails() => _startupTimeline.copyDetails();

  static Logger _logger = Logger(
    level: _isReleaseMode ? Level.warning : Level.trace,
  );

  /// Test seam: replaces the console logger, e.g. with a drop-everything filter.
  @visibleForTesting
  static set debugLogger(Logger logger) => _logger = logger;

  // Warnings and errors have their own ring so the per-request info lines of
  // sync cannot evict them.
  static const _warnCapacity = 300;
  static const _infoCapacity = 200;
  static const _warnTextCap = 4000;
  static const _infoTextCap = 500;
  static const _stackLines = 15;

  static int _seq = 0;
  static final _warnRing = ListQueue<_LogEntry>();
  static final _infoRing = ListQueue<_LogEntry>();

  // Every server host seen this session, so a log line from before a server
  // switch is still redacted at export.
  static final _sessionHosts = <String>{};

  /// Clears the rings and the session host set.
  @visibleForTesting
  static void debugResetRecentLogs() {
    _seq = 0;
    _warnRing.clear();
    _infoRing.clear();
    _sessionHosts.clear();
  }

  /// Remembers the host of each of [urls] for export-time redaction.
  static void noteServerHosts(Iterable<String> urls) {
    for (final url in urls) {
      final host = Uri.tryParse(url)?.host.toLowerCase();
      if (host != null && host.isNotEmpty) _sessionHosts.add(host);
    }
  }

  static String _cut(String text, int cap, {int dropped = 0}) {
    final total = text.length + dropped;
    return total <= cap
        ? text
        : '${text.substring(0, min(cap, text.length))}… [truncated ${max(0, total - cap)} chars]';
  }

  static void _capture(
    String level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    required bool severe,
  }) {
    var text = message;
    if (error != null) text += ' $error';
    if (stackTrace != null) {
      text +=
          '\n${stackTrace.toString().trimRight().split('\n').take(_stackLines).join('\n')}';
    }
    final cap = severe ? _warnTextCap : _infoTextCap;
    // Redact before the final cut, so a cap cannot split a pattern in half, but
    // only the first 2x cap: redaction can shrink the text, and a long message
    // would otherwise cost the UI isolate far more than the ring keeps.
    var dropped = 0;
    if (severe) {
      if (text.length > 2 * cap) {
        dropped = text.length - 2 * cap;
        text = text.substring(0, 2 * cap);
      }
      text = redactServerHost(redactCredentialQueryParameters(text));
    }
    final ring = severe ? _warnRing : _infoRing;
    ring.add((
      seq: _seq++,
      at: DateTime.now().toUtc(),
      level: level,
      text: _cut(text, cap, dropped: dropped),
    ));
    if (ring.length > (severe ? _warnCapacity : _infoCapacity)) {
      ring.removeFirst();
    }
  }

  /// [header] and the recent log entries, oldest first, with every entry
  /// redacted on its own (percent-decoding is per sequence, so a stray `%`
  /// cannot hide the rest) against [host] and every server host of this session.
  static String redactedRecentLogs({
    String? host,
    required List<String> header,
  }) {
    final hosts = {?host?.toLowerCase(), ..._sessionHosts};
    String clean(String s) {
      var r = redactDiagnosticsText(s);
      for (final h in hosts) {
        r = redactServerHost(r, host: h);
      }
      return r;
    }

    final entries = [..._warnRing, ..._infoRing]
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return [
      for (final line in header) clean(line),
      '',
      if (entries.isEmpty)
        'No log entries recorded since launch.'
      else
        for (final e in entries)
          clean('${e.at.toIso8601String()} [${e.level}] ${e.text}'),
      '',
    ].join('\n');
  }

  /// Logs a standard informational message.
  static void info(String message) {
    _capture('INFO', message, severe: false);
    if (diagnosticsBuildEnabled &&
        const bool.fromEnvironment('NAVIS_SYNC_DIAGNOSTICS') &&
        message.startsWith('Audio bootstrap')) {
      debugPrint(message);
    }
    _logger.i(message);
  }

  /// Test-only sink mirroring warnings for observation.
  @visibleForTesting
  static void Function(String)? debugWarningSink;

  /// Logs a warning message.
  static void warning(String message) {
    debugWarningSink?.call(message);
    _capture('WARNING', message, severe: true);
    _logger.w(message);
  }

  // Lives for the process lifetime; there is nothing to cancel it from.
  // ignore: cancel_subscriptions
  static StreamSubscription<package_logging.LogRecord>? _packageLogSubscription;

  /// Forwards package:logging warnings and above to the application log.
  static void forwardPackageLogging() {
    if (_packageLogSubscription != null) return;
    package_logging.Logger.root.level = package_logging.Level.WARNING;
    _packageLogSubscription = package_logging.Logger.root.onRecord.listen((
      record,
    ) {
      if (record.level < package_logging.Level.WARNING) return;
      final error = record.error;
      warning(
        '${record.loggerName}: ${record.message}'
        '${error == null ? '' : ' $error'}',
      );
    });
  }

  /// Logs a low-priority debug message.
  static void debug(String message) {
    _logger.t(message);
  }

  /// Records an error in the recent logs without printing it, for hooks whose
  /// own handler already reports it (uncaught errors, `FlutterError.onError`).
  static void recordError(String message, Object? error, StackTrace? stack) =>
      _capture('ERROR', message, error: error, stackTrace: stack, severe: true);

  /// Logs an error message.
  static void error(String message, [Object? error, StackTrace? stackTrace]) {
    _capture(
      'ERROR',
      message,
      error: error,
      stackTrace: stackTrace,
      severe: true,
    );
    _logger.e(message, error: error, stackTrace: stackTrace);
  }
}

typedef _LogEntry = ({int seq, DateTime at, String level, String text});
