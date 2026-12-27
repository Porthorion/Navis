import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/notice_icon_disc.dart';

void main() {
  testWidgets('notice action invokes its callback and dismisses the notice', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    var actions = 0;
    await tester.pumpWidget(
      MaterialApp(home: AppNoticeHost(controller: controller)),
    );
    controller.show(
      message: 'Update available',
      actionLabel: 'View',
      onAction: () => actions++,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(controller.notice, isNull);
  });

  test('a muted category is dropped; uncategorised notices always show', () {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    controller.muted = {AppNoticeCategory.downloadComplete};
    controller.show(
      message: 'Done',
      category: AppNoticeCategory.downloadComplete,
    );
    expect(controller.notice, isNull);
    controller.show(
      message: 'Queued',
      category: AppNoticeCategory.addedToQueue,
    );
    expect(controller.notice?.message, 'Queued');
    controller.show(message: 'Failed', level: AppNoticeLevel.error);
    expect(controller.notice?.message, 'Failed');
    controller.muted = AppNoticeCategory.values.toSet();
    controller.show(message: 'Plain');
    controller.dismiss();
    controller.show(message: 'Plain');
    expect(controller.notice?.message, 'Plain');
  });

  test('dismissCategory closes only a notice of that category', () {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    void showError(AppNoticeCategory? category) => controller.show(
      message: 'Failed',
      level: AppNoticeLevel.error,
      category: category,
    );

    for (final other in [null, AppNoticeCategory.downloadComplete]) {
      showError(other);
      controller.dismissCategory(AppNoticeCategory.downloadFailed);
      expect(controller.notice, isNotNull, reason: '$other stays');
    }
    showError(AppNoticeCategory.downloadFailed);
    controller.dismissCategory(AppNoticeCategory.downloadFailed);
    expect(controller.notice, isNull);
  });

  test(
    'raw ScaffoldMessenger calls are blocked outside app_notice.dart',
    () async {
      final offenders = <String>[];
      await for (final entity in Directory('lib/src').list(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        if (entity.path.endsWith('lib/src/common_widgets/app_notice.dart')) {
          continue;
        }
        final content = await entity.readAsString();
        if (content.contains('ScaffoldMessenger.of(')) {
          offenders.add(entity.path);
        }
      }
      expect(
        offenders,
        isEmpty,
        reason: 'Use AppNoticeMessenger/showAppNotice instead: $offenders',
      );
    },
  );

  testWidgets('shows a single top notice and replaces previous notice', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(
      message: 'First',
      duration: const Duration(milliseconds: 60),
    );
    await tester.pump();
    expect(find.text('First'), findsOneWidget);

    controller.show(
      message: 'Second',
      duration: const Duration(milliseconds: 60),
    );
    await tester.pump();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
  });

  testWidgets('a bottom offset rests the notice above the bottom edge', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller, bottomOffset: 100),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(message: 'Library ready');
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.text('Library ready'));
    expect(rect.bottom, lessThanOrEqualTo(600));
    expect(rect.top, greaterThan(500));
    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('auto-dismiss hides notice after duration', (tester) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(
      message: 'Auto dismiss',
      duration: const Duration(milliseconds: 120),
    );
    await tester.pump();
    expect(find.text('Auto dismiss'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Auto dismiss'), findsNothing);
  });

  testWidgets('error notice remains until its explicit Dismiss action', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(
      message: 'Could not refresh this album.',
      level: AppNoticeLevel.error,
      duration: const Duration(milliseconds: 40),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('Could not refresh this album.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('appNoticeDismissAction')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('appNoticeDismissAction')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not refresh this album.'), findsNothing);
  });

  testWidgets('error notice is not replaced by routine success or info', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(message: 'Connection failed.', level: AppNoticeLevel.error);
    await tester.pump();
    controller.show(message: 'Album saved.', level: AppNoticeLevel.success);
    await tester.pump();

    expect(find.text('Connection failed.'), findsOneWidget);
    expect(find.text('Album saved.'), findsNothing);

    controller.show(
      message: 'Connection still failed.',
      level: AppNoticeLevel.error,
    );
    await tester.pump();
    expect(find.text('Connection failed.'), findsNothing);
    expect(find.text('Connection still failed.'), findsOneWidget);
  });

  testWidgets('notice is configured for swipe-up dismiss', (tester) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(message: 'Dismiss me');
    await tester.pump();
    expect(find.text('Dismiss me'), findsOneWidget);

    // The outer Dismissible takes the sideways swipe, the inner the vertical.
    final dismissible = tester.widget<Dismissible>(
      find.byWidgetPredicate(
        (w) => w is Dismissible && w.key == const ValueKey<int>(1),
      ),
    );
    expect(dismissible.direction, DismissDirection.up);
    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('notice is announced as a dismissible live region', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(message: 'Download complete');
    await tester.pump();

    final announcement = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.liveRegion == true,
    );
    expect(announcement, findsOneWidget);
    final semantics = tester.widget<Semantics>(announcement);
    expect(semantics.properties.label, 'Download complete');
    expect(semantics.properties.onTap, isNotNull);

    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion fades the notice with no translation', (
    tester,
  ) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: AppNoticeScope(
              notifier: controller,
              child: Stack(
                children: <Widget>[
                  const SizedBox.expand(),
                  AppNoticeHost(controller: controller),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final pill = find.byKey(const ValueKey<String>('appNoticePill'));
    controller.show(message: 'Saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final fade = tester.widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(AnimatedSwitcher),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    final midTop = tester.getTopLeft(pill);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(pill), midTop);

    controller.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets('notice text is clamped to two lines', (tester) async {
    final controller = AppNoticeController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppNoticeScope(
            notifier: controller,
            child: Stack(
              children: <Widget>[
                const SizedBox.expand(),
                AppNoticeHost(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );

    controller.show(
      message: 'This is a long notice intended to verify text clamping and overflow behavior for the compact top notification pill.',
      duration: const Duration(milliseconds: 60),
    );
    await tester.pump();

    final text = tester.widget<Text>(find.textContaining('This is a long'));
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
    await tester.pump(const Duration(milliseconds: 80));
  });

  group('notice kinds', () {
    final controllers = <AppNoticeController>[];

    // Info and success notices hold an auto-dismiss timer.
    Future<void> finish(WidgetTester tester) async {
      controllers
        ..forEach((c) => c.dismiss())
        ..clear();
      await tester.pumpAndSettle();
    }

    Future<Material> pumpKind(WidgetTester tester, AppNoticeLevel level) async {
      final controller = AppNoticeController();
      addTearDown(controller.dispose);
      controllers.add(controller);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppNoticeHost(controller: controller)),
        ),
      );
      controller.show(
        message: 'Message',
        level: level,
        duration: const Duration(seconds: 30),
      );
      await tester.pumpAndSettle();
      return tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AppNoticeHost),
              matching: find.byType(Material),
            )
            .first,
      );
    }

    ColorScheme schemeOf(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(AppNoticeHost))).colorScheme;

    final pill = find.byKey(const ValueKey<String>('appNoticePill'));
    final iconInPill = find.descendant(of: pill, matching: find.byType(Icon));

    testWidgets('every kind rests on the mini player surface', (tester) async {
      for (final level in AppNoticeLevel.values) {
        final material = await pumpKind(tester, level);
        final scheme = schemeOf(tester);
        expect(material.color, scheme.surfaceContainerHigh, reason: '$level');
        expect(material.elevation, 3);
        final text = tester.widget<Text>(find.text('Message'));
        expect(text.style?.color, scheme.onSurface);
        expect(find.byType(NoticeIconDisc), findsNothing);
        await finish(tester);
      }
    });

    testWidgets('info has no icon', (tester) async {
      await pumpKind(tester, AppNoticeLevel.info);
      expect(pill, findsOneWidget);
      expect(iconInPill, findsNothing);
      expect(find.byType(NoticeIconDisc), findsNothing);
      await finish(tester);
    });

    testWidgets('success carries a check in the accent, error a red icon', (
      tester,
    ) async {
      await pumpKind(tester, AppNoticeLevel.success);
      var icon = tester.widget<Icon>(iconInPill);
      expect(icon.icon, Icons.check_rounded);
      expect(icon.color, schemeOf(tester).primary);
      await finish(tester);

      await pumpKind(tester, AppNoticeLevel.error);
      icon = tester.widget<Icon>(
        find.descendant(of: pill, matching: find.byIcon(Icons.error_outline)),
      );
      expect(icon.color, schemeOf(tester).error);
      await finish(tester);
    });
  });

  group('toast layout and gestures', () {
    final pill = find.byKey(const ValueKey<String>('appNoticePill'));
    const closeKey = ValueKey<String>('appNoticeDismissAction');

    Future<AppNoticeController> pumpHost(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double? bottomOffset,
      EdgeInsets padding = EdgeInsets.zero,
      double keyboard = 0,
      // The raw window inset; the shell strips it from MediaQuery.
      double? viewKeyboard,
      // A focused text field at this top offset, or none.
      double? fieldTop,
      double? hostHeight,
      double textScale = 1,
      TextDirection direction = TextDirection.ltr,
    }) async {
      final controller = AppNoticeController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(
        bottom: viewKeyboard ?? keyboard,
      );
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: padding,
              viewInsets: EdgeInsets.only(bottom: keyboard),
              textScaler: TextScaler.linear(textScale),
            ),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: hostHeight,
              child: AppNoticeScope(
                notifier: controller,
                child: Stack(
                  children: <Widget>[
                    const SizedBox.expand(),
                    if (fieldTop != null)
                      Positioned(
                        top: fieldTop,
                        left: 20,
                        right: 20,
                        height: 48,
                        child: const Material(
                          child: TextField(autofocus: true),
                        ),
                      ),
                    AppNoticeHost(
                      controller: controller,
                      bottomOffset: bottomOffset,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return controller;
    }

    testWidgets('the close button is a 48 dp icon button that dismisses', (
      tester,
    ) async {
      final controller = await pumpHost(tester);
      controller.show(message: 'Failed', level: AppNoticeLevel.error);
      await tester.pumpAndSettle();
      final close = find.byKey(closeKey);
      expect(tester.widget(close), isA<IconButton>());
      expect(tester.getSize(close).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(close).height, greaterThanOrEqualTo(48));
      expect(find.byTooltip('Dismiss'), findsOneWidget);
      expect(find.text('Dismiss'), findsNothing);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(controller.notice, isNull);
    });

    testWidgets('one-line toasts are 48 dp tall, with or without close', (
      tester,
    ) async {
      final controller = await pumpHost(tester);
      controller.show(message: 'Saved');
      await tester.pumpAndSettle();
      expect(tester.getSize(pill).height, 48);
      controller.show(message: 'Failed', level: AppNoticeLevel.error);
      await tester.pumpAndSettle();
      expect(tester.getSize(pill).height, 48);
      controller.dismiss();
      await tester.pumpAndSettle();
    });

    testWidgets('it stretches on a phone and hugs, centred, when wide', (
      tester,
    ) async {
      var controller = await pumpHost(tester);
      controller.show(message: 'Saved');
      await tester.pumpAndSettle();
      expect(tester.getSize(pill).width, 366);
      controller.dismiss();
      await tester.pumpAndSettle();

      controller = await pumpHost(tester, size: const Size(1000, 700));
      controller.show(message: 'Saved');
      await tester.pumpAndSettle();
      expect(tester.getSize(pill).width, lessThan(480));
      expect(tester.getCenter(pill).dx, 500);
      controller.dismiss();
      await tester.pumpAndSettle();
    });

    group('keyboard', () {
      const padding = EdgeInsets.only(top: 24);

      Future<Rect> showAndMeasure(
        WidgetTester tester,
        AppNoticeController controller,
      ) async {
        controller.show(message: 'Wrong password');
        await tester.pumpAndSettle();
        final rect = tester.getRect(pill);
        controller.dismiss();
        await tester.pumpAndSettle();
        return rect;
      }

      testWidgets('a non-resizing host adds the inset above the keyboard', (
        tester,
      ) async {
        final controller = await pumpHost(
          tester,
          bottomOffset: 12,
          padding: padding,
          keyboard: 300,
          fieldTop: 100,
        );
        await tester.pumpAndSettle();
        expect(
          (await showAndMeasure(tester, controller)).bottom,
          844 - 300 - 12,
        );
      });

      testWidgets('a field inside the toast band flips it to the top', (
        tester,
      ) async {
        // The band is 64 dp above the resting bottom edge (532): 468..532.
        final controller = await pumpHost(
          tester,
          bottomOffset: 12,
          padding: padding,
          keyboard: 300,
          fieldTop: 480,
        );
        await tester.pumpAndSettle();
        expect((await showAndMeasure(tester, controller)).top, 24 + 12);
      });

      testWidgets('a resizing shell host flips only for a field in the band', (
        tester,
      ) async {
        // The shell strips the inset from MediaQuery and shrinks the host.
        var controller = await pumpHost(
          tester,
          bottomOffset: 12,
          padding: padding,
          viewKeyboard: 300,
          hostHeight: 544,
          fieldTop: 480,
        );
        await tester.pumpAndSettle();
        expect((await showAndMeasure(tester, controller)).top, 24 + 12);

        controller = await pumpHost(
          tester,
          bottomOffset: 12,
          padding: padding,
          viewKeyboard: 300,
          hostHeight: 544,
          fieldTop: 100,
        );
        await tester.pumpAndSettle();
        expect((await showAndMeasure(tester, controller)).bottom, 544 - 12);
      });

      testWidgets('without the keyboard a field in the band changes nothing', (
        tester,
      ) async {
        final controller = await pumpHost(
          tester,
          bottomOffset: 12,
          fieldTop: 780,
        );
        await tester.pumpAndSettle();
        expect((await showAndMeasure(tester, controller)).bottom, 844 - 12);
      });
    });

    testWidgets('a bottom toast clears the home indicator', (tester) async {
      final controller = await pumpHost(
        tester,
        bottomOffset: 12,
        padding: const EdgeInsets.only(bottom: 34),
      );
      controller.show(message: 'Saved');
      await tester.pumpAndSettle();
      expect(tester.getRect(pill).bottom, 844 - 46);
      controller.dismiss();
      await tester.pumpAndSettle();
    });

    for (final (label, bottom, offset) in <(String, double?, Offset)>[
      ('bottom, down', 12, const Offset(0, 300)),
      ('bottom, left', 12, const Offset(-300, 0)),
      ('bottom, right', 12, const Offset(300, 0)),
      ('top, up', null, const Offset(0, -300)),
    ]) {
      testWidgets('a swipe dismisses ($label)', (tester) async {
        final controller = await pumpHost(tester, bottomOffset: bottom);
        controller.show(message: 'Swipe me');
        await tester.pumpAndSettle();
        await tester.fling(pill, offset, 1500);
        await tester.pumpAndSettle();
        expect(controller.notice, isNull);
      });
    }

    testWidgets('in RTL the close button sits left of the text', (
      tester,
    ) async {
      final controller = await pumpHost(tester, direction: TextDirection.rtl);
      controller.show(message: 'Failed', level: AppNoticeLevel.error);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(closeKey)).dx,
        lessThan(tester.getCenter(find.text('Failed')).dx),
      );
    });

    testWidgets('a long error with an action fits at text scale 2', (
      tester,
    ) async {
      final controller = await pumpHost(tester, textScale: 2);
      controller.show(
        message:
            'Could not reach the server. Check your connection and try again '
            'in a moment, or open the settings to review the address.',
        level: AppNoticeLevel.error,
        actionLabel: 'Try again later',
        onAction: () {},
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Text>(find.textContaining('Could not')).maxLines, 2);
      expect(find.text('Try again later'), findsOneWidget);
    });
  });

  group('timing, pause and screen reader', () {
    final pill = find.byKey(const ValueKey<String>('appNoticePill'));
    const sec = Duration(seconds: 1);

    Future<AppNoticeController> pumpSimple(WidgetTester tester) async {
      final controller = AppNoticeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppNoticeScope(
              notifier: controller,
              child: Stack(
                children: <Widget>[
                  const SizedBox.expand(),
                  AppNoticeHost(controller: controller),
                ],
              ),
            ),
          ),
        ),
      );
      return controller;
    }

    Future<void> expectGoneIn(WidgetTester tester, Duration d) async {
      // Small steps: one big pump builds a single frame at the end.
      const step = Duration(milliseconds: 100);
      for (var t = Duration.zero; t < d - step; t += step) {
        await tester.pump(step);
      }
      expect(pill, findsOneWidget);
      await tester.pump(step * 2);
      await tester.pumpAndSettle();
      expect(pill, findsNothing);
    }

    testWidgets('a plain notice lasts 4 s', (tester) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved');
      await tester.pump();
      await expectGoneIn(tester, sec * 4);
    });

    testWidgets('a notice with an action lasts 6 s', (tester) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved', actionLabel: 'Undo', onAction: () {});
      await tester.pump();
      await expectGoneIn(tester, sec * 6);
    });

    testWidgets('an explicit duration is kept', (tester) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved', duration: sec * 10);
      await tester.pump();
      await expectGoneIn(tester, sec * 10);
    });

    testWidgets('hovering pauses the timer and keeps the remaining time', (
      tester,
    ) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved');
      await tester.pump();
      await tester.pump(sec);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 500));
      await mouse.moveTo(tester.getCenter(pill));
      await tester.pump();
      await tester.pump(sec * 10);
      expect(pill, findsOneWidget);
      await mouse.moveTo(const Offset(1, 500));
      await tester.pump();
      await expectGoneIn(tester, sec * 3);
    });

    testWidgets('keyboard focus on the action pauses the timer', (
      tester,
    ) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved', actionLabel: 'Undo', onAction: () {});
      await tester.pump();
      await tester.pump(sec);
      Focus.of(tester.element(find.text('Undo'))).requestFocus();
      await tester.pump();
      await tester.pump(sec * 20);
      expect(pill, findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await expectGoneIn(tester, sec * 5);
    });

    testWidgets('screen reader focus pauses the timer', (tester) async {
      final handle = tester.ensureSemantics();
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved');
      await tester.pump();
      await tester.pump(sec);
      tester.semantics.performAction(
        find.semantics.byLabel('Saved'),
        SemanticsAction.didGainAccessibilityFocus,
      );
      await tester.pump(sec * 20);
      expect(pill, findsOneWidget);
      tester.semantics.performAction(
        find.semantics.byLabel('Saved'),
        SemanticsAction.didLoseAccessibilityFocus,
      );
      await tester.pump();
      await expectGoneIn(tester, sec * 3);
      handle.dispose();
    });

    testWidgets('leaving hover while focused keeps the timer paused', (
      tester,
    ) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved', actionLabel: 'Undo', onAction: () {});
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 500));
      await mouse.moveTo(tester.getCenter(pill));
      Focus.of(tester.element(find.text('Undo'))).requestFocus();
      await tester.pump();
      await mouse.moveTo(const Offset(1, 500));
      await tester.pump(sec * 20);
      expect(pill, findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(sec * 7);
      await tester.pumpAndSettle();
      expect(pill, findsNothing);
    });

    testWidgets(
      'an error that replaces a timed notice survives pause and resume',
      (tester) async {
        final controller = await pumpSimple(tester);
        controller.show(message: 'Saved');
        await tester.pump(sec);
        controller.show(message: 'Failed', level: AppNoticeLevel.error);
        await tester.pump();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 500));
        await mouse.moveTo(tester.getCenter(pill));
        await tester.pump();
        await mouse.moveTo(const Offset(1, 500));
        await tester.pump();
        controller
          ..pause()
          ..resume();
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(pill, findsOneWidget);
        expect(find.text('Failed'), findsOneWidget);
        controller.dismiss();
        await tester.pumpAndSettle();
      },
    );

    testWidgets('screen reader focus moving to the action keeps the pause', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved', actionLabel: 'Undo', onAction: () {});
      await tester.pump();
      await tester.pump(sec);
      void act(String label, SemanticsAction action) =>
          tester.semantics.performAction(find.semantics.byLabel(label), action);
      act('Saved', SemanticsAction.didGainAccessibilityFocus);
      act('Undo', SemanticsAction.didGainAccessibilityFocus);
      act('Saved', SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump(sec * 20);
      expect(pill, findsOneWidget);
      act('Undo', SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump();
      await expectGoneIn(tester, sec * 5);
      handle.dispose();
    });

    testWidgets('unmounting the host mid-hold releases the pause', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final controller = await pumpSimple(tester);
      controller.show(message: 'Saved');
      await tester.pump();
      await tester.pump(sec);
      tester.semantics.performAction(
        find.semantics.byLabel('Saved'),
        SemanticsAction.didGainAccessibilityFocus,
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(sec * 5);
      expect(controller.notice, isNull);
      handle.dispose();
    });

    testWidgets('a disposed controller ignores show, pause and resume', (
      tester,
    ) async {
      final controller = AppNoticeController()..show(message: 'Saved');
      controller.dispose();
      expect(() {
        controller
          ..show(message: 'Again')
          ..pause()
          ..resume()
          ..dismiss();
      }, returnsNormally);
      // Pending timers would fail the test.
      await tester.pump(sec * 10);
    });

    testWidgets('an error has no timer to pause', (tester) async {
      final controller = await pumpSimple(tester);
      controller.show(message: 'Failed', level: AppNoticeLevel.error);
      controller
        ..pause()
        ..resume();
      await tester.pump(sec * 30);
      expect(pill, findsOneWidget);
      controller.dismiss();
      await tester.pumpAndSettle();
    });
  });
}
