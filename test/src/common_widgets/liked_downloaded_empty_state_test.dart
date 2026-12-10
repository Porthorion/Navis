import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';

import '../../helpers/test_theme.dart';

Future<void> _pump(WidgetTester tester, {required bool inPlaylist}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: testTheme(),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: LikedDownloadedEmptyState(
          likedOnly: true,
          downloadedOnly: false,
          inPlaylist: inPlaylist,
          onShowAll: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('Liked empty state names the album', (tester) async {
    await _pump(tester, inPlaylist: false);
    expect(find.text('No Liked Tracks in This Album'), findsOneWidget);
    expect(find.textContaining('in this album'), findsOneWidget);
  });

  testWidgets('Liked empty state names the playlist', (tester) async {
    await _pump(tester, inPlaylist: true);
    expect(find.text('No Liked Tracks in This Playlist'), findsOneWidget);
    expect(find.textContaining('in this playlist'), findsOneWidget);
    expect(find.textContaining('Album'), findsNothing);
  });
}
