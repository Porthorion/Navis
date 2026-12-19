import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/providers/app_providers.dart' show nowProvider;
import 'package:navis/src/routing/offline_glyph.dart';

class _Reachability extends ServerReachabilityController {
  new(this.initial);

  final ServerReachabilityState initial;
  int retryCalls = 0;

  /// When set, [retryNow] waits for it, then moves to [afterRetry] if given.
  Completer<void>? gate;
  ServerReachabilityStatus? afterRetry;

  @override
  ServerReachabilityState build() => initial;

  @override
  Future<void> retryNow() async {
    retryCalls++;
    await gate?.future;
    final next = afterRetry;
    if (next != null) setStatus(next);
  }

  void setStatus(ServerReachabilityStatus status) {
    state = ServerReachabilityState(status: status);
  }
}

const _server = ServerConfigModel(
  url: 'https://example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);
const _offline = ServerReachabilityState(
  status: ServerReachabilityStatus.offline,
);
const _titleKey = ValueKey<String>('title');
const _actionKey = ValueKey<String>('action');

void main() {
  final show = ValueNotifier<bool>(true);
  // The arrival label measures wall time, which the test clock does not move.
  var clockMs = 0;
  Future<void> elapse(WidgetTester tester, int ms) async {
    clockMs += ms;
    await tester.pump(Duration(milliseconds: ms));
  }

  Future<_Reachability> pump(
    WidgetTester tester, {
    ServerReachabilityState state = _offline,
    bool authenticated = true,
    bool disableAnimations = false,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(const SizedBox());
    show.value = true;
    clockMs = 0;
    final reachability = _Reachability(state);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverReachabilityControllerProvider.overrideWith(() => reachability),
          serverConfigStateProvider.overrideWithValue(
            AsyncData(authenticated ? _server : null),
          ),
          nowProvider.overrideWithValue(
            () => DateTime.utc(2026).add(Duration(milliseconds: clockMs)),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: disableAnimations),
            child: Directionality(
              textDirection: direction,
              child: OfflineGlyphScopeHost(child: child!),
            ),
          ),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (context, shown, _) => Row(
                children: <Widget>[
                  const Expanded(child: Text('Title', key: _titleKey)),
                  if (shown)
                    const OfflineGlyph()
                  else
                    const SizedBox(width: 40),
                  const Icon(Icons.settings, key: _actionKey),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return reachability;
  }

  final glyph = find.byKey(OfflineGlyph.glyphKey);
  final card = find.byKey(OfflineGlyph.cardKey);

  testWidgets('hidden while online, checking or signed out', (tester) async {
    for (final status in <ServerReachabilityStatus>[
      ServerReachabilityStatus.online,
      ServerReachabilityStatus.checking,
    ]) {
      await pump(tester, state: ServerReachabilityState(status: status));
      expect(glyph, findsNothing);
    }
    await pump(tester, authenticated: false);
    expect(glyph, findsNothing);
    // The 40 dp reserve is there regardless.
    expect(tester.getSize(find.byType(OfflineGlyph)), const Size(40, 40));
  });

  testWidgets('offline shows the Offline label, then only the icon', (
    tester,
  ) async {
    await pump(tester);
    expect(glyph, findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    await elapse(tester, 2700);
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsNothing);
    expect(glyph, findsOneWidget);
    // Remounting later (a page push) does not flash the label again.
    show.value = false;
    await tester.pump();
    show.value = true;
    await tester.pump();
    expect(find.text('Offline'), findsNothing);
    expect(glyph, findsOneWidget);
  });

  testWidgets('a page entered mid-arrival shows only the remaining label', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Offline'), findsOneWidget);
    await elapse(tester, 2000);
    show.value = false;
    await tester.pump();
    show.value = true;
    await tester.pump();
    expect(find.text('Offline'), findsOneWidget);
    // Not a fresh 2.6 s: 0.6 s is left of the window, not 2.6 s.
    await elapse(tester, 700);
    expect(find.text('Offline'), findsNothing);
    expect(glyph, findsOneWidget);
  });

  testWidgets('appearing and disappearing never moves the title or actions', (
    tester,
  ) async {
    for (final direction in TextDirection.values) {
      final reachability = await pump(
        tester,
        state: const ServerReachabilityState(
          status: ServerReachabilityStatus.online,
        ),
        direction: direction,
      );
      final title = tester.getRect(find.byKey(_titleKey));
      final action = tester.getRect(find.byKey(_actionKey));
      final reserve = tester.getRect(find.byType(OfflineGlyph));
      reachability.setStatus(ServerReachabilityStatus.offline);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(glyph, findsOneWidget);
      expect(tester.getRect(find.byKey(_titleKey)), title);
      expect(tester.getRect(find.byKey(_actionKey)), action);
      expect(tester.getRect(find.byType(OfflineGlyph)), reserve);
      // The glyph itself stays inside its reserve.
      expect(reserve.contains(tester.getCenter(glyph)), isTrue);
      reachability.setStatus(ServerReachabilityStatus.online);
      await tester.pumpAndSettle();
      expect(glyph, findsNothing);
      expect(tester.getRect(find.byKey(_titleKey)), title);
      expect(tester.getRect(find.byKey(_actionKey)), action);
    }
  });

  testWidgets('tap retries once, ignores taps in flight, failed retry opens '
      'the card', (tester) async {
    final reachability = await pump(tester);
    reachability.gate = Completer<void>();
    await tester.tap(glyph);
    await tester.pump();
    await tester.tap(glyph, warnIfMissed: false);
    await tester.pump();
    expect(reachability.retryCalls, 1);
    expect(find.byKey(OfflineGlyph.spinnerKey), findsOneWidget);
    expect(card, findsNothing);
    reachability.gate!.complete();
    await tester.pumpAndSettle();
    expect(reachability.retryCalls, 1);
    expect(find.byKey(OfflineGlyph.spinnerKey), findsNothing);
    expect(card, findsOneWidget);
    expect(find.text('Last online', findRichText: true), findsNothing);
  });

  testWidgets('a retry that fails does not open a second card over one '
      'already open', (tester) async {
    final reachability = await pump(tester);
    reachability.gate = Completer<void>();
    await tester.tap(glyph);
    await tester.pump();
    await tester.longPress(glyph);
    await tester.pump(const Duration(milliseconds: 500));
    expect(card, findsOneWidget);
    reachability.gate!.complete();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
  });

  testWidgets('a successful retry opens no card and the glyph leaves', (
    tester,
  ) async {
    final reachability = await pump(tester)
      ..afterRetry = ServerReachabilityStatus.online;
    await tester.tap(glyph);
    await tester.pumpAndSettle();
    expect(reachability.retryCalls, 1);
    expect(card, findsNothing);
    expect(glyph, findsNothing);
  });

  testWidgets('long press opens the card without a retry; Retry inside the '
      'card retries', (tester) async {
    final reachability = await pump(tester);
    await tester.longPress(glyph);
    await tester.pumpAndSettle();
    expect(reachability.retryCalls, 0);
    expect(card, findsOneWidget);
    expect(find.text('View Downloads'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(reachability.retryCalls, 1);
  });

  testWidgets('the card shows Last online only when known and closes when '
      'the server is back', (tester) async {
    final reachability = await pump(
      tester,
      state: ServerReachabilityState(
        status: ServerReachabilityStatus.offline,
        lastOnlineAt: DateTime(2026, 12, 19, 9, 5),
      ),
    );
    await tester.longPress(glyph);
    await tester.pumpAndSettle();
    expect(find.textContaining('Last online'), findsOneWidget);
    reachability.setStatus(ServerReachabilityStatus.online);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(glyph, findsNothing);
  });

  testWidgets('the card hides Last online on a cold start offline', (
    tester,
  ) async {
    await pump(tester);
    await tester.longPress(glyph);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.textContaining('Last online'), findsNothing);
  });

  testWidgets('semantics: Retry Connection with a Show Offline Details '
      'action', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    final node = tester.getSemantics(find.bySemanticsLabel('Retry Connection'));
    expect(node.getSemanticsData().customSemanticsActionIds, isNotEmpty);
    handle.dispose();
  });

  testWidgets('reduced motion removes the glyph at once', (tester) async {
    final reachability = await pump(tester, disableAnimations: true);
    reachability.setStatus(ServerReachabilityStatus.online);
    await tester.pump();
    expect(glyph, findsNothing);
  });

  testWidgets('with motion the glyph fades out instead of vanishing', (
    tester,
  ) async {
    final reachability = await pump(tester);
    reachability.setStatus(ServerReachabilityStatus.online);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(glyph, findsOneWidget);
    await tester.pumpAndSettle();
    expect(glyph, findsNothing);
  });
}
