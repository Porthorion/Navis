import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../helpers/test_theme.dart';

/// #1821: which context and ref a song menu acts with.
class _Screen extends ConsumerStatefulWidget {
  const new(this.child);

  final Widget child;

  @override
  ConsumerState<_Screen> createState() => _ScreenState();
}

class _ScreenState extends ConsumerState<_Screen> {
  @override
  Widget build(BuildContext context) => widget.child;
}

class _Row extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}

Widget _app(Widget home) =>
    ProviderScope(child: MaterialApp(home: _Screen(home)));

void main() {
  testWidgets('a row below a screen acts through the screen', (tester) async {
    await tester.pumpWidget(_app(const _Row()));
    final row = tester.element(find.byType(_Row));
    final screen = tester.element(find.byType(_Screen));

    final (context, ref) = songActionHost(row, row as WidgetRef);

    expect(context, same(screen));
    expect(ref, same(screen));
  });

  testWidgets('a row in a section acts through the whole screen', (
    tester,
  ) async {
    // The section can leave the page too, as a Home shelf does.
    await tester.pumpWidget(_app(const _Screen(_Row())));
    final row = tester.element(find.byType(_Row));

    final (context, _) = songActionHost(row, row as WidgetRef);

    expect(context, same(tester.element(find.byType(_Screen).first)));
  });

  testWidgets('a screen that passes its own context keeps it', (tester) async {
    await tester.pumpWidget(_app(const _Screen(_Row())));
    final screen = tester.element(find.byType(_Screen).last);

    final (context, ref) = songActionHost(screen, screen as WidgetRef);

    expect(context, same(screen));
    expect(ref, same(screen));
  });

  testWidgets('a screen above another navigator is not used', (tester) async {
    await tester.pumpWidget(
      _app(
        Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => const _Row()),
        ),
      ),
    );
    final row = tester.element(find.byType(_Row));

    final (context, ref) = songActionHost(row, row as WidgetRef);

    expect(context, same(row));
    expect(ref, same(row));
  });

  testWidgets('the sheet still rebuilds after its row is gone', (tester) async {
    final liked = StreamController<bool>();
    addTearDown(() => unawaited(liked.close()));
    final showRow = ValueNotifier<bool>(true);
    addTearDown(showRow.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          songStarredProvider.overrideWith((ref, id) => liked.stream),
          songRatingProvider.overrideWith((ref, id) => Stream.value(0)),
          songDownloadStateProvider.overrideWith(
            (ref, id) => SongDownloadState.none,
          ),
        ],
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: _Screen(
            Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: showRow,
                builder: (_, show, _) => show
                    ? Consumer(
                        builder: (context, ref, _) => TextButton(
                          onPressed: () => showSongContextMenu(
                            context,
                            ref,
                            const SongsTableData(
                              id: 'a',
                              title: 'Alpha',
                              isExternal: false,
                              isProvisional: false,
                            ),
                          ),
                          child: const Text('open'),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    showRow.value = false;
    await tester.pumpAndSettle();
    liked.add(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Liked'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });
}
