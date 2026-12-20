import 'dart:convert' show base64Decode;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

Future<ImageProvider<Object>> _solid(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
      .drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = color);
  final image = await recorder.endRecording().toImage(4, 4);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  return MemoryImage(Uint8List.view(bytes.buffer));
}

const _tint = Color(0xFFD32F2F);
const _surfaceKey = ValueKey<String>('nowPlayingSurfaceTint');
const _artworkKey = ValueKey<String>('nowPlayingArtworkBackground');

void main() {
  late ImageProvider<Object> cover;

  setUp(() async {
    cover = await _solid(const Color(0xFF3F7F6F));
    debugSeedNowPlayingTint(
      brightness: Brightness.dark,
      coverArtId: 'cover-1',
      tint: _tint,
    );
    debugSeedNowPlayingTint(
      brightness: Brightness.dark,
      coverArtId: 'cover-2',
      tint: _tint,
    );
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required NowPlayingBackground background,
    bool flat = false,
    bool oled = false,
    bool hasActivePlayback = true,
    Color? previewTint,
    ValueNotifier<NowPlayingBackground>? backgroundSetting,
    ImageProvider<Object>? image,
    Widget? body,
  }) async {
    final theme = oled
        ? buildOledTheme(
            const Color(0xFF3F7F6F),
            style: NavisColorStyle.pastel,
            flat: flat,
          )
        : buildDarkTheme(
            const Color(0xFF3F7F6F),
            style: NavisColorStyle.pastel,
            flat: flat,
          );
    final container = ProviderContainer(
      overrides: [
        nowPlayingBackgroundProvider.overrideWith((ref) {
          if (backgroundSetting == null) return background;
          void changed() => ref.invalidateSelf();
          backgroundSetting.addListener(changed);
          ref.onDispose(() => backgroundSetting.removeListener(changed));
          return backgroundSetting.value;
        }),
        coverArtImageSourceProvider.overrideWith(
          (ref, key) async => image ?? cover,
        ),
        backgroundCoverColourFieldProvider.overrideWith(
          (ref, key) async => CoverColourField.uniform(const Color(0xFF3F7F6F)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          home: NowPlayingBackdrop(
            hasActivePlayback: hasActivePlayback,
            previewTint: previewTint,
            coverArtId: 'cover-1',
            coverArtRevision: 0,
            artUrl: null,
            child:
                body ??
                Builder(
                  builder: (context) => Text(
                    NowPlayingArtworkLayerScope.of(context) ? 'scoped' : 'bare',
                    textDirection: TextDirection.ltr,
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    return container;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  BoxDecoration decoration(WidgetTester tester) =>
      tester.widget<AnimatedContainer>(find.byKey(_surfaceKey)).decoration!
          as BoxDecoration;

  testWidgets('Art-tinted fades the tint into the surface', (tester) async {
    await pump(tester, background: NowPlayingBackground.tinted);
    expect(decoration(tester).gradient, isNotNull);
    expect(find.byKey(_artworkKey), findsNothing);
    expect(find.text('bare'), findsOneWidget);
  });

  // #1377: a colourless cover yields no tint; the previous cover's tint must
  // not linger. With no server cover-2 has no image source, so its warm-up
  // ends without a tint, the same outcome as a grey cover.
  testWidgets('a cover with no tint drops the previous cover tint', (
    tester,
  ) async {
    debugClearNowPlayingTint();
    debugSeedNowPlayingTint(
      brightness: Brightness.dark,
      coverArtId: 'cover-1',
      tint: _tint,
    );
    final coverId = ValueNotifier<String>('cover-1');
    addTearDown(coverId.dispose);
    addTearDown(debugClearNowPlayingTint);
    final container = ProviderContainer(
      overrides: [
        nowPlayingBackgroundProvider.overrideWith(
          (ref) => NowPlayingBackground.tinted,
        ),
        // Never touched: with no server the cover has no image source.
        coverArtCacheManagerProvider.overrideWithValue(_NoCacheManager()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildDarkTheme(
            const Color(0xFF3F7F6F),
            style: NavisColorStyle.pastel,
          ),
          home: ValueListenableBuilder<String>(
            valueListenable: coverId,
            builder: (context, id, _) => NowPlayingBackdrop(
              hasActivePlayback: true,
              coverArtId: id,
              coverArtRevision: 0,
              artUrl: null,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(decoration(tester).gradient, isNotNull);

    coverId.value = 'cover-2';
    await settle(tester);
    expect(decoration(tester).gradient, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Artwork draws the blurred layer and scopes the child', (
    tester,
  ) async {
    await pump(tester, background: NowPlayingBackground.artwork);
    expect(find.byKey(_artworkKey), findsOneWidget);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('scoped'), findsOneWidget);
    expect(decoration(tester).gradient, isNull);
  });

  testWidgets(
    'Artwork scope carries the colour the layer really paints (LY2)',
    (tester) async {
      Color? scoped;
      await pump(
        tester,
        background: NowPlayingBackground.artwork,
        body: Builder(
          builder: (context) {
            scoped = NowPlayingArtworkLayerScope.backdropOf(context);
            return const SizedBox.shrink();
          },
        ),
      );
      // The veil the built layer paints, blended over the cover average (the
      // seeded colour field is uniform), not a re-derivation with the test's
      // own arguments.
      final veil =
          (tester
                      .widget<AnimatedContainer>(
                        find.descendant(
                          of: find.byKey(_artworkKey),
                          matching: find.byType(AnimatedContainer),
                        ),
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      final painted = Color.alphaBlend(veil, const Color(0xFF3F7F6F));
      expect(scoped, isNotNull);
      expect(scoped!.toARGB32(), painted.toARGB32());
    },
  );

  testWidgets('Artwork under Flat falls back to the solid tint', (
    tester,
  ) async {
    await pump(tester, background: NowPlayingBackground.artwork, flat: true);
    expect(find.byKey(_artworkKey), findsNothing);
    expect(find.text('bare'), findsOneWidget);
    expect(decoration(tester).gradient, isNull);
    expect(decoration(tester).color, isNot(const Color(0x00000000)));
  });

  group('previewTint (settings previews)', () {
    testWidgets('set: replaces the playback tint', (tester) async {
      await pump(tester, background: NowPlayingBackground.tinted);
      final cached = (decoration(tester).gradient! as LinearGradient).colors;
      await pump(
        tester,
        background: NowPlayingBackground.tinted,
        previewTint: const Color(0xFF00AA00),
      );
      final preview = (decoration(tester).gradient! as LinearGradient).colors;
      expect(preview.first, isNot(cached.first));
    });

    // Null keeps today's behaviour: every other test here runs without it.
    testWidgets('set: Flat is a solid wash, not Flat is a gradient', (
      tester,
    ) async {
      await pump(
        tester,
        background: NowPlayingBackground.tinted,
        hasActivePlayback: false,
        previewTint: _tint,
      );
      final gradient = decoration(tester);
      await pump(
        tester,
        background: NowPlayingBackground.tinted,
        flat: true,
        hasActivePlayback: false,
        previewTint: _tint,
      );
      final solid = decoration(tester);
      expect(gradient.gradient, isNotNull);
      expect(solid.gradient, isNull);
      expect(solid.color, isNotNull);
    });
  });

  testWidgets('Plain is the plain surface', (tester) async {
    await pump(tester, background: NowPlayingBackground.plain);
    expect(find.byKey(_artworkKey), findsNothing);
    final theme = Theme.of(tester.element(find.byKey(_surfaceKey)));
    expect(decoration(tester).color, theme.colorScheme.surface);
    expect(decoration(tester).gradient, isNull);
  });

  testWidgets('OLED + Flat stays pure black', (tester) async {
    await pump(
      tester,
      background: NowPlayingBackground.tinted,
      flat: true,
      oled: true,
    );
    expect(decoration(tester).color, Colors.black);
    expect(decoration(tester).gradient, isNull);
  });

  testWidgets('failed Artwork falls back to the tint', (tester) async {
    await pump(
      tester,
      background: NowPlayingBackground.artwork,
      image: MemoryImage(Uint8List.fromList(<int>[0, 1, 2])),
    );
    expect(find.byKey(_artworkKey), findsNothing);
    expect(find.text('bare'), findsOneWidget);
    expect(decoration(tester).gradient, isNotNull);
    expect(tester.takeException(), isNull);
  });

  // #775: in compact wide the shell's layer draws the backdrop and the pane
  // (drawsSurface: false) never builds the artwork layer, so it learns of a
  // failed cover only through the shared key.
  group('pane behind a shell backdrop', () {
    final failedKey = ValueNotifier<String?>(null);
    final coverId = ValueNotifier<String>('cover-1');
    final good = Uint8List.view(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
        'hgGAWjR9awAAAABJRU5ErkJggg==',
      ).buffer,
    );
    final bad = Uint8List.fromList(<int>[0, 1, 2]);

    tearDownAll(() {
      failedKey.dispose();
      coverId.dispose();
    });

    Future<void> pumpPair(
      WidgetTester tester, {
      required Uint8List Function(String id) bytesFor,
      bool shared = true,
    }) async {
      failedKey.value = null;
      coverId.value = 'cover-1';
      final container = ProviderContainer(
        overrides: [
          nowPlayingBackgroundProvider.overrideWith(
            (ref) => NowPlayingBackground.artwork,
          ),
          coverArtImageSourceProvider.overrideWith(
            (ref, key) async => MemoryImage(bytesFor(key.$1)),
          ),
          backgroundCoverColourFieldProvider.overrideWith(
            (ref, key) async =>
                CoverColourField.uniform(const Color(0xFF3F7F6F)),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildDarkTheme(
              const Color(0xFF3F7F6F),
              style: NavisColorStyle.pastel,
            ),
            home: ValueListenableBuilder<String>(
              valueListenable: coverId,
              builder: (context, id, _) {
                Widget backdrop({required bool shell}) => NowPlayingBackdrop(
                  drawsSurface: shell,
                  artworkFailedKey: shared ? failedKey : null,
                  hasActivePlayback: true,
                  coverArtId: id,
                  coverArtRevision: 0,
                  artUrl: null,
                  child: shell
                      ? const SizedBox.expand()
                      : Builder(
                          builder: (context) => Text(
                            NowPlayingArtworkLayerScope.of(context)
                                ? 'scoped'
                                : 'bare',
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                );
                return Stack(
                  children: [
                    Positioned.fill(child: backdrop(shell: true)),
                    backdrop(shell: false),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('a cover that fails flips the pane to the tinted look', (
      tester,
    ) async {
      await pumpPair(tester, bytesFor: (_) => bad);
      expect(find.byKey(_artworkKey), findsNothing);
      expect(find.text('bare'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without the shared key the pane keeps the artwork look', (
      tester,
    ) async {
      await pumpPair(tester, bytesFor: (_) => bad, shared: false);
      expect(find.text('scoped'), findsOneWidget);
    });

    testWidgets('a cover that loads leaves the pane on the artwork look', (
      tester,
    ) async {
      await pumpPair(tester, bytesFor: (_) => good);
      expect(find.text('scoped'), findsOneWidget);
      expect(failedKey.value, isNull);
    });

    testWidgets('a new cover after a failure starts fresh', (tester) async {
      await pumpPair(tester, bytesFor: (id) => id == 'cover-1' ? bad : good);
      expect(find.text('bare'), findsOneWidget);

      coverId.value = 'cover-2';
      await settle(tester);
      expect(find.text('scoped'), findsOneWidget);
    });
  });

  testWidgets('background changes retain the unkeyed player body state', (
    tester,
  ) async {
    final background = ValueNotifier(NowPlayingBackground.tinted);
    addTearDown(background.dispose);
    await pump(
      tester,
      background: background.value,
      backgroundSetting: background,
      body: const _BodyIdentity(),
    );
    final state = tester.state(find.byType(_BodyIdentity));
    for (final mode in [
      NowPlayingBackground.artwork,
      NowPlayingBackground.plain,
      NowPlayingBackground.tinted,
      NowPlayingBackground.artwork,
    ]) {
      background.value = mode;
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(_BodyIdentity)), same(state));
    }
  });
}

class _NoCacheManager extends Fake implements CacheManager;

class _BodyIdentity extends StatefulWidget {
  const new();
  @override
  State<_BodyIdentity> createState() => _BodyIdentityState();
}

class _BodyIdentityState extends State<_BodyIdentity> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
