import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// A reachability controller that starts online and is flipped by tests.
class OfflineGlyphReachability extends ServerReachabilityController {
  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.online);

  void setStatus(ServerReachabilityStatus status) {
    state = ServerReachabilityState(status: status);
  }
}

const offlineGlyphServer = ServerConfigModel(
  url: 'https://example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

/// Signed in, reachable until a test goes offline. Put it last in an
/// override list so it wins over a harness's signed-out default.
final List<Override> offlineGlyphOverrides = <Override>[
  serverReachabilityControllerProvider.overrideWith(
    OfflineGlyphReachability.new,
  ),
  serverConfigStateProvider.overrideWithValue(
    const AsyncData<ServerConfigModel?>(offlineGlyphServer),
  ),
];

/// The invariant of #1337: the glyph appearing (and leaving) never moves the
/// [title] or the trailing [action] (a null [action] checks the title only).
/// [pumpMore] runs after each status change (default: settle the fade).
Future<void> expectOfflineGlyphMovesNothing(
  WidgetTester tester, {
  required Finder title,
  Finder? action,
  Future<void> Function()? pumpMore,
}) async {
  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await pumpMore?.call();
  }

  final glyph = find.byKey(OfflineGlyph.glyphKey);
  final slot = find.byType(OfflineGlyph).first;
  expect(slot, findsOneWidget, reason: 'the 40 dp reserve is always laid out');
  expect(glyph, findsNothing);
  final titleRect = tester.getRect(title.first);
  final actionRect = action == null ? null : tester.getRect(action.first);
  final slotRect = tester.getRect(slot);
  expect(slotRect.size, const Size.square(OfflineGlyph.reserve));

  final container = ProviderScope.containerOf(tester.element(slot));
  final reachability = container.read(
    serverReachabilityControllerProvider.notifier,
  ) as OfflineGlyphReachability;
  reachability.setStatus(ServerReachabilityStatus.offline);
  await settle();
  expect(glyph, findsOneWidget);
  expect(tester.getRect(title.first), titleRect);
  if (action != null) expect(tester.getRect(action.first), actionRect);
  expect(tester.getRect(slot), slotRect);
  expect(slotRect.contains(tester.getCenter(glyph)), isTrue);

  // Past the arrival label, then back online.
  await tester.pump(const Duration(seconds: 3));
  reachability.setStatus(ServerReachabilityStatus.online);
  await settle();
  expect(glyph, findsNothing);
  expect(tester.getRect(title.first), titleRect);
  if (action != null) expect(tester.getRect(action.first), actionRect);
}

/// The glyph's 40 dp slot sits immediately before the first trailing [action]
/// (its end edge within 8 dp of the action's start, on the same row).
void expectOfflineGlyphBesideAction(WidgetTester tester, Finder action) {
  expect(find.byType(OfflineGlyph), findsOneWidget);
  final slot = tester.getRect(find.byType(OfflineGlyph));
  final actionRect = tester.getRect(action.first);
  expect(actionRect.left - slot.right, inInclusiveRange(0, 8));
  expect((slot.center.dy - actionRect.center.dy).abs(), lessThan(8));
}
