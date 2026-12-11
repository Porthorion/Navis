import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';

import '../../../../helpers/test_theme.dart';

LibrarySyncState _failed(String category) => LibrarySyncState(
  status: LibrarySyncStatus.failed,
  stage: LibrarySyncStage.completed,
  failureCategory: category,
  errorMessage: category == 'databaseBusy' ? '' : 'Metadata sync failed.',
);

void main() {
  test('only a failed databaseBusy state is silent', () {
    expect(_failed('databaseBusy').isSilentFailure, isTrue);
    // Past the quick retries the coordinator reports an ordinary failure.
    expect(_failed('sync').isSilentFailure, isFalse);
    expect(
      const LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        failureCategory: 'databaseBusy',
      ).isSilentFailure,
      isFalse,
    );
  });

  test('a busy deferral needs the quick retry but is not a failure', () {
    const busyDeferral = LibrarySyncState(
      status: LibrarySyncStatus.deferred,
      stage: LibrarySyncStage.completed,
      failureCategory: 'databaseBusy',
    );
    expect(busyDeferral.needsBusyRetry, isTrue);
    expect(_failed('databaseBusy').needsBusyRetry, isTrue);
    expect(_failed('sync').needsBusyRetry, isFalse);
    expect(
      busyDeferral.copyWith(clearFailureCategory: true).needsBusyRetry,
      isFalse,
    );
  });

  for (final (category, shown) in [('databaseBusy', false), ('sync', true)]) {
    testWidgets(
      'the sync ring and failed card are ${shown ? 'shown' : 'hidden'} for '
      '$category',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FixedSync(_failed(category)),
              ),
            ],
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(
                body: Column(
                  children: <Widget>[
                    LibrarySyncRing(),
                    LibrarySyncFailedCard(),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(
          find.byKey(LibrarySyncRing.buttonKey),
          shown ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(LibrarySyncFailedCard.bannerKey),
          shown ? findsOneWidget : findsNothing,
        );
      },
    );
  }
}

class _FixedSync extends LibrarySyncController {
  _FixedSync(this.initial);
  final LibrarySyncState initial;

  @override
  LibrarySyncState build() => initial;
}
