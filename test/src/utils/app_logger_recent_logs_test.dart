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
    expect(text, contains('No warnings or errors recorded since launch.'));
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
}
