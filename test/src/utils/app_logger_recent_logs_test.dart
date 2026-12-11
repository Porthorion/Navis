import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/credential_redaction.dart';

class _DropAll extends LogFilter {
  @override
  bool shouldLog(LogEvent event) => false;
}

String _logs({String? host}) =>
    AppLogger.redactedRecentLogs(host: host, header: const ['header']);

// Every entry is written as '<UTC ISO-8601 timestamp> [LEVEL] <text>'
// (see AppLogger.redactedRecentLogs). The timestamp's microseconds can
// contain a checked-for secret such as '4533' or '8080', so leak checks drop
// the timestamp before scanning the text.
String _withoutLogTimestamps(String text) => text.replaceAll(
  RegExp(
    r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3,6}Z \[(?:INFO|WARNING|ERROR)\] ',
    multiLine: true,
  ),
  '',
);

void main() {
  setUp(AppLogger.debugResetRecentLogs);

  test('captures info, warning and error in order; not debug', () {
    AppLogger.info('one');
    AppLogger.debug('hidden');
    AppLogger.warning('two');
    AppLogger.error('three', StateError('bad'), StackTrace.current);
    final text = _logs();
    expect(text, isNot(contains('hidden')));
    expect(text.indexOf('[INFO] one'), lessThan(text.indexOf('[WARNING] two')));
    expect(
      text.indexOf('[WARNING] two'),
      lessThan(text.indexOf('[ERROR] three Bad state: bad')),
    );
  });

  test('1,000 warnings keep the last 300', () {
    for (var i = 0; i < 1000; i++) {
      AppLogger.warning('w#$i;');
    }
    final text = _logs();
    expect(RegExp(r'w#\d+;').allMatches(text).length, 300);
    expect(text, contains('w#700;'));
    expect(text, isNot(contains('w#699;')));
  });

  test('1,000 infos do not evict a warning but keep only 200', () {
    AppLogger.warning('keep-me');
    for (var i = 0; i < 1000; i++) {
      AppLogger.info('i#$i;');
    }
    final text = _logs();
    expect(text, contains('keep-me'));
    expect(RegExp(r'i#\d+;').allMatches(text).length, 200);
  });

  test('long messages and stacks are capped with a marker', () {
    AppLogger.warning('x' * 10000);
    AppLogger.error(
      'boom',
      null,
      StackTrace.fromString(List.generate(100, (i) => 'frame$i').join('\n')),
    );
    AppLogger.info('y' * 2000);
    final text = _logs();
    expect(text, contains('[truncated 6000 chars]'));
    expect(text, contains('[truncated 1500 chars]'));
    expect(text, contains('frame14'));
    expect(text, isNot(contains('frame15')));
  });

  test('truncation after redaction leaves no host fragment', () {
    final prefix = 'a' * (4000 - 20);
    AppLogger.warning("$prefix Failed host lookup: 'nas.example.com'");
    final text = _logs();
    expect(text, isNot(contains('nas.exa')));
    expect(text, isNot(contains('nas')));
  });

  test('a malformed % in one entry does not stop decoding in another', () {
    AppLogger.info('100% broken %zz');
    AppLogger.info('GET /rest/ping?x=1%26t%3Dtok123');
    final text = _logs();
    expect(text, isNot(contains('tok123')));
    expect(text, contains('REDACTED'));
  });

  test('redacts credentials and hosts of this and earlier servers', () {
    AppLogger.noteServerHosts(['https://a.example:4533']);
    AppLogger.noteServerHosts(['https://b.example']);
    AppLogger.info('syncing a.example now');
    AppLogger.warning('GET https://c.example/rest?u=alice&t=tok123&s=salt99');
    AppLogger.warning('Authorization: Bearer abc.def&apiKey=K123');
    final text = _logs(host: 'live.example');
    for (final secret in [
      'a.example',
      'c.example',
      'alice',
      'tok123',
      'salt99',
      'abc.def',
      'K123',
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    expect(text, contains('<server>'));
  });

  test('capture works when the console logger drops everything', () {
    AppLogger.debugLogger = Logger(filter: _DropAll());
    AppLogger.warning('release-visible');
    expect(_logs(), contains('release-visible'));
  });

  test('an empty ring says so', () {
    final text = _logs();
    expect(text, contains('No log entries recorded since launch.'));
    expect(text, startsWith('header'));
  });

  test('reportUncaughtErrorRedacted records an error and returns true', () {
    final handled = reportUncaughtErrorRedacted(
      StateError('https://h.example/x?t=tok123'),
      StackTrace.empty,
    );
    expect(handled, isTrue);
    final text = _logs();
    expect(text, contains('[ERROR] Unhandled Exception'));
    expect(text, isNot(contains('tok123')));
  });

  group('redaction gaps', () {
    void leaks(String input, List<String> secrets) {
      AppLogger.warning(input);
      final text = _withoutLogTimestamps(_logs());
      for (final secret in secrets) {
        expect(text, isNot(contains(secret)), reason: '$secret in $text');
      }
    }

    test('log timestamps are ignored but body leaks are still caught', () {
      // A synthetic entry in the exact format the logger writes: the
      // microseconds alone must not trip a leak check.
      final synthetic = _withoutLogTimestamps(
        '2026-12-11T06:12:57.524533Z [WARNING] connect 10.0.0.5:8080',
      );
      expect(synthetic, isNot(contains('524533')));
      expect(synthetic, contains('connect 10.0.0.5:8080'));

      AppLogger.warning('kept-body-9f3a');
      final text = _withoutLogTimestamps(_logs());
      expect(
        RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}').hasMatch(text),
        isFalse,
      );
      expect(text, contains('kept-body-9f3a'));

      // The message body is still scanned: an unredactable word fails leaks.
      expect(
        () => leaks('plain body plainsecret', ['plainsecret']),
        throwsA(isA<TestFailure>()),
      );
    });

    test('JSON, header and JWT credentials', () {
      leaks('body {"password":"hunter2","token":"abc123"}', [
        'hunter2',
        'abc123',
      ]);
      leaks('password: hunter2', ['hunter2']);
      leaks('X-Api-Key: SECRETKEY1', ['SECRETKEY1']);
      leaks('Cookie: session=SECRETCOOKIE', ['SECRETCOOKIE']);
      leaks('Set-Cookie: sid=XCOOKIE9', ['XCOOKIE9']);
      leaks('jwt eyJhbGciOiJIUzI1NiJ9.e30.sigjwt', ['eyJhbGci', 'sigjwt']);
      leaks('secret=S3CR3T salt: SALT77 api_key="AK99"', [
        'S3CR3T',
        'SALT77',
        'AK99',
      ]);
    });

    test('a stray percent does not stop decoding', () {
      leaks(
        'rate 50% done; fetch http%3A%2F%2Fother.example.org%2Frest%2Fping'
        '%3Fu%3Dbob%26t%3Dabc',
        ['other.example.org', 'bob', 'abc'],
      );
      leaks('http%3A%2F%2Ftrunc.example.org%2Fx%2', ['trunc.example.org']);
    });

    test('IP addresses and host:port forms', () {
      leaks('connect 192.168.1.20:4533 refused 10.0.0.5', [
        '192.168.1.20',
        '10.0.0.5',
      ]);
      leaks('down [fe80::1]:4533 and fe80::abcd and ::1', [
        'fe80',
        'abcd',
        '4533',
      ]);
      leaks('host2.example.org:8080 unreachable', [
        'host2.example.org',
        '8080',
      ]);
    });

    test('double-quoted lookup and scheme-relative userinfo URL', () {
      leaks('Failed host lookup: "x.example.net"', ['x.example.net']);
      leaks('//user:pw@host2.example.org/x', [
        'host2.example.org',
        'user',
        'pw',
      ]);
    });

    test('a host noted before it was saved is redacted', () {
      AppLogger.noteServerHosts(['https://typed.example.io']);
      leaks('plain typed.example.io failed', ['typed.example.io']);
    });

    test('versions, timestamps and t=5s survive', () {
      AppLogger.warning('version 1.5.3 t=5s at lib/a.dart:12:5');
      final text = _logs();
      expect(text, contains('1.5.3'));
      expect(text, contains('t=5s'));
      expect(text, contains('a.dart:12:5'));
      expect(RegExp(r'T\d\d:\d\d:\d\d').hasMatch(text), isTrue);
    });
  });

  test('a 50k-character warning without spaces redacts quickly', () {
    final sw = Stopwatch()..start();
    AppLogger.warning('a' * 50000);
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(200));
    expect(_logs(), contains('[truncated'));
  });

  test('redaction sees the whole kept part of an over-long warning', () {
    AppLogger.warning(
      '${'a' * 3985} password=hunter2 ${'b' * 10000} apiKey=late9',
    );
    final text = _logs();
    expect(text, isNot(contains('hunt')));
    expect(text, isNot(contains('late9')));
    expect(text, contains('[truncated'));
  });
}
