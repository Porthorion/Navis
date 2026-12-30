import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../helpers/adaptive_test_harness.dart';

// N6 P1: the shared popover infra (per-side insets, dismiss on window resize)
// and `showNavisModalSheet(anchorContext:)`, the one host that picks a sheet on
// phones and the anchored popover on wide touch and desktop (F1, F5).

const _anchorKey = ValueKey<String>('anchor');
const _bodyKey = ValueKey<String>('body');
final _popover = find.byKey(const ValueKey<String>('desktopAnchoredPopover'));

Future<void> _pumpHost(
  WidgetTester tester,
  Size size, {
  bool desktop = false,
  Alignment anchorAlignment = Alignment.bottomCenter,
  bool useAnchor = true,
  double popoverWidth = 360,
  EdgeInsets padding = EdgeInsets.zero,
  TextDirection? direction,
  double bodyHeight = 200,
  bool centred = false,
}) async {
  setAdaptiveTestViewport(tester, size);
  tester.view.padding = FakeViewPadding(
    left: padding.left,
    top: padding.top,
    right: padding.right,
    bottom: padding.bottom,
  );
  tester.view.viewPadding = tester.view.padding;
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetViewInsets);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => AdaptiveContextScope(
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: desktop,
          viewportSize: MediaQuery.sizeOf(context),
          safePadding: EdgeInsets.zero,
        ),
        child: direction == null
            ? child!
            : Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(
        body: Align(
          alignment: anchorAlignment,
          child: Builder(
            builder: (anchorContext) => IconButton(
              key: _anchorKey,
              onPressed: () => showNavisModalSheet<void>(
                context: anchorContext,
                useRootNavigator: true,
                anchorContext: useAnchor ? anchorContext : null,
                popoverWidth: popoverWidth,
                popoverCentred: centred,
                builder: (_) => SizedBox(
                  key: _bodyKey,
                  height: bodyHeight,
                  child: const Text('Body'),
                ),
              ),
              icon: const Icon(Icons.settings),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(_anchorKey));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    debugDesktopRuntimeOverride = false;
    addTearDown(() => debugDesktopRuntimeOverride = null);
  });

  group('showNavisModalSheet anchorContext (F1)', () {
    testWidgets('phone portrait opens a bottom sheet, no popover', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(390, 844));
      await _open(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_popover, findsNothing);
    });

    testWidgets('landscape phone (844x390) keeps the sheet', (tester) async {
      await _pumpHost(tester, const Size(844, 390));
      await _open(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_popover, findsNothing);
    });

    testWidgets('tablet 1024x1366 opens the popover at popoverWidth', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 1366), popoverWidth: 480);
      await _open(tester);
      expect(_popover, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byKey(_bodyKey), findsOneWidget);
      expect(tester.getSize(_popover).width, 480);
    });

    testWidgets('desktop 1280x800 opens the popover at popoverWidth', (
      tester,
    ) async {
      await _pumpHost(
        tester,
        const Size(1280, 800),
        desktop: true,
        popoverWidth: 320,
      );
      await _open(tester);
      expect(_popover, findsOneWidget);
      expect(tester.getSize(_popover).width, 320);
    });

    for (final (name, size, bodyHeight) in [
      ('a tall window', const Size(1280, 800), 392.0),
      ('a short window', const Size(1280, 300), 392.0),
    ]) {
      testWidgets('popoverCentred sits in the middle of $name', (tester) async {
        await _pumpHost(
          tester,
          size,
          desktop: true,
          anchorAlignment: Alignment.bottomLeft,
          bodyHeight: bodyHeight,
          centred: true,
        );
        await _open(tester);
        final card = tester.getRect(_popover);
        expect(card.center.dx, closeTo(size.width / 2, .5));
        expect(card.center.dy, closeTo(size.height / 2, .5));
        expect(card.top, greaterThanOrEqualTo(12));
        expect(card.bottom, lessThanOrEqualTo(size.height - 12));
      });
    }

    testWidgets('a wide window without an anchorContext stays a sheet', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 1366), useAnchor: false);
      await _open(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_popover, findsNothing);
    });

    testWidgets('tap outside closes; the anchor tap closes without reopening', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 1366));
      await _open(tester);
      expect(_popover, findsOneWidget);
      await tester.tapAt(const Offset(40, 40));
      await tester.pumpAndSettle();
      expect(_popover, findsNothing);

      await _open(tester);
      expect(_popover, findsOneWidget);
      await tester.tap(find.byKey(_anchorKey), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_popover, findsNothing, reason: 'the barrier swallows the tap');
    });

    testWidgets('Esc closes the popover', (tester) async {
      await _pumpHost(tester, const Size(1280, 800), desktop: true);
      await _open(tester);
      expect(_popover, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_popover, findsNothing);
    });
  });

  group('popover insets (F5)', () {
    testWidgets('per-side padding keeps the card inside padding + 12', (
      tester,
    ) async {
      const padding = EdgeInsets.fromLTRB(20, 24, 30, 48);
      await _pumpHost(
        tester,
        const Size(1024, 1366),
        anchorAlignment: Alignment.bottomRight,
        padding: padding,
        bodyHeight: 1400,
      );
      await _open(tester);
      final card = tester.getRect(_popover);
      expect(card.left, greaterThanOrEqualTo(padding.left + 12));
      expect(card.top, greaterThanOrEqualTo(padding.top + 12));
      expect(card.right, lessThanOrEqualTo(1024 - padding.right - 12));
      expect(card.bottom, lessThanOrEqualTo(1366 - padding.bottom - 12));
    });

    testWidgets('keyboard insets lift the card above the keyboard', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 768), bodyHeight: 600);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await _open(tester);
      final card = tester.getRect(_popover);
      expect(card.bottom, lessThanOrEqualTo(768 - 300 - 12));
      expect(card.top, greaterThanOrEqualTo(12));
    });

    testWidgets('RTL: the card still sits inside the window by its anchor', (
      tester,
    ) async {
      await _pumpHost(
        tester,
        const Size(1024, 1366),
        direction: TextDirection.rtl,
        anchorAlignment: Alignment.bottomLeft,
      );
      await _open(tester);
      final card = tester.getRect(_popover);
      expect(card.left, greaterThanOrEqualTo(12));
      expect(card.right, lessThanOrEqualTo(1024 - 12));
      expect(card.bottom, lessThan(tester.getRect(find.byKey(_anchorKey)).top));
    });
  });

  group('dismiss on window size change (F5)', () {
    testWidgets('a resize closes the popover once; a second open re-anchors', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 1366));
      await _open(tester);
      expect(_popover, findsOneWidget);

      tester.view.physicalSize = const Size(1366, 1024);
      await tester.pumpAndSettle();
      expect(_popover, findsNothing);
      expect(tester.takeException(), isNull);

      await _open(tester);
      expect(_popover, findsOneWidget);
      final anchor = tester.getRect(find.byKey(_anchorKey));
      final card = tester.getRect(_popover);
      expect(card.center.dx, closeTo(anchor.center.dx, 1));
      expect(card.bottom, lessThan(anchor.top));
    });

    testWidgets('the keyboard and content growth do not dismiss it', (
      tester,
    ) async {
      await _pumpHost(tester, const Size(1024, 1366));
      await _open(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(_popover, findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(_popover, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'the popover carries the anchor scopes (notices, adaptive) and its label',
    (tester) async {
      // Production installs these scopes inside the shell page, below the
      // root navigator the popover is pushed on.
      setAdaptiveTestViewport(tester, const Size(1024, 1366));
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      AppNoticeController? seenNotices;
      AdaptiveContext? seenAdaptive;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: false,
                viewportSize: MediaQuery.sizeOf(context),
                safePadding: EdgeInsets.zero,
              ),
              child: AppNoticeScope(
                notifier: notices,
                child: Scaffold(
                  body: Center(
                    child: Builder(
                      builder: (anchorContext) => IconButton(
                        key: _anchorKey,
                        onPressed: () => showNavisModalSheet<void>(
                          context: anchorContext,
                          anchorContext: anchorContext,
                          popoverSemanticsLabel: 'Menu',
                          builder: (popoverContext) {
                            seenNotices = AppNoticeScope.maybeOf(
                              popoverContext,
                            );
                            seenAdaptive = AdaptiveContextScope.maybeOf(
                              popoverContext,
                            );
                            return const SizedBox(key: _bodyKey, height: 120);
                          },
                        ),
                        icon: const Icon(Icons.more_horiz),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(_anchorKey));
      await tester.pumpAndSettle();

      expect(_popover, findsOneWidget);
      expect(seenNotices, same(notices));
      expect(seenAdaptive, isNotNull);
      expect(seenAdaptive!.isPhoneFormFactor, isFalse);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'Menu' &&
              (w.properties.scopesRoute ?? false),
        ),
        findsOneWidget,
      );
    },
  );
}
