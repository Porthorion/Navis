import 'dart:async';

// An awaited action that ends while its dialog is still closing must not pop
// again: the second pop takes the page behind the dialog.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/preset_picker.dart';
import 'package:navis/src/features/equalizer/data/autoeq_catalogue.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_import_dialogs.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';

Completer<void> gate = Completer<void>();

class _Catalogue extends Fake implements AutoEqCatalogue {
  @override
  Future<AutoEqIndex> load() async => AutoEqIndex(
    revision: 'a' * 40,
    entries: const [
      AutoEqEntry(
        name: 'Phones',
        path: 'lab/Phones',
        measurementSource: 'Lab',
        recommended: true,
      ),
    ],
  );
  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #download
      ? gate.future.then(
          (_) => EqPreset(
            id: 'p',
            name: 'Phones',
            configuration: EqConfiguration.flat(),
          ),
        )
      : super.noSuchMethod(i);
}

class _Recovery extends Fake implements PlaybackRecoveryService {
  @override
  Future<void> signOut({required bool wipeLocalData}) => gate.future;
}

/// Opens a dialog over a pushed page, runs [act], then lets the action end.
Future<void> run(
  WidgetTester tester,
  void Function(BuildContext, WidgetRef) open,
  Future<void> Function() act,
) async {
  // Made here, not in setUp: it must complete inside the test's fake clock.
  gate = Completer<void>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playbackRecoveryServiceProvider.overrideWithValue(_Recovery()),
        autoEqCatalogueProvider.overrideWithValue(_Catalogue()),
        integrationPolicyProvider.overrideWithValue(const IntegrationPolicy()),
      ],
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    ),
  );
  tester
      .state<NavigatorState>(find.byType(Navigator))
      .push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => open(context, ref),
                child: const Text('page'),
              ),
            ),
          ),
        ),
      );
  await tester.pumpAndSettle();
  await tester.tap(find.text('page'));
  await tester.pumpAndSettle();
  await act();
  gate.complete();
  // The first frame runs the ending action while the dialog is still closing.
  await tester.pump();
  await tester.pumpAndSettle();
  final kept = find.text('page').evaluate().length;
  await tester.pumpWidget(const SizedBox.shrink());
  expect(kept, 1, reason: 'the page behind was closed');
}

void main() {
  Future<void> tapThenEsc(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
  }

  testWidgets('text entry', (tester) async {
    await run(
      tester,
      (context, _) => showDialog<String>(
        context: context,
        builder: (_) => TextEntryDialog(
          title: 't',
          initialText: 'x',
          confirmLabel: 'ok',
          cancelLabel: 'no',
          onSubmit: (_) => gate.future.then((_) => null),
        ),
      ),
      () => tapThenEsc(tester, find.byType(FilledButton)),
    );
  });

  testWidgets('AutoEQ download', (tester) async {
    await run(
      tester,
      (context, _) => showDialog<EqPreset>(
        context: context,
        builder: (_) => const EqAutoEqDialog(),
      ),
      () => tapThenEsc(tester, find.text('Phones')),
    );
  });

  testWidgets('playback recovery action', (tester) async {
    await run(
      tester,
      (context, _) => showPlaybackRecoverySheet(context),
      () async {
        await tester.tap(find.text('Sign Out (Keep Local Data)'));
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
      },
    );
  });
}
